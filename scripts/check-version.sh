#!/usr/bin/env bash
# Maintainer check: plugin.json version equals the newest released CHANGELOG heading.
# Usage: check-version.sh [repo-root]
set -euo pipefail
root="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
v=$(jq -r .version "$root/.claude-plugin/plugin.json")
top=$(grep -E '^## [0-9]+\.[0-9]+\.[0-9]+' "$root/CHANGELOG.md" | head -n 1 | sed -E 's/^## ([0-9]+\.[0-9]+\.[0-9]+).*/\1/' || true)
if [ -z "$top" ]; then echo "check-version: no released heading in CHANGELOG.md" >&2; exit 1; fi
if [ "$v" != "$top" ]; then
  echo "check-version: plugin.json says $v, CHANGELOG.md top release is $top" >&2
  exit 1
fi
echo "version check: $v matches the top released heading"
