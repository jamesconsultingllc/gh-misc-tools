#!/usr/bin/env bash
# Tests for the gh-misc-tools dispatcher.
# A fake pwsh records every call, so nothing is installed and nothing uses
# the network. Run: bash tests/gh-misc-tools.test.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="$ROOT/gh-misc-tools"
BASH_BIN="$(command -v bash)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

FAKE_BIN="$WORK/bin"
mkdir -p "$FAKE_BIN"
cat > "$FAKE_BIN/pwsh" <<'EOF'
#!/usr/bin/env bash
# Fake pwsh: log each argument in brackets, then fail if asked to.
{ echo "---"; for a in "$@"; do printf '[%s]\n' "$a"; done; } >> "$FAKE_PWSH_LOG"
for a in "$@"; do
    if [[ -n "${FAKE_PWSH_FAIL_ON:-}" && "$a" == "$FAKE_PWSH_FAIL_ON" ]]; then exit 7; fi
done
exit 0
EOF
chmod +x "$FAKE_BIN/pwsh"

# A PATH that has dirname, which the dispatcher needs, but no pwsh.
# The shim is pure Bash so it works on Linux and in Git Bash alike.
NO_PWSH_BIN="$WORK/nopwsh"
mkdir -p "$NO_PWSH_BIN"
cat > "$NO_PWSH_BIN/dirname" <<EOF
#!$BASH_BIN
if [[ "\$1" != */* ]]; then echo .; else p="\${1%/*}"; echo "\${p:-/}"; fi
EOF
chmod +x "$NO_PWSH_BIN/dirname"

export FAKE_PWSH_LOG="$WORK/pwsh.log"
PASS=0
FAIL=0
OUT=""
ERR=""
CODE=0

run() {
    : > "$FAKE_PWSH_LOG"
    OUT="$(PATH="$FAKE_BIN:$PATH" "$BASH_BIN" "$CLI" "$@" 2> "$WORK/stderr")"
    CODE=$?
    ERR="$(cat "$WORK/stderr")"
}

check() {
    local name="$1"; shift
    if "$@"; then
        PASS=$((PASS + 1)); echo "ok   - $name"
    else
        FAIL=$((FAIL + 1)); echo "FAIL - $name"
        echo "       exit=$CODE"
        echo "       stdout: ${OUT//$'\n'/ | }"
        echo "       stderr: ${ERR//$'\n'/ | }"
        echo "       pwsh log: $(tr '\n' ' ' < "$FAKE_PWSH_LOG")"
    fi
}

contains() { [[ "$1" == *"$2"* ]]; }
log_has() { grep -qxF -- "$1" "$FAKE_PWSH_LOG"; }
log_calls() { grep -c -- '^---$' "$FAKE_PWSH_LOG"; }

expected_skills() {
    for f in "$ROOT"/agents/skills/*/SKILL.md; do basename "$(dirname "$f")"; done | sort
}

# help
run help
check "help exits 0 and prints usage" eval '[[ $CODE -eq 0 ]] && contains "$OUT" "USAGE"'
run
check "no subcommand prints usage" eval '[[ $CODE -eq 0 ]] && contains "$OUT" "SUBCOMMANDS"'

# errors
run frobnicate
check "unknown subcommand exits 2" eval '[[ $CODE -eq 2 ]] && contains "$ERR" "unknown subcommand"'
run deploy-skill
check "deploy-skill without a name exits 2" eval '[[ $CODE -eq 2 ]] && [[ $(log_calls) -eq 0 ]]'

OUT="$(PATH="$NO_PWSH_BIN" "$BASH_BIN" "$CLI" deploy-skill some-skill 2> "$WORK/stderr")"
CODE=$?
ERR="$(cat "$WORK/stderr")"
check "deploy-skill without pwsh exits 127" eval '[[ $CODE -eq 127 ]] && contains "$ERR" "pwsh"'

# list
run list
check "list prints every skill folder that has SKILL.md" eval '[[ $CODE -eq 0 ]] && [[ "$OUT" == "$(expected_skills)" ]]'

# deploy-skill forwarding
run deploy-skill my-skill -TargetRepoPath "" -Agent copilot -Ref "a b"
check "deploy-skill calls pwsh once with the deploy script" eval '[[ $CODE -eq 0 ]] && [[ $(log_calls) -eq 1 ]] && log_has "[$ROOT/agents/skills/Deploy-Skill.ps1]"'
check "deploy-skill passes the skill name" eval 'log_has "[-SkillName]" && log_has "[my-skill]"'
check "deploy-skill forwards an explicitly blank value" eval 'log_has "[-TargetRepoPath]" && log_has "[]"'
check "deploy-skill keeps spaces inside one argument" eval 'log_has "[a b]"'

FAKE_PWSH_FAIL_ON=my-skill run deploy-skill my-skill
check "deploy-skill returns the deployer's exit code" eval '[[ $CODE -eq 7 ]]'

# deploy-all
run deploy-all -Agent copilot
check "deploy-all runs once per skill" eval '[[ $CODE -eq 0 ]] && [[ $(log_calls) -eq $(expected_skills | wc -l) ]]'
check "deploy-all forwards extra arguments" eval '[[ $(grep -c -xF "[copilot]" "$FAKE_PWSH_LOG") -eq $(expected_skills | wc -l) ]]'

second="$(expected_skills | sed -n 2p)"
FAKE_PWSH_FAIL_ON="$second" run deploy-all
check "deploy-all exits nonzero when one skill fails" eval '[[ $CODE -ne 0 ]]'
check "deploy-all stops at the first failure with its exit code" eval '[[ $CODE -eq 7 ]] && [[ $(log_calls) -eq 2 ]]'

echo
echo "$PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
