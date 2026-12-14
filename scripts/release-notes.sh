#!/usr/bin/env bash
# Prints the release notes for a CLI version: the body of its section in the CLI changelog.
#
#   scripts/release-notes.sh <version> <changelog>
#
# A final version (1.36.0) needs its section, dated (`## v1.36.0 [2026-12-14]`): a section still marked
# `[unreleased]`, or none at all, fails, so a release cannot go out before its changelog is ready.
# A pre-release (1.37.0-rc.1) takes the section of the version it leads to (`## v1.37.0 [unreleased]`),
# and says so when that section has no entries yet.
#
# Issue numbers such as `(#123)` are removed: they belong to the repository the changelog lives in, and
# here GitHub would link them to unrelated issues of this one.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <version> <changelog>" >&2
  exit 2
fi
version="${1#v}"
changelog="$2"
base="${version%%[-+]*}"

if [[ ! -f "$changelog" ]]; then
  echo "ERROR: changelog not found: $changelog" >&2
  exit 1
fi

# The section's heading, then its lines up to the next version heading.
section=$(awk -v heading="## v$base " '
  /^## v/ { if (found) exit; if (index($0, heading) == 1) { found = 1; print; next } }
  found { print }
' "$changelog")

if [[ -z "$section" ]]; then
  echo "ERROR: $changelog has no section for v$base" >&2
  exit 1
fi

title=$(head -n 1 <<<"$section")
if [[ "$version" == "$base" || "$version" == "$base+"* ]]; then
  if [[ ! "$title" =~ ^"## v$base ["[0-9]{4}-[0-9]{2}-[0-9]{2}"]" ]]; then
    echo "ERROR: v$base is a final release, but its changelog heading is '$title': date it first" >&2
    exit 1
  fi
fi

# The body, without the issue numbers and without blank lines at either end.
body=$(tail -n +2 <<<"$section" | sed -E 's/ \(#[0-9]+(, #[0-9]+)*\)//g' | awk '
  NF { for (; blanks > 0; blanks--) print ""; started = 1; print; next }
  started { blanks++ }
')

if [[ -z "$body" ]]; then
  echo "No changes are recorded for v$base yet."
else
  echo "$body"
fi
