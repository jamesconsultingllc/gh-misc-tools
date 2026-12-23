#!/usr/bin/env bash
# Tests the version-file part of the back-merge (release step 5) in
# agents/templates/_shared/AGENTS.md. It runs the documented commands in
# throwaway repositories, with origin/develop and origin/main as local refs,
# so nothing uses the network. Needs git and jq.
# Run: bash tests/back-merge-version.test.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DOC="$ROOT/agents/templates/_shared/AGENTS.md"
WORK="$(mktemp -d)"
trap 'cd / && rm -rf "$WORK"' EXIT
command -v jq > /dev/null || { echo "FAIL: jq is required"; exit 1; }

# The commands from the merge to the end of the version-file block.
SNIPPET="$WORK/snippet.sh"
tr -d '\r' < "$DOC" |
  awk '/^git merge --no-ff --no-commit origin\/main$/ { p = 1 } p { print } p && /^fi$/ { exit }' > "$SNIPPET"
if ! grep -q '^fi$' "$SNIPPET" || ! bash -n "$SNIPPET"; then
  echo "FAIL: cannot find the back-merge version-file block in $DOC"; exit 1
fi

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "ok   $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL $1: $2"; }

# put <file> <text>: writes JSON files in jq's layout, one field per line.
put() { case $1 in *.json) printf '%s\n' "$2" | jq . > "$1" ;; *) printf '%s\n' "$2" > "$1" ;; esac; }
# repo <name> <file> <base> <develop> <main>: makes a repository where
# develop and main each changed <file> from <base>, then starts the
# back-merge branch from origin/develop.
repo() {
  local d="$WORK/$1"
  git init -q -b main "$d" && cd "$d" || exit 1
  git config user.name test && git config user.email test@example.invalid && git config core.autocrlf false
  put "$2" "$3" && echo a > other.txt && git add . && git commit -qm base
  git checkout -q -b develop
  put "$2" "$4" && echo dev > dev.txt && git add . && git commit -qm develop
  git checkout -q main
  put "$2" "$5" && git add . && git commit -qm main
  git update-ref refs/remotes/origin/develop develop
  git update-ref refs/remotes/origin/main main
  git checkout -q -b merge/into-develop origin/develop
}
run() { VERSION_FILE=$1 bash "$SNIPPET" > "$WORK/out" 2>&1; }
field() { jq -c "$2" "$1"; }

repo pkg package.json \
  '{"name":"app","version":"2.0.0-alpha","dependencies":{},"scripts":{"test":"old"}}' \
  '{"name":"app","version":"2.1.0-alpha","dependencies":{"a":"1.0.0"},"scripts":{"test":"old"}}' \
  '{"name":"app","version":"2.0.0","dependencies":{},"scripts":{"test":"fixed in the hotfix"}}'
if run package.json &&
  [ "$(field package.json .version)" = '"2.1.0-alpha"' ] &&
  [ "$(field package.json .scripts.test)" = '"fixed in the hotfix"' ] &&
  [ "$(field package.json .dependencies)" = '{"a":"1.0.0"}' ] &&
  git diff --quiet -- package.json && ! git diff --cached --quiet origin/develop -- package.json; then
  pass "package.json keeps develop's version and takes main's other change"
else
  fail "package.json keeps develop's version and takes main's other change" "$(cat "$WORK/out"; cat package.json)"
fi

repo next package.json \
  '{"name":"app","version":"2.0.0-alpha","description":"old"}' \
  '{"name":"app","version":"2.1.0-alpha","description":"old"}' \
  '{"name":"app","version":"2.0.0","description":"new"}'
if run package.json &&
  [ "$(field package.json .version)" = '"2.1.0-alpha"' ] &&
  [ "$(field package.json .description)" = '"new"' ]; then
  pass "a change on the line next to the version still merges"
else
  fail "a change on the line next to the version still merges" "$(cat "$WORK/out"; cat package.json)"
fi

repo nbgv version.json \
  '{"version":"2.0-alpha","publicReleaseRefSpec":["^refs/heads/main$"]}' \
  '{"version":"2.1-alpha","publicReleaseRefSpec":["^refs/heads/main$"]}' \
  '{"version":"2.0","publicReleaseRefSpec":["^refs/heads/main$","^refs/tags/v\\d+\\.\\d+$"]}'
if run version.json &&
  [ "$(field version.json .version)" = '"2.1-alpha"' ] &&
  [ "$(field version.json '.publicReleaseRefSpec | length')" = 2 ]; then
  pass "version.json keeps develop's version and takes main's new field value"
else
  fail "version.json keeps develop's version and takes main's new field value" "$(cat "$WORK/out"; cat version.json)"
fi

repo same package.json \
  '{"name":"app","version":"2.1.0-alpha","license":"none"}' \
  '{"name":"app","version":"2.1.0-alpha","license":"none"}' \
  '{"name":"app","version":"2.0.1","license":"MIT"}'
if run package.json &&
  [ "$(field package.json .version)" = '"2.1.0-alpha"' ] &&
  [ "$(field package.json .license)" = '"MIT"' ]; then
  pass "develop's version stays when only main changed it"
else
  fail "develop's version stays when only main changed it" "$(cat "$WORK/out"; cat package.json)"
fi

repo conflict package.json \
  '{"name":"app","version":"2.0.0-alpha","description":"old"}' \
  '{"name":"app","version":"2.1.0-alpha","description":"develop text"}' \
  '{"name":"app","version":"2.0.0","description":"main text"}'
if ! run package.json; then
  pass "a conflict in another field stops"
else
  fail "a conflict in another field stops" "$(cat "$WORK/out")"
fi

repo xml Directory.Build.props \
  '<Project><PropertyGroup><Version>2.0.0-alpha</Version></PropertyGroup></Project>' \
  '<Project><PropertyGroup><Version>2.1.0-alpha</Version></PropertyGroup></Project>' \
  '<Project><PropertyGroup><Version>2.0.0</Version></PropertyGroup></Project>'
if ! run Directory.Build.props; then
  pass "a version file that is not JSON stops"
else
  fail "a version file that is not JSON stops" "$(cat "$WORK/out")"
fi

repo none package.json \
  '{"name":"app","version":"1.0.0"}' \
  '{"name":"app","version":"1.0.0"}' \
  '{"name":"app","version":"1.0.0","private":true}'
if run "" && [ "$(field package.json .private)" = true ]; then
  pass "no version file: the merge result stands"
else
  fail "no version file: the merge result stands" "$(cat "$WORK/out")"
fi

echo "passed $PASS failed $FAIL"
[ "$FAIL" -eq 0 ]
