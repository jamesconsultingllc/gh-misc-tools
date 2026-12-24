#!/usr/bin/env bash
# Runs Step 6a (commit) and Step 6b (push) of the iterate-pr-review SKILL.md
# against stubbed GitHub answers and a local bare repository.
# Nothing uses the network.
# Run: bash tests/iterate-pr-review-push.test.sh [another SKILL.md]
# Each case prints: <last status> local:<same|new> remote:<same|new>
#   local  = did HEAD move from the PR head, remote = did the PR branch move.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
f=$(realpath "${1:-$ROOT/agents/skills/iterate-pr-review/SKILL.md}"); T=$(mktemp -d); trap 'cd /; rm -rf "$T"' EXIT; pass=0; fail=0
x(){ tr -d '\r' < "$f" | awk -v w="$1" '/^```bash/{b="";p=1;next} /^```/{if(p&&index(b,w))printf "%s",b;p=0} p{b=b $0 "\n"}'; }
x 'commit_fix() {' > "$T/commit.sh"; x 'push_fix() {' > "$T/push.sh"
for s in commit push; do [ -s "$T/$s.sh" ] && bash -n "$T/$s.sh" || { echo "WRONG  no valid $s block in $f"; exit 9; }; done
UP='{"message":"Upgrade to GitHub Pro or make this repository public to enable this feature.","status":"403"}'
OWNER=acme REPO=app PR=7
ans(){ case $1 in none)echo 0;; yes)echo 1;; 404)echo '{"message":"Branch not protected","status":"404"}';return 1;; plan)echo "$UP";return 1;; 403)echo '{"message":"Resource not accessible","status":"403"}';return 1;; 500)echo '{"message":"Server Error","status":"500"}';return 1;; net)return 1;; esac; }
gh(){ local r="$*"; case $r in
  *rules/branches*) ans "$RULES";;
  *protection*) ans "$CLASSIC";;
  *visibility*) [ -z "${MOVE:-}" ] || git commit -q --allow-empty -m moved  # HEAD moves after Step 6b read it
    case $VIS in public|private|internal) echo "$VIS";; null) :;; *) ans "$VIS";; esac;;
  *"api repos/acme/app "*) case $DEF in ok) echo main;; same) echo fix-1;; null) :;; *) ans "$DEF";; esac;;
  *headRefOid,*) git --git-dir="$D/r.git" rev-parse fix-1; printf 'fix-1\nmain\nacme/app\nfix-1\n';;
  *headRefOid*) git --git-dir="$D/r.git" rev-parse fix-1;;
  *) echo "unexpected gh call: $r" >&2; return 1;; esac; }
setup(){ D=$(mktemp -d "$T/c.XXXX"); git init -q --bare "$D/r.git"; git init -q -b fix-1 "$D/w"; cd "$D/w" || exit 1
  git config user.name t; git config user.email t@example.invalid
  mkdir src; echo a > src/example.ts; echo a > src/example.test.ts; git add .; git commit -qm a
  git remote add origin https://github.com/acme/app.git; git config "url.$D/r.git.insteadOf" https://github.com/acme/app.git
  git push -q origin fix-1; echo b >> src/example.ts; base=$(git rev-parse HEAD); }
step(){ . "$T/$1.sh" > "$D/out" 2>&1; grep -oE '^(COMMITTED|PUSHED|BLOCKED)' "$D/out" | tail -1; }
state(){ local l=same r=same; [ "$(git rev-parse HEAD)" = "$base" ] || l=new; [ "$(git --git-dir="$D/r.git" rev-parse fix-1)" = "$base" ] || r=new; echo "local:$l remote:$r"; }
reject(){ printf '#!/bin/sh\nexit 1\n' > "$D/r.git/hooks/pre-receive"; chmod +x "$D/r.git/hooks/pre-receive"; }
accept(){ rm -f "$D/r.git/hooks/pre-receive"; }
# Which commit the PR branch holds: the one given ($1), or another.
pushed(){ [ "$(git --git-dir="$D/r.git" rev-parse fix-1)" = "$1" ] && echo checked || echo other; }
# The normal flow: commit, review when REVIEW names a commit, then push.
flow(){ setup; step commit > /dev/null; [ -n "${REVIEW:-}" ] && REVIEWED_SHA=$(git rev-parse $REVIEW); echo "$(step push) $(state)"; }
t(){ local name=$1 want=$2 got; shift 2
  got=$( ( RULES=none CLASSIC=404 VIS=public DEF=ok REVIEW= REVIEWED_SHA= MOVE=; eval "$*" ) 2>&1 | tail -1 )
  if [ "$got" = "$want" ]; then echo "ok     $name: $got"; pass=$((pass+1)); else echo "WRONG  $name: got '$got', want '$want'"; fail=$((fail+1)); fi; }
B0='BLOCKED local:same remote:same'; B1='BLOCKED local:new remote:same'; P='PUSHED local:new remote:new'
# Branch and rule guards: they stop before anything is committed.
t "public, no rules" "$P" flow
t "private free plan, reviewed" "$P" RULES=plan CLASSIC=plan VIS=private REVIEW=HEAD flow
t "ruleset needs PR" "$B0" RULES=yes flow
t "classic rule needs PR" "$B0" CLASSIC=yes flow
t "classic 500" "$B0" CLASSIC=500 flow
t "classic no network" "$B0" CLASSIC=net flow
t "classic refused" "$B0" CLASSIC=403 flow
t "ruleset 500" "$B0" RULES=500 flow
t "ruleset no network" "$B0" RULES=net flow
t "ruleset 404" "$B0" RULES=404 flow
t "default branch is the PR branch" "$B0" DEF=same flow
t "default branch 500" "$B0" DEF=500 flow
t "default branch no network" "$B0" DEF=net flow
t "default branch empty" "$B0" DEF=null flow
# Visibility and the private-repository review: the commit stays local.
t "private, not reviewed" "$B1" VIS=private flow
t "private, review of this commit" "$P" VIS=private REVIEW=HEAD flow
t "private, review of another commit" "$B1" VIS=private REVIEW=HEAD^ flow
t "private, review given as a short SHA" "$B1" VIS=private REVIEW="'--short HEAD'" flow
t "internal, not reviewed" "$B1" VIS=internal flow
t "internal, review of this commit" "$P" VIS=internal REVIEW=HEAD flow
t "visibility 500" "$B1" VIS=500 flow
t "visibility no network" "$B1" VIS=net flow
t "visibility refused" "$B1" VIS=403 flow
t "visibility empty" "$B1" VIS=null flow
# Order and retries.
t "push block without the commit block" "$B0" 'setup; echo "$(step push) $(state)"'
t "two local commits on top of the PR head" "$B1" 'setup; step commit >/dev/null; git commit -q --allow-empty -m extra; echo "$(step push) $(state)"'
t "local branch has another name" "$P" 'setup; git checkout -q -b other; step commit >/dev/null; echo "$(step push) $(state)"'
t "only the listed files are committed" "COMMITTED other.txt:staged" 'setup; echo x > other.txt; git add other.txt; s=$(step commit); git diff --quiet HEAD^ HEAD -- other.txt && git diff --cached --name-only | grep -qx other.txt && echo "$s other.txt:staged"'
# HEAD moves between the checks and the push: only the checked commit may reach the PR.
t "public: HEAD moves after the checks" "$P pushed:checked" \
  'MOVE=1; setup; step commit >/dev/null; c=$(git rev-parse HEAD); s=$(step push); echo "$s $(state) pushed:$(pushed "$c")"'
t "private, reviewed: HEAD moves after the checks" "$P pushed:checked" \
  'VIS=private MOVE=1; setup; step commit >/dev/null; c=$(git rev-parse HEAD); REVIEWED_SHA=$c; s=$(step push); echo "$s $(state) pushed:$(pushed "$c")"'
t "public: push fails, then retry" "BLOCKED>$P" 'setup; step commit >/dev/null; reject; a=$(step push); accept; echo "$a>$(step push) $(state)"'
t "private: push fails, fix changes files, review again" "BLOCKED>BLOCKED>BLOCKED>$P files:2" \
  'VIS=private; setup; step commit >/dev/null; REVIEWED_SHA=$(git rev-parse HEAD); reject; a=$(step push); accept
   echo c >> src/example.test.ts; b=$(step push); step commit >/dev/null; c=$(step push)
   REVIEWED_SHA=$(git rev-parse HEAD); d="$(step push) $(state)"
   [ "$(git --git-dir="$D/r.git" rev-parse fix-1^)" = "$base" ] || d="$d not-one-commit"
   echo "$a>$b>$c>$d files:$(git --git-dir="$D/r.git" diff --name-only "$base" fix-1 | wc -l | tr -d " ")"'
echo "passed $pass failed $fail"; [ "$fail" -eq 0 ]
