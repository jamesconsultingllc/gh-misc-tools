---
name: iterate-plan-review
description: >-
  Drive a design plan or proposal document through an independent review
  loop until it converges on `OVERALL: READY-TO-IMPLEMENT`. Extracts the
  reviewable section of the plan, runs one or more independent reviewer
  sub-agents against it, absorbs every finding back into the plan as a
  numbered design question and (when settled) as a locked-constraint bullet,
  and re-reviews. Stops only when a fresh pass on the current text returns
  zero HIGH and zero MEDIUM findings.
  USE FOR: "iterate the plan", "review the plan like a PR", "drive plan to
  ready-to-implement", "have another model review the plan", "loop on
  plan.md", "converge the design doc". DO NOT USE FOR: implementing the plan,
  writing the plan from scratch, reviewing actual source code (use
  iterate-pr-review or the code-review agent directly for code).
license: MIT
compatibility: Requires an agent runtime with access to the `task` tool and
  at least one strong reviewer model that did not write the plan. For new
  designs, reviewers from two or more model families are recommended. No
  external CLI dependencies; the loop is entirely in-agent. Plan documents
  are expected to be Markdown.
metadata:
  author: jamesconsultingllc
  version: "1.1"
  source: a 7-pass design-plan convergence (see the worked example)
---

# Iterate Plan Review

Applies the **iterate-pr-review** loop pattern to design documents instead
of pull requests. A design plan is "merged" when an independent reviewer
returns `OVERALL: READY-TO-IMPLEMENT`; this skill drives the plan to that
state without the user needing to micromanage each round.

## When to Use

- The user says "iterate the plan", "review the plan", "review like a PR",
  "drive to ready-to-implement", "have another model review the plan", or
  "converge the design".
- A `plan.md` (or similar design doc) has just been substantially edited
  and needs sanity-checking before implementation begins.
- After absorbing a previous review pass — the loop is recursive by design;
  one pass is rarely enough on a non-trivial plan.
- Privacy-, security-, or correctness-critical design proposals where
  silent assumptions are dangerous.

**Do not stop after one round.** Stop only when the latest review, a fresh
pass on the current text, returns:

1. **Zero HIGH-severity findings**, AND
2. **Zero MEDIUM-severity findings**.

LOW findings that only polish wording may be folded in without another
pass. A LOW finding that changes a locked constraint needs another pass.
Any finding you absorb changes the plan, and changed text needs a fresh
review: there is no allowance for unreviewed MEDIUM fixes.

## Inputs

- `PLAN_PATH` — absolute path to the plan document (required).
- `SECTION_ANCHOR` — markdown heading to start the reviewable slice at
  (e.g. `## Wave 5`). If omitted, the whole document is reviewed.
- `END_ANCHOR` — markdown heading that bounds the slice (exclusive). If
  omitted, the slice runs to end-of-file.
- `MAX_PASSES` — safety cap on iterations. Default 10. Stop and surface
  the latest verdict if reached.

If `SECTION_ANCHOR`/`END_ANCHOR` are not provided, infer them from the
plan's structure (look for the most recently edited top-level `##` block)
or ask the user once.

## Procedure

### Step 0: Locate the reviewable slice

Read the plan and identify the **single source of truth** the implementation
will follow. Two common shapes:

- **Pure design proposal.** Review the proposal section end-to-end.
- **Question-trail + locked constraints.** Once the plan grows past ~10
  open questions it should be refactored to have a "Locked design
  constraints (single source of truth)" subsection at the end. Once that
  exists, **review the locked block only** — questions are rationale and
  are not the contract.

Extract the slice. Note that GNU `awk` range patterns (`/start/,/end/`)
are **inclusive of the end line**, which would write the next section's
heading into the slice. Use a flag-toggle pattern so the end anchor is
NOT printed (`END_ANCHOR` is exclusive per the input contract):

```bash
awk '/^## Wave 5/{p=1} /^## Brand decision/{p=0} p' "$PLAN_PATH" \
  > /tmp/plan-slice.md
wc -l /tmp/plan-slice.md
```

If you genuinely want the end anchor included (rare — usually the next
heading is a different section), revert to the inclusive range form
`awk '/^## Wave 5/,/^## Brand decision/'` and document the deviation.

### Step 1: Choose the reviewers and build the prompt

**Choose the reviewer model and reasoning level for each run.** Base the
choice on the plan's risk and size, and state the choice and the reason in
the report. Do not hard-code a model name: models change, and the right one
depends on the plan. Do not pick a weaker model only to save cost on a
high-risk plan.

**Keep the review independent.** The reviewer must not be the agent or
model run that wrote the plan, and it gets the plan text, not the author's
reasoning about it. A self-review is not a review pass.

**Get more than one view of a new design.** For a new design (not a small
revision), run two or more reviewers separately on the same slice, ideally
from different model families or assistants. Then reconcile their findings
against the actual code: read the code the plan depends on, and reject, with
the evidence, any finding the code disproves. Absorb the rest in Step 4.
Later passes may use one reviewer, unless the design changes a lot.

The reviewer is a `code-review` task agent. The prompt template:

```
You are reviewing the "<SECTION>" of a <one-line product description>.
This is review pass <N> of an iterative loop. Pass <N-1> produced
<count> findings; all have been absorbed into the plan and are reflected
in the block below.

The product context:
- <2–4 bullets locating the code in its ecosystem: language, target
  platforms, distribution model, privacy/security promises>

Your task: review the block below. Look for:
1. Internal contradictions between constraints.
2. Constraints too vague to implement.
3. <Domain-specific failure mode 1 — e.g. "Privacy holes that survive
   the listed constraints">.
4. <Domain-specific failure mode 2 — e.g. "Defaults that privilege
   convenience over <safety property>">.

Stop conditions:
- Zero HIGH and zero MEDIUM findings → `OVERALL: READY-TO-IMPLEMENT`.
- Otherwise `OVERALL: NEEDS-REVISION` with numbered findings (severity
  HIGH/MEDIUM/LOW, ≤3 sentences each).

Be terse. Do not propose new features. Do not relitigate settled decisions
unless they create a hole.

=== BLOCK ===

<inline the full slice — never use a placeholder like %CONTENT% or
{{plan}}; the reviewer cannot expand it and will (correctly) refuse>

=== END ===

Return your verdict.
```

Critical: **inline the actual plan content**. Placeholder strings like
`%PLAN_CONTENT%`, `{{plan}}`, or `<plan goes here>` are a recurring
failure mode — the reviewer treats them as the literal content and either
refuses or produces useless output. Always paste the real markdown.

### Step 2: Run the review

Use the `task` tool with:

- `agent_type: code-review`
- `model:` the model chosen in Step 1, with its reasoning level if the
  runtime supports one. Record both.
- `mode: sync` (the loop is sequential). For the first pass of a new
  design, the separate reviewers may run in parallel.
- `name: <plan-slug>-pass<N>` (add `-<reviewer>` when several run)
- `description: Plan review pass <N>`
- `prompt`: the template above.

### Step 3: Categorise the verdict

Parse the reviewer output:

- **`OVERALL: READY-TO-IMPLEMENT`** with no HIGH or MEDIUM findings → fold
  in any wording-only LOWs (Step 5b), then Step 6.
- **`OVERALL: READY-TO-IMPLEMENT`** but the list still has a MEDIUM or HIGH
  finding → treat it as `NEEDS-REVISION`. The verdict and the list
  disagree; the list wins.
- **`OVERALL: NEEDS-REVISION`** with HIGH or MEDIUM findings → absorb every
  one. Continue to Step 4.
- **`OVERALL: NEEDS-REVISION`** with only LOW findings → absorb anything
  that reveals an implementation hole; defer pure stylistic notes.
  Continue to Step 4.

If the verdict is missing or malformed, treat it as `NEEDS-REVISION` and
re-prompt with an explicit "Return one of: OVERALL: READY-TO-IMPLEMENT
or OVERALL: NEEDS-REVISION followed by a numbered list" instruction.

### Step 4: Absorb findings into the plan

For each finding:

1. Append a new numbered design question to the "Open design questions"
   section, **preserving review history**. Use sequential numbering
   across all passes (Q1, Q2, … Qn — never restart). Each question
   records: the finding, the severity tag from the reviewer, and the
   **binding decision** (the resolution, prefixed `Binding:`). This is
   the rationale trail.
2. If the finding settles a previously vague locked-constraint bullet,
   **update that bullet in place** rather than adding a new one. Cite
   the question number in parentheses.
3. If the finding introduces a new locked-constraint, add a bullet to
   the "Locked design constraints (single source of truth)" subsection
   with its `(Q<n>)` citation.
4. If the finding requires a new todo (test coverage, ownership gap,
   etc.), file it in the agent's task tracker with deps wired to the
   parent feature todo. Do not silently drop "we need a test for this"
   findings — they are exactly the holes the loop is meant to catch.

Never drop a HIGH finding. Never resolve a finding by saying "out of
scope" unless the user is consulted first.

### Step 5: Loop

Return to Step 2 with pass `N+1`. Provide the reviewer the **updated**
locked block (Step 4 changed it) so they can confirm the absorption
landed correctly.

Do NOT carry forward the old question text in the reviewer prompt —
keep the prompt focused on the current locked block. The questions live
in the plan as rationale; the reviewer only needs the contract.

### Step 5b: Final polish (only when READY-TO-IMPLEMENT with no HIGH or MEDIUM)

When the reviewer returns `OVERALL: READY-TO-IMPLEMENT` with only LOW
findings, do NOT skip them silently:

- Fold wording-only LOWs into the plan without another pass.
- If a LOW tightens a locked-constraint bullet, update the bullet and run
  one more pass, because the contract changed.
- File any test/ownership todos a finding implies.
- Record each deferred LOW and why in the rationale trail.

Earlier versions allowed up to two MEDIUM findings to be folded in without
another pass. That left changed contract text unreviewed. Every MEDIUM now
gets absorbed and re-reviewed.

### Step 6: Report

When convergence is reached, summarise:

- Pass count and finding count per pass.
- The reviewer model(s) and reasoning level used in each pass, and why.
- Final locked-constraint bullet count.
- Total todos filed during the loop.
- One-line description of the highest-severity finding from each pass
  (this is the convergence narrative).
- Path to the converged plan.

Suggest the next concrete action (typically: start implementing in
dependency order, beginning with the highest-priority unblocked todo).

## Stop conditions

- **Done:** the latest fresh pass on the current text returned
  `OVERALL: READY-TO-IMPLEMENT` with no HIGH or MEDIUM findings.
- **Stop, ask the user:** the same finding returns three rounds in a row
  despite being marked resolved. Either the resolution is wrong or the
  reviewer has a persistent blind spot in this domain.
- **Stop, report:** `MAX_PASSES` reached without convergence. Report the
  latest verdict and the gap.
- **Stop, save a checkpoint:** the user says "good enough, ship it". Record
  the open findings with the verdict; do not report the plan as converged.

## Anti-patterns (do not do)

- Do not send the reviewer a literal placeholder like `%PLAN_CONTENT%` or
  `{{plan}}`. Always inline the actual content.
- Do not review the entire plan when a Locked-Constraints block exists.
  Once that block is the implementation contract, the questions section
  is rationale and not under review. Reviewing both produces noise.
- Do not restart question numbering between passes. The rationale trail
  is the whole audit value; preserve it.
- Do not absorb a HIGH finding without updating the locked block. Adding
  Q42 to the question trail without changing the contract means the
  implementer will follow the (still-broken) locked block.
- Do not hard-code one reviewer model, or pick a weak one for a high-risk
  plan to save cost. Choose the model and reasoning level per plan and say
  why.
- Do not let the plan's author review its own plan, or give the reviewer
  the author's conclusions. That is not an independent pass.
- Do not call this "done" because the user is impatient. If HIGH or MEDIUM
  findings are open, say so explicitly and let the user decide to override.
- Do not run iterate-plan-review and iterate-pr-review in parallel on
  the same change. Converge the design first, then implement, then
  drive the PR review.

## Worked example: 7-pass convergence

Reference run: the design for one release of a privacy-focused desktop app
(a people tokenizer, folder watch, a desktop diff viewer and support
logging).

| Pass | Findings | Highest severity | Net change to locked block |
| ---- | -------- | ---------------- | -------------------------- |
| 1    | 12       | HIGH ×3          | First version of locked block created |
| 2    | 12       | HIGH ×1          | SpanCollector hoisted to architecture bullet |
| 3    | 9        | HIGH ×2          | Two-phase logger + log_salt added |
| 4    | 6        | HIGH ×1          | Desktop crash fail-closed added |
| 5    | 2        | HIGH ×2          | Manifest invocation sanitised; rule digests → HMAC |
| 6    | 2        | HIGH ×1          | log_salt declared a secret; CLI literals fail-closed |
| 7    | 2        | MEDIUM ×2 (no HIGH) | `path_hmac` not `path_sha256`; DEBUG excluded by default |

Pass 7 returned `READY-TO-IMPLEMENT` with two MEDIUMs. That run folded them
in without an eighth pass, as the skill then allowed. Under the current
stop rule, an eighth pass would review those two changes.

Notable patterns visible in the worked example:

- Each pass produced fewer findings than the previous one once the
  Locked-Constraints block became the single source of truth (this is
  the convergence signal).
- HIGH findings landed in pass 5 and pass 6 — proof that "no HIGHs"
  cannot be assumed even after 4 passes. Run the loop to completion.
- Reviewer caught two distinct privacy holes (rule-digest dictionary
  attack; `log_salt` becoming a secret once it was used as an HMAC key)
  that the author had not noticed across four prior passes. This is
  the value the skill exists to deliver.

## See also

- [iterate-pr-review](https://github.com/jamesconsultingllc/gh-misc-tools/blob/main/agents/skills/iterate-pr-review/SKILL.md) — same loop shape
  applied to pull requests instead of plans. The PR-review skill is the
  parent pattern; this is the design-doc analog.
- [apply-agent-instructions](https://github.com/jamesconsultingllc/gh-misc-tools/blob/main/agents/skills/apply-agent-instructions/SKILL.md) —
  use first when bootstrapping a new repo so that the plan can cite a
  consistent AGENTS.md.
