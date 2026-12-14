#!/usr/bin/env bash
# Print the body of one version's section of the CLI changelog (turbot-core
# lib/@turbot/cli/CHANGELOG.md), without its "## v<version> [...]" heading.
#
# A pre-release or build suffix is dropped first, so 1.36.0-rc.5 prints the
# section for v1.36.0, which collects the changes made so far for that release.
# Prints nothing, and exits 0, when the changelog has no section for the version.
#
# usage: changelog-section.sh <version> <changelog-file>
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <version> <changelog-file>" >&2
  exit 2
fi

version="${1#v}"
base="${version%%[-+]*}"
changelog="$2"

if [[ ! -f "$changelog" ]]; then
  echo "changelog not found: $changelog" >&2
  exit 0
fi

awk -v heading="## v${base}" '
  # A heading line for the wanted version: "## v1.36.0" alone or followed by " [..]".
  index($0, heading) == 1 && (length($0) == length(heading) || substr($0, length(heading) + 1, 1) == " ") {
    found = 1
    next
  }
  found && /^## / { exit }
  found { print }
' "$changelog" |
  # trim leading and trailing blank lines
  sed -e '/./,$!d' | sed -e ':a' -e '/^\n*$/{$d;N;ba' -e '}'
