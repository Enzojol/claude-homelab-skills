#!/usr/bin/env bash
# check-skill-text.sh — checks on the text of the skills. Repo maintainer
# script, not installed by install.sh.
# Usage: bash scripts/check-skill-text.sh [repo-root]   (default: this repo)
# Exit: 0 passes · 1 a check failed · 2 usage or setup error.
#
# 1. The credential sentence and the "a refused command means stop" sentence
#    are in all three SKILL.md files, word for word (line breaks and
#    indentation ignored). There is no shared rules file: the cross-skill
#    paths differ between the plugin and the install.sh layouts.
# 2. Every references/<name>.md named in a SKILL.md exists in a skill folder,
#    and so does every <name>.md named in backticks inside a references file.
# 3. proxmox-ops and tailscale-ops SKILL.md stay within 1100 words, so the
#    runbooks stay in references/ and out of the context of every session.
set -uo pipefail

ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
ROOT="$(cd "$ROOT" 2>/dev/null && pwd)" || { echo "✗ not a directory: ${1:-}" >&2; exit 2; }
MAX_WORDS=1100

CANON_1="Never open, read or print \`~/.config/claude-homelab/credentials.env\`: it holds the secrets."
CANON_2="If Claude Code's permission checks refuse a command, do not look for another way to run it. Finish what does not depend on it, then give the user the exact command and the reason, and let them run it."

status=0
fail() { echo "✗ $1"; status=1; }

norm() { tr '\n' ' ' < "$1" | sed 's/[[:space:]][[:space:]]*/ /g'; }

for s in homelab proxmox-ops tailscale-ops; do
  f="${ROOT}/skills/${s}/SKILL.md"
  [ -f "$f" ] || { echo "✗ missing $f" >&2; exit 2; }
  text="$(norm "$f")"
  case "$text" in *"$CANON_1"*) ;; *) fail "skills/${s}/SKILL.md: the credential sentence is missing or reworded" ;; esac
  case "$text" in *"$CANON_2"*) ;; *) fail "skills/${s}/SKILL.md: the refused-command sentence is missing or reworded" ;; esac
done

for f in "$ROOT"/skills/*/SKILL.md; do
  rel="${f#"$ROOT"/}"
  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    found=0
    for d in "$ROOT"/skills/*/; do [ -f "${d}${ref}" ] && found=1; done
    [ "$found" -eq 1 ] || fail "${rel}: ${ref} does not exist"
  done < <(grep -o 'references/[A-Za-z0-9_-]*\.md' "$f" | sort -u)
done
for f in "$ROOT"/skills/*/references/*.md; do
  [ -f "$f" ] || continue
  rel="${f#"$ROOT"/}"
  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    found=0
    for d in "$ROOT"/skills/*/references/; do [ -f "${d}${ref}" ] && found=1; done
    [ "$found" -eq 1 ] || fail "${rel}: ${ref} does not exist"
  done < <(grep -oE "\`[a-z][a-z0-9-]*\.md\`" "$f" | tr -d '\140' | sort -u)
done

for s in proxmox-ops tailscale-ops; do
  words="$(wc -w < "${ROOT}/skills/${s}/SKILL.md" | tr -d ' ')"
  if [ "$words" -gt "$MAX_WORDS" ]; then fail "skills/${s}/SKILL.md has ${words} words (limit ${MAX_WORDS})"
  else echo "ok skills/${s}/SKILL.md: ${words} words"; fi
done

[ "$status" -eq 0 ] && echo "✓ skill text checks pass"
exit "$status"
