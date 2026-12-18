#!/usr/bin/env bash
# check-frontmatter.sh — check the frontmatter of every skills/*/SKILL.md.
# Repo maintainer script, not installed by install.sh.
# Usage: bash scripts/check-frontmatter.sh [repo-root]   (default: this repo)
# Exit: 0 passes (warnings allowed) · 1 a check failed · 2 usage or setup error.
#
# Errors:
#   - name missing, or different from the folder name
#   - description missing, empty, or longer than 1024 characters (Agent Skills
#     spec limit, counted after folding the lines)
#   - a top-level key that is neither in the Agent Skills spec nor one of the
#     Claude Code extensions this repo uses on purpose
# Warnings (reported, do not fail): the Claude Code extension keys themselves,
# because other Agent Skills clients ignore them or reject them.
set -uo pipefail

ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
ROOT="$(cd "$ROOT" 2>/dev/null && pwd)" || { echo "✗ not a directory: ${1:-}" >&2; exit 2; }

SPEC_KEYS=" name description license compatibility metadata allowed-tools "
EXT_KEYS=" hooks disable-model-invocation "

status=0
checked=0
for f in "$ROOT"/skills/*/SKILL.md; do
  [ -f "$f" ] || continue
  checked=$((checked + 1))
  folder="$(basename "$(dirname "$f")")"
  rel="skills/${folder}/SKILL.md"
  fail() { echo "✗ ${rel}: $1"; status=1; }

  if [ "$(sed -n 1p "$f")" != "---" ]; then fail "no frontmatter (first line is not ---)"; continue; fi
  fm="$(awk 'NR == 1 { next } /^---[[:space:]]*$/ { exit } { print }' "$f")"
  if [ -z "$fm" ] || ! awk 'NR > 1 && /^---[[:space:]]*$/ { found = 1 } END { exit !found }' "$f"; then
    fail "frontmatter is not closed by a --- line"; continue
  fi

  # Top-level keys: lines that start in column 0 with "key:".
  keys="$(printf '%s\n' "$fm" | sed -n 's/^\([A-Za-z_][A-Za-z0-9_-]*\):.*/\1/p')"
  for k in $keys; do
    case "$SPEC_KEYS" in *" $k "*) continue ;; esac
    case "$EXT_KEYS" in
      *" $k "*) echo "! ${rel}: '${k}' is a Claude Code extension, not in the Agent Skills spec" ;;
      *) fail "unknown frontmatter key '${k}'" ;;
    esac
  done

  # Value of a top-level key: the text after "key:" plus its indented
  # continuation lines, folded to one line (handles > and | block scalars).
  value_of() {
    printf '%s\n' "$fm" | awk -v key="$1" '
      BEGIN { inkey = 0; out = "" }
      /^[A-Za-z_][A-Za-z0-9_-]*:/ {
        inkey = 0
        n = index($0, ":")
        if (substr($0, 1, n - 1) == key) { inkey = 1; v = substr($0, n + 1); out = v }
        next
      }
      inkey && /^[[:space:]]/ { out = out " " $0; next }
      inkey && /^[[:space:]]*$/ { next }
      END { print out }' | sed -e 's/^[[:space:]]*[>|][-+]*[[:space:]]*//' -e 's/[[:space:]][[:space:]]*/ /g' -e 's/^ //' -e 's/ $//'
  }

  name="$(value_of name)"
  name="${name#\"}"; name="${name%\"}"
  if [ -z "$name" ]; then fail "name is missing"
  elif [ "$name" != "$folder" ]; then fail "name '${name}' differs from the folder '${folder}'"; fi

  desc="$(value_of description)"
  len=${#desc}
  if [ "$len" -lt 1 ]; then fail "description is missing or empty"
  elif [ "$len" -gt 1024 ]; then fail "description is ${len} characters (limit 1024)"
  else echo "ok ${rel}: description ${len} characters"; fi
done

if [ "$checked" -eq 0 ]; then echo "✗ no skills/*/SKILL.md under ${ROOT}" >&2; exit 2; fi
[ "$status" -eq 0 ] && echo "✓ frontmatter of ${checked} skills passes"
exit "$status"
