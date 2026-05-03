---
name: iterate-pr-review
description: >-
  Drive a pull request through the automated Copilot review loop until it has
  zero unresolved review threads. Requests Copilot review, polls for new
  comments, addresses each one (searching the whole codebase for the same
  pattern), runs the repo's lint/typecheck/test suite, commits, pushes,
  resolves addressed threads, re-requests review, and repeats. Stops only when
  a fresh review returns with no new comments and all threads are resolved.
  USE FOR: "iterate PR review", "drive PR review to clean", "address Copilot
  comments", "loop on PR <#>", "watch PR for comments and address them", or
  after opening any new PR. DO NOT USE FOR: dismissing reviews, force-merging,
  or PRs you did not author (unless explicitly asked).
license: MIT
compatibility: Requires bash (arrays, string comparison) plus coreutils (date, seq, sleep), gh CLI authenticated against the target org, and jq. Snippets are not POSIX-portable; on Windows, run from WSL or Git Bash. Repo-agnostic; uses the lint/typecheck/test commands declared in the repo's AGENTS.md or package manifest.
metadata:
  author: jamesconsultingllc
  version: "1.0"
  source: agents/templates/_shared/AGENTS.md § Pull Request Review Workflow
---

# Iterate PR Review

Codifies the **Pull Request Review Workflow** from the shared
[AGENTS.md](../../templates/_shared/AGENTS.md) so an agent runs it
autonomously on every PR without being reminded.

## When to Use

- Immediately after `gh pr create` on any PR you opened.
- When the user says "watch for comments", "address comments", "iterate",
  "drive review to clean", or names a PR number to work on.
- After pushing any commit to a PR branch (the loop's tail steps still apply).

**Do not stop after one round.** Stop only when both of these are true on the
latest review:

1. The latest Copilot review has **zero new inline comments** since your last push.
2. The PR's `reviewThreads` GraphQL query returns **zero `isResolved == false`**
   threads.

## Inputs

- `PR` — the pull request number (required).
- `OWNER`, `REPO` — default to the current `gh` repo context.

Set these once at the start of the run; every subsequent step assumes they
are exported in the shell:

```bash
PR=<pr-number>
OWNER=$(gh repo view --json owner -q .owner.login)
REPO=$(gh repo view --json name  -q .name)
```

## Procedure

### Step 0: Confirm the PR exists and is open

```bash
gh pr view "$PR" --json number,state,headRefName,url \
  -q '"PR#\(.number) \(.state) \(.headRefName) \(.url)"'
```

If `state != "OPEN"`, stop and report. Do not iterate on closed/merged PRs.

### Step 1: Request Copilot review (conceptual)

The skill always re-requests Copilot at the start of every loop iteration —
re-adding a reviewer who has already reviewed re-requests them on the
latest commit. **The actual `gh pr edit ... --add-reviewer` call lives in
Step 2's script**, paired with the baseline timestamp it depends on. Do
not run `gh pr edit ... --add-reviewer` separately here — that would
double-request and produce duplicate notifications.

If you only need a one-shot manual request (no polling), the standalone
command is:

```bash
gh pr edit "$PR" --add-reviewer copilot-pull-request-reviewer
```

Avoid hardcoded bot node IDs in GraphQL `requestReviews` mutations — those
silently no-op when the ID is repo-specific or stale (see AGENTS.md).

### Step 2: Poll for the review

First, **pre-check unresolved threads**: if any `reviewThread` has
`isResolved == false`, skip the re-request entirely and jump to Step 3 to
address what's already open. Re-requesting Copilot mid-round just produces
overlapping feedback on code we're about to change anyway.

The pre-check **must** count unresolved threads across every page (same
pagination loop as Step 3). Earlier versions of this skill skipped the
re-request whenever `pageInfo.hasNextPage == true` on the first page, but
`hasNextPage` only signals pagination — on a PR with >100 threads where
every thread is already resolved, that heuristic would block the
re-request forever. Only `unresolved > 0` (after a complete paginated
read) should suppress the re-request.

Only when the PR is currently clean (`unresolved == 0` across all pages):
fetch the server-side baseline timestamp **first**, then issue the single
re-request, then poll the GraphQL `reviews` and `reviewThreads` fields
every 30s. Break when:

- the most recent review **by the Copilot reviewer** has
  `submittedAt > baseline`, **or**
- `reviewThreads` contains at least one `isResolved == false` node.

> Note: filter `latest` by author login. A human review landing first would
> otherwise satisfy the timestamp check and end the poll before Copilot has
> weighed in. Also: the unresolved check intentionally does not filter by
> timestamp — GitHub does not expose a creation timestamp on the thread
> itself, only on its comments, and any unresolved thread blocks merge
> regardless of age.

```bash
COPILOT_LOGIN=copilot-pull-request-reviewer
# 1. Pre-check unresolved threads with a FULLY PAGINATED count. If the PR
#    is mid-round (open_threads > 0) we already have feedback to address —
#    skip the re-request entirely and jump straight to Step 3.
#    Re-requesting Copilot on a non-clean PR just spams notifications and
#    produces overlapping feedback on code we're about to change anyway.
#    Do NOT gate on hasNextPage — that only means ">100 threads" and would
#    block the re-request forever on large PRs whose threads are all
#    resolved. Only the unresolved count (across every page) decides.
open_threads=0
pc_cursor=""
while : ; do
  if [ -z "$pc_cursor" ]; then pc_args=(); else pc_args=(-F after="$pc_cursor"); fi
  pc_page=$(gh api graphql "${pc_args[@]}" \
    -f query='query($owner:String!,$repo:String!,$pr:Int!,$after:String) {
      repository(owner:$owner, name:$repo) {
        pullRequest(number:$pr) {
          reviewThreads(first:100, after:$after) {
            pageInfo { hasNextPage endCursor }
            nodes { isResolved }
          }
        }
      }
    }' -F owner="$OWNER" -F repo="$REPO" -F pr="$PR")
  page_open=$(echo "$pc_page" | jq '[.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved==false)] | length')
  open_threads=$(( open_threads + page_open ))
  pc_has=$(echo "$pc_page" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.hasNextPage')
  [ "$pc_has" = "true" ] || break
  pc_cursor=$(echo "$pc_page" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.endCursor')
done
if [ "$open_threads" -gt 0 ]; then
  echo "unresolved threads exist (open=$open_threads); skipping re-request, going to Step 3"
  # Stop Step 2 here. The poll below is intentionally inside the `else`
  # branch so a copy/paste run of this whole block does the right thing
  # without needing an outer wrapper. In a function, replace this `:` with
  # `return 0`; in a top-level script, with `exit 0` (or `continue` if
  # this whole block is itself inside a higher loop).
  :
else
  # 2. Capture the server-provided baseline FIRST. Fetching updatedAt before
  #    the re-request avoids the race where Copilot's review submission lands
  #    between the request and the baseline fetch (which would push updatedAt
  #    >= submittedAt and make the loop miss the new review). Server-provided
  #    timestamps also dodge local clock skew.
  BEFORE=$(gh api graphql -f query='query($owner:String!,$repo:String!,$pr:Int!) {
      repository(owner:$owner, name:$repo) {
        pullRequest(number:$pr) { updatedAt }
      }
    }' -F owner="$OWNER" -F repo="$REPO" -F pr="$PR" \
    | jq -r '.data.repository.pullRequest.updatedAt')
  # 3. Issue exactly one re-request.
  gh pr edit "$PR" --add-reviewer "$COPILOT_LOGIN"
  # 4. Poll. The `for` loop lives inside this `else` branch so it only
  #    runs in the clean-PR path; the unresolved-PR path above falls
  #    through to Step 3 without ever touching $BEFORE.
  for i in $(seq 1 30); do
    sleep 30
    out=$(gh api graphql -f query='query($owner:String!,$repo:String!,$pr:Int!) {
      repository(owner:$owner, name:$repo) {
        pullRequest(number:$pr) {
          # last:100 is the GraphQL max. last:20 risked missing the most
          # recent Copilot review on busy PRs where >20 review events sat
          # between baseline and the new submission.
          reviews(last:100) { nodes { author { login } state submittedAt } }
          reviewThreads(first:100) {
            pageInfo { hasNextPage }
            nodes { isResolved }
          }
        }
      }
    }' -F owner="$OWNER" -F repo="$REPO" -F pr="$PR")
    # Only consider reviews authored by the Copilot reviewer; default to empty
    # string (not "none") so the lex comparison below cannot accidentally
    # evaluate true against a real ISO-8601 timestamp.
    latest=$(echo "$out" | jq -r --arg login "$COPILOT_LOGIN" \
      '[.data.repository.pullRequest.reviews.nodes[] | select(.author.login==$login)] | (last // {}) | .submittedAt // ""')
    unres=$(echo "$out" | jq '[.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved==false)] | length')
    more=$(echo  "$out" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.hasNextPage')
    echo "[$i $(date +%T)] latest=${latest:-none} unresolved=$unres hasNextPage=$more"
    if [ -n "$latest" ] && [ "$latest" \> "$BEFORE" ]; then break; fi
    if [ "$unres" -gt 0 ]; then break; fi
    # hasNextPage only means there are >100 threads on the PR; it does NOT imply
    # any unresolved threads. Don't break on it — just note that the unres count
    # is incomplete and let Step 3 do the full paginated read once we do break.
    [ "$more" = "true" ] && echo "  (note: >100 threads exist; unresolved count above is a lower bound)"
  done
fi
```

If the loop exits with no new Copilot review and `unres == 0` after ~15
minutes, run Step 3's fully paginated fetch before declaring the PR clean —
the in-loop unresolved count inside the 30s polling loop only inspects the
first 100 threads (the pre-check above does paginate, but the poll body
below does not, for cost reasons), so on large PRs (`hasNextPage == true`)
`unres == 0` is a lower bound and an unresolved thread could still exist
past the first page. Only treat the PR as cleared if the full paginated
fetch also returns zero unresolved threads.

### Step 3: Fetch every unresolved thread

Use `first:100` (the GraphQL max) for both threads and their comments, and
follow `pageInfo.endCursor` until `hasNextPage` is false so large PRs are
not silently truncated. Only pass the `after` variable when you actually
have a cursor — `gh api -F after="null"` would send the literal string
`"null"` and GitHub would reject it as an invalid cursor.

```bash
cursor=""
while : ; do
  if [ -z "$cursor" ]; then
    args=()
  else
    args=(-F after="$cursor")
  fi
  page=$(gh api graphql "${args[@]}" \
    -f query='query($owner:String!,$repo:String!,$pr:Int!,$after:String) {
      repository(owner:$owner, name:$repo) {
        pullRequest(number:$pr) {
          reviewThreads(first:100, after:$after) {
            pageInfo { hasNextPage endCursor }
            nodes {
              id isResolved path line
              comments(first:100) {
                pageInfo { hasNextPage endCursor }
                nodes { author { login } body createdAt }
              }
            }
          }
        }
      }
    }' -F owner="$OWNER" -F repo="$REPO" -F pr="$PR")
  echo "$page" | jq '[.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved==false)]'
  has=$(echo "$page" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.hasNextPage')
  [ "$has" = "true" ] || break
  cursor=$(echo "$page" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.endCursor')
done
```

If any thread reports `comments.pageInfo.hasNextPage == true`, paginate
that thread's comments with the explicit per-thread query below before
deciding how to address it — the most recent and most relevant comment is
often at the end of a long discussion.

```bash
THREAD_ID=<id from the listing above>
ccursor=""
while : ; do
  if [ -z "$ccursor" ]; then cargs=(); else cargs=(-F after="$ccursor"); fi
  cpage=$(gh api graphql "${cargs[@]}" \
    -f query='query($id:ID!, $after:String) {
      node(id:$id) {
        ... on PullRequestReviewThread {
          comments(first:100, after:$after) {
            pageInfo { hasNextPage endCursor }
            nodes { author { login } body createdAt }
          }
        }
      }
    }' -F id="$THREAD_ID")
  echo "$cpage" | jq '.data.node.comments.nodes'
  has=$(echo "$cpage" | jq -r '.data.node.comments.pageInfo.hasNextPage')
  [ "$has" = "true" ] || break
  ccursor=$(echo "$cpage" | jq -r '.data.node.comments.pageInfo.endCursor')
done
```

### Step 4: Address each unresolved thread

For every thread:

1. **Read the comment** carefully — note path, line, author, body.
2. **If the comment is a hallucination** (claims something not actually in the
   code), verify by reading the file at the cited line. If confirmed false,
   reply with a short factual rebuttal that quotes the actual code, then
   resolve. Do **not** silently resolve a hallucinated comment without a
   reply — leaving a record protects future reviews.
3. **If the comment is valid**:
   - Apply the requested fix.
   - **Search the codebase for the same pattern** (`grep` / repo-wide search)
     and fix every occurrence, not only the flagged line.
   - If a comment conflicts with an existing repo rule (linter, type checker,
     architecture test), reply citing the rule by file path and rule name,
     then resolve. Do not change code to violate an existing rule.
4. **If the comment is a style/preference matter you disagree with**: reply
   with a short justification (linking to the relevant convention in the
   repo's AGENTS.md) and resolve. Do not dismiss the review to silence it.

### Step 5: Validate locally before pushing

Run the repo's full check suite as declared in its AGENTS.md / package
manifest. Examples:

- Node: `npm run lint && npm run typecheck && npm run test:ci`
- .NET: `dotnet format --verify-no-changes && dotnet build -warnaserror && dotnet test`
- Python: `ruff check . && mypy . && pytest -q`

Do not push if any of these fail. Fix the failure first.

### Step 6: Commit and push

Follow repo commit conventions:

- Conventional Commits prefix (`fix:`, `feat:`, `docs:`, `chore:`, `test:`, …).
- Use the `Co-authored-by:` trailer **only** when the repo's AGENTS.md
  requires it. Some repos in this org explicitly forbid Copilot co-author
  trailers — check before adding one.
- Reference the review batch when relevant, e.g.
  `fix(testimonials): address Copilot round 2 (a11y, alt text)`.

```bash
git add -A
git commit -m "fix(<scope>): address Copilot round <N> (<short summary>)"
git push
```

### Step 7: Resolve every addressed thread

For each thread fixed by the commit you just pushed, mark it resolved:

```bash
gh api graphql -f query='mutation { resolveReviewThread(input:{threadId:"<THREAD_ID>"}) { thread { isResolved } } }'
```

Never resolve a thread you did not actually address. If you replied with a
rule citation or rebuttal, that counts as addressing the thread.

### Step 8: (No-op) — Step 2 owns the next re-request

Do **not** call `gh pr edit ... --add-reviewer` here. The next loop
iteration's Step 2 captures a fresh baseline and issues exactly one
re-request paired with that baseline. Calling it here would duplicate the
request and produce duplicate notifications.

### Step 9: Loop

Return to Step 2 with a fresh baseline timestamp. Continue until the latest
review yields zero new comments **and** the unresolved-thread count is zero.

### Step 10: Report

Report the final status to the user with:

- PR URL.
- Total review rounds executed.
- Brief one-line summary of what each round addressed.
- Final state: lint/typecheck/test counts, build status if rebuilt.

## Stop conditions

- ✅ Latest Copilot review has no new inline comments AND `unresolved == 0`.
- ⚠️  CI fails on the PR after a push — stop and surface the failure to the
    user before iterating further.
- ⚠️  Copilot returns the same comment three rounds in a row despite being
    addressed — stop and ask the user how to proceed (likely false positive
    that needs a reply rather than a code change).
- ⛔ PR was closed or merged externally — stop, report.

## Anti-patterns (do not do)

- ❌ Skipping the `--add-reviewer` step after `gh pr create` — Copilot is not
   auto-assigned in this org.
- ❌ Resolving threads without addressing them.
- ❌ Dismissing reviews (`gh pr review --dismiss`) to bypass feedback.
- ❌ Editing only the flagged line when the same pattern exists elsewhere.
- ❌ Adding a `Co-authored-by: Copilot <...>` trailer in repos whose AGENTS.md
   forbids it.
- ❌ Hardcoding bot node IDs in `requestReviews` GraphQL mutations.
- ❌ Stopping after one round without confirming a clean follow-up review.

## See also

- [Shared AGENTS.md → Pull Request Review Workflow](../../templates/_shared/AGENTS.md)
- The target repo's own `AGENTS.md` for repo-specific lint/test commands and
  commit-trailer policy.
