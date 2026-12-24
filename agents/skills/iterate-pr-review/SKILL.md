---
name: iterate-pr-review
description: >-
  Drive a pull request through the automated Copilot review loop until a
  completed Copilot review covers the exact current head commit and no review
  thread is unresolved. Requests Copilot review, polls for new comments,
  addresses each one (searching the whole codebase for the same pattern),
  runs the repo's lint/typecheck/test suite, commits, pushes (in a private
  repository only after a clean independent review of that commit), resolves
  addressed threads, re-requests review, and repeats. A timeout, a missing
  review or a review of an older commit never counts as clearance.
  USE FOR: "iterate PR review", "drive PR review to clean", "address Copilot
  comments", "loop on PR <#>", "watch PR for comments and address them", or
  after opening any new PR. DO NOT USE FOR: dismissing reviews, force-merging,
  or PRs you did not author (unless explicitly asked).
license: MIT
compatibility: Requires bash (arrays, string comparison) plus coreutils (date, seq, sleep), gh CLI authenticated against the target org, and jq. Snippets are not POSIX-portable; on Windows, run from WSL or Git Bash. Repo-agnostic; uses the lint/typecheck/test commands declared in the repo's AGENTS.md or package manifest.
metadata:
  author: jamesconsultingllc
  version: "1.2"
  source: agents/templates/_shared/AGENTS.md § Pull Request Review Workflow
---

# Iterate PR Review

Codifies the **Pull Request Review Workflow** from the shared
[AGENTS.md](https://github.com/jamesconsultingllc/gh-misc-tools/blob/main/agents/templates/_shared/AGENTS.md) so an agent runs it
autonomously on every PR without being reminded.

## When to Use

- Immediately after `gh pr create` on any PR you opened.
- When the user says "watch for comments", "address comments", "iterate",
  "drive review to clean", or names a PR number to work on.
- After pushing any commit to a PR branch (the loop's tail steps still apply).

**Do not stop after one round.** The PR is clear only when Step 9's check
prints `CLEAR`. That needs all of these, read fresh after your last push:

1. A **completed** Copilot review (state `COMMENTED`, `APPROVED` or
   `CHANGES_REQUESTED`; not `PENDING`, not `DISMISSED`) whose reviewed
   commit (`commit.oid`) equals the PR's current head (`headRefOid`).
2. That review left **zero inline comments**, and its summary says it is
   clean: a verdict of "Approval recommended", or, in an older summary
   without a verdict, "generated no comments". A review that failed or could
   not run does not count.
3. A fully paginated `reviewThreads` read returns **zero** threads with
   `isResolved == false`.

Silence is not approval. No review, a review of an older commit, a dismissed
review, a timeout or a failed query all mean **BLOCKED**, never clear.

Review clearance is only one merge gate. CI, required approvals, merge
conflicts and the owner's visual approval are separate. See
[Separate merge gates](#separate-merge-gates).

This skill drives the **hosted** Copilot review. In a public repository it
is the review gate. In a private repository, the gate is an independent
review of the final head before you push (see the Pull Request Review
Workflow in the shared AGENTS.md). Step 6 enforces this: it reads the
visibility from GitHub, and in a private repository it pushes only a commit
whose independent review was clean. Run this loop there too when the hosted
review is available, but it does not replace the independent review.

## Inputs

- `PR` — the pull request number (required).
- `OWNER`, `REPO` — default to the current `gh` repo context. Every `gh`
  command below that looks up the pull request by number names
  `$OWNER/$REPO`, so all of them read and change the same pull request,
  whichever folder you run them from.
- `COPILOT_LOGIN` — the login GitHub returns for the Copilot reviewer on
  reviews and comments. It is not the name you request a review with:
  requests use `@copilot`.

Set these once at the start of the run; every subsequent step assumes they
are exported in the shell. If you start a new shell, set them again:

```bash
PR=<pr-number>
OWNER=$(gh repo view --json owner -q .owner.login)
REPO=$(gh repo view --json name  -q .name)
COPILOT_LOGIN=copilot-pull-request-reviewer
```

In a private repository, Step 6 also needs `REVIEWED_SHA`: the full SHA of
the commit that an independent review found clean. Do not set it here. Set
it in Step 6, only after that review. Step 6b pushes no other commit.

## Procedure

### Step 0: Confirm the PR exists and is open

```bash
gh pr view "$PR" --repo "$OWNER/$REPO" --json number,state,headRefName,url \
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
gh pr edit "$PR" --repo "$OWNER/$REPO" --add-reviewer @copilot
```

`@copilot` is the name the GitHub CLI accepts for this request (see
`gh pr edit --help`). Reviews come back under a different login,
`$COPILOT_LOGIN`, which the polling steps filter on.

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
record the current head commit and the server-side baseline timestamp
**first**, then issue the single re-request, then poll the GraphQL
`reviews` and `reviewThreads` fields every 30s. Break when:

- a **completed** review **by the Copilot reviewer** of the **recorded head
  commit** has `submittedAt > baseline`, **or**
- `reviewThreads` contains at least one `isResolved == false` node, **or**
- the head commit moved (someone pushed). Start Step 2 again for the new head.

A failed query is not a result. Log it and keep polling.

> Note: filter `latest` by author login, reviewed commit and state. A human
> review landing first, or a Copilot review of an older commit, would
> otherwise end the poll before Copilot has reviewed this head. Also: the
> unresolved check intentionally does not filter by
> timestamp — GitHub does not expose a creation timestamp on the thread
> itself, only on its comments, and any unresolved thread blocks merge
> regardless of age.

```bash
COPILOT_LOGIN=${COPILOT_LOGIN:-copilot-pull-request-reviewer}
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
    }' -F owner="$OWNER" -F repo="$REPO" -F pr="$PR") \
    || { open_threads=unknown; break; }
  page_open=$(echo "$pc_page" | jq '[.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved==false)] | length') \
    || { open_threads=unknown; break; }
  open_threads=$(( open_threads + page_open ))
  pc_has=$(echo "$pc_page" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.hasNextPage')
  [ "$pc_has" = "true" ] || break
  pc_cursor=$(echo "$pc_page" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.endCursor')
done
if [ "$open_threads" = unknown ]; then
  echo "BLOCKED: cannot read the review threads. Nothing was requested."
elif [ "$open_threads" -gt 0 ]; then
  echo "unresolved threads exist (open=$open_threads); skipping re-request, going to Step 3"
  # Stop Step 2 here. The poll below is intentionally inside the `else`
  # branch so a copy/paste run of this whole block does the right thing
  # without needing an outer wrapper. In a function, replace this `:` with
  # `return 0`; in a top-level script, with `exit 0` (or `continue` if
  # this whole block is itself inside a higher loop).
  :
else
  # 2. Record the head commit and the server-provided baseline FIRST.
  #    Fetching updatedAt before the re-request avoids the race where
  #    Copilot's review submission lands between the request and the
  #    baseline fetch (which would push updatedAt >= submittedAt and make the
  #    loop miss the new review). Server-provided timestamps also dodge local
  #    clock skew. A failed read stops here: there is nothing to compare.
  base=$(gh api graphql -f query='query($owner:String!,$repo:String!,$pr:Int!) {
      repository(owner:$owner, name:$repo) {
        pullRequest(number:$pr) { updatedAt headRefOid }
      }
    }' -F owner="$OWNER" -F repo="$REPO" -F pr="$PR") || base=""
  BEFORE=$(echo "$base" | jq -r '.data.repository.pullRequest.updatedAt // ""' 2>/dev/null)
  HEAD_SHA=$(echo "$base" | jq -r '.data.repository.pullRequest.headRefOid // ""' 2>/dev/null)
  reviewed=false
  unres=0
  if [ -z "$BEFORE" ] || [ -z "$HEAD_SHA" ]; then
    echo "BLOCKED: cannot read the PR baseline. Nothing was requested."
  # 3. Issue exactly one re-request.
  elif ! gh pr edit "$PR" --repo "$OWNER/$REPO" --add-reviewer @copilot; then
    echo "BLOCKED: the review request failed."
  else
  # 4. Poll. The `for` loop lives inside this `else` branch so it only
  #    runs in the clean-PR path; the unresolved-PR path above falls
  #    through to Step 3 without ever touching $BEFORE.
  for i in $(seq 1 30); do
    sleep 30
    if ! out=$(gh api graphql -f query='query($owner:String!,$repo:String!,$pr:Int!) {
      repository(owner:$owner, name:$repo) {
        pullRequest(number:$pr) {
          headRefOid
          # last:100 is the GraphQL max. last:20 risked missing the most
          # recent Copilot review on busy PRs where >20 review events sat
          # between baseline and the new submission.
          reviews(last:100) { nodes { author { login } state submittedAt commit { oid } } }
          reviewThreads(first:100) {
            pageInfo { hasNextPage }
            nodes { isResolved }
          }
        }
      }
    }' -F owner="$OWNER" -F repo="$REPO" -F pr="$PR"); then
      echo "[$i $(date +%T)] query failed; still waiting"
      continue
    fi
    now_head=$(echo "$out" | jq -r '.data.repository.pullRequest.headRefOid')
    if [ "$now_head" != "$HEAD_SHA" ]; then
      echo "head moved from $HEAD_SHA to $now_head; start Step 2 again"
      break
    fi
    # Only a completed review by the Copilot reviewer of this exact head
    # counts. Default to empty string (not "none") so the lex comparison
    # below cannot accidentally evaluate true against a real timestamp.
    latest=$(echo "$out" | jq -r --arg login "$COPILOT_LOGIN" --arg head "$HEAD_SHA" \
      '[.data.repository.pullRequest.reviews.nodes[]
        | select(.author.login==$login and .commit.oid==$head
                 and .state!="PENDING" and .state!="DISMISSED")]
       | (last // {}) | .submittedAt // ""')
    unres=$(echo "$out" | jq '[.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved==false)] | length')
    more=$(echo  "$out" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.hasNextPage')
    echo "[$i $(date +%T)] head=$HEAD_SHA latest=${latest:-none} unresolved=$unres hasNextPage=$more"
    if [ -n "$latest" ] && [ "$latest" \> "$BEFORE" ]; then reviewed=true; break; fi
    if [ "$unres" -gt 0 ]; then break; fi
    # hasNextPage only means there are >100 threads on the PR; it does NOT imply
    # any unresolved threads. Don't break on it — just note that the unres count
    # is incomplete and let Step 3 do the full paginated read once we do break.
    [ "$more" = "true" ] && echo "  (note: >100 threads exist; unresolved count above is a lower bound)"
  done
  if [ "$reviewed" != true ] && [ "$unres" -eq 0 ]; then
    echo "BLOCKED: no completed Copilot review of $HEAD_SHA yet. This is not clearance."
  fi
  fi
fi
```

If the poll ends without a completed Copilot review of the recorded head,
the PR is **BLOCKED**, not clear. This includes the ~15-minute timeout.
Report the head SHA and how long you waited, then ask the user whether to
wait longer or re-request. Never count threads and call the PR clean
because nothing arrived.

The in-loop unresolved count only inspects the first 100 threads (the
pre-check above does paginate, but the poll body does not, for cost
reasons). Step 9's clearance check reads every page.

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
    }' -F owner="$OWNER" -F repo="$REPO" -F pr="$PR") \
    || { echo "BLOCKED: the thread query failed. The list above is not complete."; break; }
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
    }' -F id="$THREAD_ID") \
    || { echo "BLOCKED: the comment query failed. The list above is not complete."; break; }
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

Read the summary of the latest Copilot review too. When it ends with a
verdict other than "Approval recommended", treat what it names like a
comment, even when it left no inline comment: fix it, or reply on the pull
request with the reason. If the review failed to run, request it again
(Step 2). Step 9 does not clear the PR until a review of the head says it
is clean.

```bash
if r=$(gh pr view "$PR" --repo "$OWNER/$REPO" --json reviews); then
  echo "$r" | jq -r --arg login "${COPILOT_LOGIN:-copilot-pull-request-reviewer}" \
    '[.reviews[] | select(.author.login == $login)] | last | .body // empty'
else
  echo "BLOCKED: cannot read the reviews"
fi
```

### Step 5: Validate locally before pushing

Run the repo's full check suite as declared in its AGENTS.md / package
manifest. Examples:

- Node: `npm run lint && npm run typecheck && npm run test:ci`
- .NET: `dotnet format --verify-no-changes && dotnet build -warnaserror && dotnet test`
- Python: `ruff check . && mypy . && pytest -q`

Do not push if any of these fail. Fix the failure first.

### Step 6: Commit, review if private, then push

If you changed no files this round, because every open thread got a written
justification instead of a fix, skip this step and go to Step 7. There is
nothing to commit, and the blocks below would print `BLOCKED`.

Follow repo commit conventions:

- Conventional Commits prefix (`fix:`, `feat:`, `docs:`, `chore:`, `test:`, …).
- Commit as the configured Git user. Never add a `Co-authored-by:` trailer.
- Stage only the files you changed for this round and checked in Step 5.
  Never use `git add -A` or `git add .`: they pick up unrelated, generated
  or secret files. Step 6a commits only the files you list, even if
  something else is already staged.
- Reference the review batch when relevant, e.g.
  `fix(testimonials): address Copilot round 2 (a11y, alt text)`.

Committing and pushing are separate steps, because the review that must
come before a push depends on the repository's visibility. Step 6b reads
it from GitHub, and stops if GitHub does not answer.

- **Public:** push once Step 5 passes. The next Step 2 then requests the
  hosted review of the new head.
- **Private** (or internal): push only after an independent review of
  exactly the commit Step 6a made is clean (see the Pull Request Review
  Workflow in the shared AGENTS.md). Then set `REVIEWED_SHA` to that
  commit's full SHA. If the review finds something, fix it, run Step 5 and
  Step 6a again, and review the new commit. Each change makes a new SHA, so
  an earlier review never counts.

Push only to the pull request's own branch. A matching commit does not
prove which branch you are on: several branches can point at one commit,
and a bare `git push` publishes whatever the current branch tracks. So
both blocks read the PR's head repository and branch from GitHub and find a
remote URL in the git config that points at that repository. Step 6b saves
the commit id it checks and pushes exactly that commit to that URL
(`<sha>:refs/heads/<branch>`), so a commit made while it runs is never
pushed. It never force-pushes. Fork PRs work
when you may push to the fork: the blocks find a named remote for the fork,
or the branch remote that `gh pr checkout` sets for a fork PR.

Both blocks stop with `BLOCKED`, before committing or pushing, when GitHub
returns an empty value, when no remote matches, or when the head branch is
the base branch, the head repository's default branch, or a branch that a
ruleset or a classic branch protection rule lets change only through pull
requests. They also stop when GitHub does not answer either rule lookup.
Only admins can read the classic rule: others get a 404, and GitHub rejects
their pushes to such a branch anyway. Stop if a block prints `BLOCKED`.

If the push failed, fix the cause and run Step 6b again: it makes the same
checks, then pushes the commit you already made. If the fix changed files,
run Step 6a first, which adds them to that commit, and in a private
repository review the new commit again.

#### Step 6a: Commit

```bash
files=(src/example.ts src/example.test.ts)   # replace with the files you changed and checked
# Succeeds only when GitHub says that no rule here requires a pull request.
# An outage, an unreadable answer or a refused lookup fails. Two answers mean
# "no such rule": a 404 from the classic-rule lookup, and the 403 that private
# repositories on a free plan get, where neither kind of rule can exist.
no_pr_rule() {
  local out
  if out=$(gh api "$1" --jq "$2" 2>/dev/null); then [ "$out" = 0 ]; return; fi
  case "$out" in
    *'Upgrade to GitHub'*'or make this repository public'*) return 0 ;;
    *'"status":"404"'*) [ "$3" = none-is-404 ] ;;
    *) return 1 ;;
  esac
}
# Reads the PR's head from GitHub and finds where a push must go. Sets the
# caller's pr_head, head_branch, head_repo and target, or prints BLOCKED.
pr_target() {
  local base_branch branch_uri default_branch want url norm
  { read -r pr_head; read -r head_branch; read -r base_branch; read -r head_repo; read -r branch_uri; } < <(
    gh pr view "$PR" --repo "$OWNER/$REPO" --json headRefOid,headRefName,baseRefName,headRepository \
      --jq '.headRefOid, .headRefName, .baseRefName, .headRepository.nameWithOwner, (.headRefName | @uri)')
  if [ -z "$pr_head" ] || [ -z "$head_branch" ] || [ -z "$base_branch" ] || [ -z "$head_repo" ] || [ -z "$branch_uri" ]; then
    echo "BLOCKED: cannot read the head of PR $PR. This run did not commit or push."; return 1
  fi
  # On an HTTP error, gh prints the error body even with --jq: use only a success.
  default_branch=$(gh api "repos/$head_repo" --jq '.default_branch // empty') || default_branch=
  if [ -z "$default_branch" ] || [ "$head_branch" = "$base_branch" ] ||
     [ "$head_branch" = "$default_branch" ] ||
     ! no_pr_rule "repos/$head_repo/rules/branches/$branch_uri?per_page=100" \
       '[.[] | select(.type == "pull_request")] | length' ||
     ! no_pr_rule "repos/$head_repo/branches/$branch_uri/protection/required_pull_request_reviews" 1 none-is-404; then
    echo "BLOCKED: '$head_branch' in $head_repo is the base branch, the default branch or a pull-request-only branch, or GitHub did not say. This run did not commit or push."; return 1
  fi
  want=$(printf '%s' "$head_repo" | tr '[:upper:]' '[:lower:]')
  target=
  while read -r _ url; do
    norm=$(printf '%s' "$url" | tr '[:upper:]' '[:lower:]'); norm=${norm%/}; norm=${norm%.git}
    case "$norm" in
      "https://github.com/$want" | "git@github.com:$want" | "ssh://git@github.com/$want") target=$url; break ;;
    esac
  done < <(git config --get-regexp '^(remote\..*\.(push)?url|branch\..*\.(pushremote|remote))$')
  if [ -z "$target" ]; then
    echo "BLOCKED: no remote points at $head_repo. Add one (git remote add <name> https://github.com/$head_repo.git), then run this block again. This run did not commit or push."; return 1
  fi
}
# Makes one local commit on top of the PR head, or adds your files to it.
commit_fix() {
  local pr_head head_branch head_repo target
  pr_target || return 1
  if [ "$(git rev-parse HEAD)" = "$pr_head" ]; then
    { git status --short &&               # shows every changed file
      git add -- "${files[@]}" &&
      git diff --cached --stat -- "${files[@]}" &&   # shows what will be committed
      git commit -m "fix(<scope>): address Copilot round <N> (<short summary>)" -- "${files[@]}"; } ||
      { echo "BLOCKED: the commit failed. Nothing was pushed."; return 1; }
  elif [ "$(git rev-parse -q --verify HEAD^)" = "$pr_head" ]; then
    if [ -n "$(git status --porcelain -- "${files[@]}")" ]; then
      { git add -- "${files[@]}" && git commit -q --amend --no-edit -- "${files[@]}"; } ||
        { echo "BLOCKED: the commit failed. Nothing was pushed."; return 1; }
    fi
  else
    echo "BLOCKED: HEAD must be the head of PR $PR ($pr_head), or one unpushed commit on top of it. This run did not commit or push."; return 1
  fi
  echo "COMMITTED: $(git rev-parse HEAD) on top of PR $PR. Nothing was pushed."
}
commit_fix
```

#### Step 6b: Push

Run this in the same shell as Step 6a.

```bash
push_fix() {
  local pr_head head_branch head_repo target head vis now
  declare -F pr_target >/dev/null || { echo "BLOCKED: run Step 6a in this shell first. Nothing was pushed."; return 1; }
  pr_target || return 1
  # Every check below and the push use this commit id, not HEAD, which can move.
  head=$(git rev-parse -q --verify 'HEAD^{commit}') || head=
  if [ -z "$head" ] || [ "$(git rev-parse -q --verify "${head}^")" != "$pr_head" ] ||
     [ -n "$(git status --porcelain -- "${files[@]}")" ]; then
    echo "BLOCKED: HEAD must be one commit on top of PR $PR ($pr_head), with nothing left uncommitted in your files. Run Step 6a. Nothing was pushed."; return 1
  fi
  vis=$(gh api "repos/$OWNER/$REPO" --jq '.visibility // empty') || vis=
  case "$vis" in
    public) ;;
    private | internal)
      [ "${REVIEWED_SHA:-}" = "$head" ] || {
        echo "BLOCKED: $OWNER/$REPO is $vis. Get an independent review of $head; only if it is clean, set REVIEWED_SHA=$head and run this block again. Nothing was pushed."; return 1; } ;;
    *) echo "BLOCKED: GitHub did not say whether $OWNER/$REPO is public. Nothing was pushed."; return 1 ;;
  esac
  git push "$target" "${head}:refs/heads/$head_branch" ||
    { echo "BLOCKED: the push failed. The commit is only local. Fix the cause, then run this block again (run Step 6a first if the fix changed files)."; return 1; }
  for _ in 1 2 3 4 5; do
    now=$(gh pr view "$PR" --repo "$OWNER/$REPO" --json headRefOid -q .headRefOid)
    [ "$now" = "$head" ] && { echo "PUSHED: PR $PR is at $head ($head_repo:$head_branch)"; return 0; }
    sleep 3
  done
  echo "BLOCKED: PR $PR is at ${now:-unknown}, not $head. The push did not reach the PR."; return 1
}
push_fix
```

### Step 7: Resolve every addressed thread

Do this only after Step 6b printed `PUSHED`, or after you skipped Step 6
because no files changed. For each thread fixed by the commit you just
pushed, or answered with a posted justification, mark it resolved:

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

### Step 9: Loop, then confirm clearance

Return to Step 2 with a fresh baseline timestamp after every push, and
after a round with justifications only: Copilot then reviews the same head
again, because Step 9 needs a review with no comments and a clean summary.
When a
round ends with no new comments, run this check. It reads every page of
reviews and threads, and it rereads the head at the end. It prints `CLEAR`
only when every condition in [When to Use](#when-to-use) holds. Anything
else prints `BLOCKED` with the reason. A failed query is `BLOCKED`, never
clear.

```bash
check_clearance() {
  local head now page args cursor has latest found unresolved=0 n verdict
  local login=${COPILOT_LOGIN:-copilot-pull-request-reviewer}
  if [ -z "$PR" ] || [ -z "$OWNER" ] || [ -z "$REPO" ]; then
    echo "BLOCKED: PR, OWNER or REPO is not set (see Inputs)"; return 1
  fi
  head=$(gh pr view "$PR" --repo "$OWNER/$REPO" --json headRefOid -q .headRefOid) \
    || { echo "BLOCKED: cannot read the PR head"; return 1; }
  # Latest completed Copilot review of this exact head, across every page.
  latest=""; cursor=""
  while : ; do
    if [ -z "$cursor" ]; then args=(); else args=(-F after="$cursor"); fi
    page=$(gh api graphql "${args[@]}" \
      -f query='query($owner:String!,$repo:String!,$pr:Int!,$after:String) {
        repository(owner:$owner, name:$repo) {
          pullRequest(number:$pr) {
            reviews(first:100, after:$after) {
              pageInfo { hasNextPage endCursor }
              nodes { author { login } state commit { oid } comments { totalCount } body }
            }
          }
        }
      }' -F owner="$OWNER" -F repo="$REPO" -F pr="$PR") \
      || { echo "BLOCKED: the review query failed"; return 1; }
    found=$(echo "$page" | jq -c --arg login "$login" --arg head "$head" \
      '[.data.repository.pullRequest.reviews.nodes[]
        | select(.author.login==$login and .commit.oid==$head
                 and .state!="PENDING" and .state!="DISMISSED")] | last // empty') \
      || { echo "BLOCKED: cannot parse the reviews"; return 1; }
    [ -n "$found" ] && latest="$found"
    has=$(echo "$page" | jq -r '.data.repository.pullRequest.reviews.pageInfo.hasNextPage')
    [ "$has" = "true" ] || break
    cursor=$(echo "$page" | jq -r '.data.repository.pullRequest.reviews.pageInfo.endCursor')
  done
  [ -n "$latest" ] || { echo "BLOCKED: no completed Copilot review of $head"; return 1; }
  n=$(echo "$latest" | jq '.comments.totalCount')
  [ "$n" -eq 0 ] || { echo "BLOCKED: the Copilot review of $head left $n comment(s)"; return 1; }
  # Newer Copilot reviews end their summary with a verdict heading, sometimes
  # for a finding with no inline comment: only "Approval recommended" counts.
  # Older summaries have no verdict: only "generated no comments" counts.
  # Anything else, such as a review that failed to run, does not count.
  # The verdict must be a heading of its own outside code fences, so a quoted
  # example never counts, and any other verdict heading anywhere blocks.
  verdict=$(echo "$latest" | jq -r '
    def outside_fences: reduce split("\n")[] as $line ({fence: "", out: []};
        ([$line | capture("^ {0,3}(?<f>`{3,}|~{3,})(?<rest>.*)$")] | first) as $m
        | if .fence == "" then (if $m then .fence = $m.f else .out += [$line] end)
          elif $m and $m.f[0:1] == .fence[0:1] and ($m.f | length) >= (.fence | length)
            and ($m.rest | test("^\\s*$")) then .fence = ""
          else . end) | .out;
    (.body // "" | gsub("\r"; "")) as $body
    | if $body | contains("ccr-overview") then
      (if ([$body | outside_fences[] | select(test("^#{1,6} +(🟢 *)?Approval recommended *$"))] | length) > 0
          and ($body | test("(^|\n)#{1,6} [^\n]*(Changes recommended|Needs a closer look)") | not)
        then "approve" else "other" end)
    elif $body | test("generated no (new )?comments") then "approve" else "other" end') \
    || { echo "BLOCKED: cannot read the review summary"; return 1; }
  [ "$verdict" = approve ] || {
    echo "BLOCKED: the summary of the Copilot review of $head does not recommend approval. Address what it says (Step 4), or request the review again if it failed (Step 2)."; return 1; }
  # Unresolved threads, across every page.
  cursor=""
  while : ; do
    if [ -z "$cursor" ]; then args=(); else args=(-F after="$cursor"); fi
    page=$(gh api graphql "${args[@]}" \
      -f query='query($owner:String!,$repo:String!,$pr:Int!,$after:String) {
        repository(owner:$owner, name:$repo) {
          pullRequest(number:$pr) {
            reviewThreads(first:100, after:$after) {
              pageInfo { hasNextPage endCursor }
              nodes { isResolved }
            }
          }
        }
      }' -F owner="$OWNER" -F repo="$REPO" -F pr="$PR") \
      || { echo "BLOCKED: the thread query failed"; return 1; }
    n=$(echo "$page" | jq '[.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved==false)] | length') \
      || { echo "BLOCKED: cannot parse the threads"; return 1; }
    unresolved=$(( unresolved + n ))
    has=$(echo "$page" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.hasNextPage')
    [ "$has" = "true" ] || break
    cursor=$(echo "$page" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.endCursor')
  done
  [ "$unresolved" -eq 0 ] || { echo "BLOCKED: $unresolved unresolved thread(s)"; return 1; }
  # Evidence is stale if anyone pushed while we were checking.
  now=$(gh pr view "$PR" --repo "$OWNER/$REPO" --json headRefOid -q .headRefOid) \
    || { echo "BLOCKED: cannot reread the PR head"; return 1; }
  [ "$now" = "$head" ] || { echo "BLOCKED: head moved from $head to $now; review again"; return 1; }
  echo "CLEAR: Copilot reviewed $head with no new comments and a clean summary, and no thread is unresolved."
}
check_clearance
```

If the check prints `BLOCKED`, go back to the step that fixes the reason:
Step 2 for a missing or stale review, Step 3 for unresolved threads, and
Step 4 for a summary that does not recommend approval.

### Step 10: Report

Report the final status to the user with:

- PR URL.
- Total review rounds executed.
- Brief one-line summary of what each round addressed.
- The exact head SHA and the `CLEAR` or `BLOCKED` line from Step 9.
- Final state: lint/typecheck/test counts, build status if rebuilt.
- The state of each [separate merge gate](#separate-merge-gates). Say which
  ones are still open. Do not report the PR as ready to merge while any
  gate is open.

## Separate merge gates

`CLEAR` from Step 9 means only that the Copilot review gate is met for that
head. Each of these is a separate gate, checked on the same head:

- **CI:** every required check passed. A skipped, cancelled or missing
  required check is not a pass.
- **Independent review (private repositories):** an independent review of
  the exact head was clean. Where the hosted review is not available, this
  is the review gate.
- **Approvals:** every required human approval is present.
- **Conflicts:** the branch merges cleanly into its base.
- **Visual changes:** the owner approved any change that needs a visual
  check (UI, images, layout, rendered pages). An agent's own look does not
  count.

This command shows the first three. Read every required check, not only the
summary:

```bash
gh pr view "$PR" --repo "$OWNER/$REPO" --json headRefOid,mergeable,reviewDecision,statusCheckRollup
```

This skill never merges. Merging is the owner's decision.

## Stop conditions

- **Done:** Step 9 prints `CLEAR` for the current head.
- **Blocked, report and wait:** no completed Copilot review of the current
  head arrived before the poll ended. Report the head SHA and how long you
  waited. Do not call the PR clear.
- **Blocked, report and wait:** a query or request failed and a retry did
  not fix it.
- **Blocked, fix the cause:** Step 6a or 6b printed `BLOCKED`. Fix what it
  names, for example get the independent review in a private repository,
  then run that block again. Never push another way.
- **Stop, ask the user:** CI fails on the PR after a push. Surface the
  failure before iterating further.
- **Stop, ask the user:** Copilot returns the same comment three rounds in a
  row despite being addressed. It is likely a false positive that needs a
  reply rather than a code change.
- **Stop, report:** the PR was closed or merged externally.

## Anti-patterns (do not do)

- Do not skip the review request after `gh pr create`. Copilot is not
  assigned automatically.
- Do not resolve threads without addressing them.
- Do not dismiss reviews (`gh pr review --dismiss`) to bypass feedback.
- Do not edit only the flagged line when the same pattern exists elsewhere.
- Do not add a `Co-authored-by:` trailer to any commit.
- Do not stage with `git add -A` or `git add .`.
- Do not push with a bare `git push` or with force.
- Do not push `HEAD` or a branch name after testing or reviewing a commit:
  push the commit id that was checked (`<sha>:refs/heads/<branch>`).
- Do not push in a private repository before an independent review of
  exactly that commit is clean, and do not set `REVIEWED_SHA` before it.
- Do not hardcode bot node IDs in `requestReviews` GraphQL mutations.
- Do not request a review with the returned login; request with `@copilot`.
- Do not stop after one round without confirming a clean follow-up review.
- Do not treat a timeout, a missing review or a review of an older commit as
  clearance.

## See also

- [Shared AGENTS.md: Pull Request Review Workflow](https://github.com/jamesconsultingllc/gh-misc-tools/blob/main/agents/templates/_shared/AGENTS.md#pull-request-review-workflow)
- The target repo's own `AGENTS.md` for repo-specific lint/test commands.
