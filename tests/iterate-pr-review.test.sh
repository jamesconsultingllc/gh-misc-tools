#!/usr/bin/env bash
# Tests Step 9's check_clearance from agents/skills/iterate-pr-review/SKILL.md.
# gh is a shell function that returns canned GitHub answers, so nothing uses
# the network. Needs bash and jq.
# Run: bash tests/iterate-pr-review.test.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILL="$ROOT/agents/skills/iterate-pr-review/SKILL.md"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
command -v jq > /dev/null || { echo "FAIL: jq is required"; exit 1; }

# The bash block that defines check_clearance.
BLOCK="$WORK/clearance.sh"
tr -d '\r' < "$SKILL" |
  awk '/^```bash/ { b = ""; p = 1; next } /^```/ { if (p && index(b, "check_clearance() {")) printf "%s", b; p = 0 } p { b = b $0 "\n" }' > "$BLOCK"
if [ ! -s "$BLOCK" ] || ! bash -n "$BLOCK"; then
  echo "FAIL: cannot find the check_clearance block in $SKILL"; exit 1
fi

HEAD_SHA=1111111111111111111111111111111111111111
OLD_SHA=2222222222222222222222222222222222222222
# Canned answers. REVIEWS is the reviews array, THREADS the threads array.
# REVIEWS_FAIL=1 makes the review query fail.
gh() {
  case "$*" in
    *"pr view"*) echo "${NOW:-$HEAD_SHA}" ;;
    *"reviews(first"*)
      [ -z "${REVIEWS_FAIL:-}" ] || return 1
      printf '{"data":{"repository":{"pullRequest":{"reviews":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":%s}}}}}\n' "$REVIEWS" ;;
    *"reviewThreads(first"*)
      printf '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":%s}}}}}\n' "${THREADS:-[]}" ;;
    *) echo "unexpected gh call: $*" >&2; return 1 ;;
  esac
}
# review <commit> <inline comment count> <body>: one Copilot review as JSON.
review() {
  jq -cn --arg oid "$1" --argjson n "$2" --arg body "$3" \
    '{author: {login: "copilot-pull-request-reviewer"}, state: "COMMENTED", commit: {oid: $oid}, comments: {totalCount: $n}, body: $body}'
}
summary() { printf '<!-- ccr-overview-v2 -->\n\n## Pull request overview\n\nText.\n\n### %s\n\nWhy.\n' "$1"; }

PASS=0
FAIL=0
# check <name> <expected first word> : runs check_clearance with the
# current REVIEWS, THREADS, NOW and REVIEWS_FAIL.
check() {
  local out
  out=$(PR=10 OWNER=acme REPO=app bash -c "$(declare -f gh); HEAD_SHA=$HEAD_SHA; source '$BLOCK'" 2>&1 | tail -1)
  if [ "${out%%:*}" = "$2" ]; then
    PASS=$((PASS + 1)); echo "ok   $1: $out"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $1: got '$out', want $2"
  fi
}
export REVIEWS THREADS NOW REVIEWS_FAIL

REVIEWS="[$(review $HEAD_SHA 0 "$(summary '🟢 Approval recommended')")]"
check "approval verdict, no comments" CLEAR

REVIEWS="[$(review $HEAD_SHA 0 'Copilot reviewed 3 out of 3 changed files in this pull request and generated no comments.')]"
check "older summary without a verdict, no comments" CLEAR

REVIEWS="[$(review $HEAD_SHA 0 'Copilot reviewed 2 out of 2 changed files in this pull request and generated no new comments.')]"
check "older summary, no new comments" CLEAR

REVIEWS="[$(review $HEAD_SHA 0 'Copilot encountered an error and was unable to review this pull request. You can try again by re-requesting a review.')]"
check "review failed with an error" BLOCKED

REVIEWS="[$(review $HEAD_SHA 0 "Copilot wasn't able to review any files in this pull request.")]"
check "review could not read any file" BLOCKED

REVIEWS="[$(review $HEAD_SHA 0 '')]"
check "empty summary" BLOCKED

REVIEWS="[$(review $HEAD_SHA 0 "$(summary '🔵 Needs a closer look')")]"
check "needs a closer look, no inline comment" BLOCKED

REVIEWS="[$(review $HEAD_SHA 0 "$(summary '🟡 Changes recommended')")]"
check "changes recommended, no inline comment" BLOCKED

REVIEWS="[$(review $HEAD_SHA 0 '<!-- ccr-overview-v2 -->

## Pull request overview

No verdict heading.')]"
check "verdict marker without a verdict" BLOCKED

REVIEWS="[$(review $HEAD_SHA 0 "$(summary '🟡 Changes recommended')"),$(review $HEAD_SHA 0 "$(summary '🟢 Approval recommended')")]"
check "latest review approves" CLEAR

REVIEWS="[$(review $HEAD_SHA 0 "$(summary '🟢 Approval recommended')"),$(review $HEAD_SHA 0 "$(summary '🔵 Needs a closer look')")]"
check "latest review asks for a closer look" BLOCKED

quoted() { printf '<!-- ccr-overview-v2 -->\n\n%s\n### 🟢 Approval recommended\n%s\n\n%s\n' "$1" "$2" "$3"; }
REVIEWS="[$(review $HEAD_SHA 0 "$(quoted '```md' '```' '### 🔵 Needs a closer look')")]"
check "quoted approval, then needs a closer look" BLOCKED

REVIEWS="[$(review $HEAD_SHA 0 "$(quoted '```md' '```' 'No verdict.')")]"
check "quoted approval only" BLOCKED

REVIEWS="[$(review $HEAD_SHA 0 "$(quoted '~~~~' '~~~' 'Never closed.')")]"
check "approval in a fence that is never closed" BLOCKED

REVIEWS="[$(review $HEAD_SHA 0 "$(quoted '' '' '### 🟡 Changes recommended')")]"
check "both an approval and another verdict" BLOCKED

REVIEWS="[$(review $HEAD_SHA 0 "$(printf '<!-- ccr-overview-v2 -->\n\n### Not yet: Approval recommended after the fix\n')")]"
check "a heading that only mentions approval" BLOCKED

REVIEWS="[$(review $HEAD_SHA 0 "$(quoted '```sh
echo hi
```' '' 'Fine.')")]"
check "approval after a closed code fence" CLEAR

REVIEWS="[$(review $HEAD_SHA 1 "$(summary '🟢 Approval recommended')")]"
check "approval verdict with an inline comment" BLOCKED

REVIEWS="[$(review $OLD_SHA 0 "$(summary '🟢 Approval recommended')")]"
check "approval of an older commit" BLOCKED

REVIEWS="[$(review $HEAD_SHA 0 "$(summary '🟢 Approval recommended')")]"
THREADS='[{"isResolved":false}]'
check "approval with an unresolved thread" BLOCKED
THREADS='[]'

REVIEWS_FAIL=1
check "review query fails" BLOCKED
REVIEWS_FAIL=

echo "passed $PASS failed $FAIL"
[ "$FAIL" -eq 0 ]
