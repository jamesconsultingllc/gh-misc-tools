#!/usr/bin/env bash
# Tests the gh fallback in agents/skills/apply-agent-instructions/SKILL.md:
# files are read only at a known commit. gh is a stub; nothing uses the network.
# Run: bash tests/apply-agent-instructions.test.sh
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BLOCK=$(tr -d '\r' < "$ROOT/agents/skills/apply-agent-instructions/SKILL.md" |
  awk '/^```bash/ { b = ""; p = 1; next } /^```/ { if (p && index(b, "default_branch")) printf "%s", b; p = 0 } p { b = b $0 "\n" }')
[ -n "$BLOCK" ] || { echo "FAIL: cannot find the gh block"; exit 1; }
SHA=1111111111111111111111111111111111111111
gh() {
  case "$2" in
    */contents/*) echo "READ $2" ;;
    */commits/*) printf '%s\n' "$COMMIT"; return "$COMMIT_EXIT" ;;
    *) printf '%s\n' "$BRANCH"; return "$BRANCH_EXIT" ;;
  esac
}
PASS=0; FAIL=0
check() { # <name> <expected output start> <branch> <exit> <commit> <exit>
  local out; BRANCH=$3 BRANCH_EXIT=$4 COMMIT=$5 COMMIT_EXIT=$6
  out=$(eval "$BLOCK" 2>&1)
  case "$out" in
    "$2"*) PASS=$((PASS + 1)); echo "ok   $1" ;;
    *) FAIL=$((FAIL + 1)); echo "FAIL $1: $out" ;;
  esac
}
check "reads at the commit" "READ repos/jamesconsultingllc/template-{stack}/contents/{path}?ref=$SHA" main 0 $SHA 0
check "commit lookup fails" BLOCKED main 0 '{"message":"Server Error"}' 1
check "commit lookup is empty" BLOCKED main 0 '' 0
check "commit lookup is not an id" BLOCKED main 0 null 0
check "branch lookup fails" BLOCKED '{"message":"Not Found"}' 1 $SHA 0
check "branch lookup is empty" BLOCKED '' 0 $SHA 0
echo "passed $PASS failed $FAIL"
[ "$FAIL" -eq 0 ]
