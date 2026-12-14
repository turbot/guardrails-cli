#!/usr/bin/env bash
# Tests scripts/release-notes.sh. Run: tests/release-notes.test.sh
set -uo pipefail

script="$(cd "$(dirname "$0")/.." && pwd)/scripts/release-notes.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat >"$work/CHANGELOG.md" <<'EOF'
# Changelog

## v1.3.0 [unreleased]

## v1.2.0 [unreleased]

### _Breaking changes_

- `cli thing`: removed. (#120)

### _What's new?_

- `cli other`: does more (#121, #122), and the `#/policy/types/x` fragment stays.

## v1.1.0 [2026-11-06]

### _Bug fixes_

- `cli fix`: fixed. (#100)

## v1.0.0 [2026-10-01]

- First.
EOF

failures=0
# check <name> <expected status> <expected stdout or - to skip> <stderr pattern or -> <args...>
check() {
  local name="$1" want_status="$2" want_out="$3" want_err="$4"
  shift 4
  local out err status
  out=$("$script" "$@" 2>"$work/err")
  status=$?
  err=$(cat "$work/err")
  if [[ "$status" != "$want_status" ]]; then
    echo "FAIL $name: status $status, wanted $want_status (stderr: $err)"
    failures=$((failures + 1))
  elif [[ "$want_out" != "-" && "$out" != "$want_out" ]]; then
    echo "FAIL $name: stdout was:"
    echo "$out"
    echo "wanted:"
    echo "$want_out"
    failures=$((failures + 1))
  elif [[ "$want_err" != "-" && ! "$err" =~ $want_err ]]; then
    echo "FAIL $name: stderr '$err' does not match '$want_err'"
    failures=$((failures + 1))
  else
    echo "ok   $name"
  fi
}

check "a final release gets its dated section, without issue numbers" 0 "### _Bug fixes_

- \`cli fix\`: fixed." - 1.1.0 "$work/CHANGELOG.md"

check "a leading v is accepted" 0 "- First." - v1.0.0 "$work/CHANGELOG.md"

check "a pre-release gets its version's unreleased section, up to the next heading" 0 "### _Breaking changes_

- \`cli thing\`: removed.

### _What's new?_

- \`cli other\`: does more, and the \`#/policy/types/x\` fragment stays." - 1.2.0-rc.3 "$work/CHANGELOG.md"

check "a pre-release whose section is empty says so" 0 "No changes are recorded for v1.3.0 yet." - 1.3.0-rc.1 "$work/CHANGELOG.md"

check "a final release whose section is undated fails" 1 "" "is a final release, but its changelog heading is '## v1.2.0 \[unreleased\]'" 1.2.0 "$work/CHANGELOG.md"

check "build metadata counts as a final release" 1 "" "is a final release" 1.2.0+build.5 "$work/CHANGELOG.md"

check "a version with no section fails" 1 "" "has no section for v2.0.0" 2.0.0-rc.1 "$work/CHANGELOG.md"

check "a version that is a prefix of another does not match it" 1 "" "has no section for v1.1" 1.1 "$work/CHANGELOG.md"

check "a missing changelog fails" 1 "" "changelog not found" 1.1.0 "$work/missing.md"

check "wrong arguments print the usage" 2 "" "usage:" 1.1.0

if [[ "$failures" -gt 0 ]]; then
  echo "$failures failed"
  exit 1
fi
echo "all passed"
