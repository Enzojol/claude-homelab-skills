#!/usr/bin/env bash
# refresh-refs.sh — compare the pinned reference files with their upstream
# source. Repo maintainer script, not installed by install.sh. No credentials,
# no scheduled run: you run it by hand.
#
# Usage:
#   bash scripts/refresh-refs.sh             print a diff stat per file; writes nothing
#   bash scripts/refresh-refs.sh --diff      same, then the unified diff of each changed file
#   bash scripts/refresh-refs.sh --write     replace the files that differ with the upstream
#                                            text and set their "Retrieved:" date to today
#   bash scripts/refresh-refs.sh --check-age [DAYS]
#                                            offline: warn about a "Retrieved:" date older than
#                                            DAYS (default 180); always exits 0 (used by CI)
#
# A reference file starts with comment lines, for example:
#   <!-- Source: https://example.com/page.md -->            (or "Sources: URL + URL")
#   <!-- Retrieved: 2026-07-19 -->
# followed by a blank line and the upstream text. Files with several sources are
# the upstream texts joined by a "---" line. The script re-downloads each URL into a
# temporary directory and compares. After --write, review `git diff` by hand and
# record what changed in CHANGELOG.md.
#
# Exit: 0 done (whether or not files differ) · 1 a download failed · 2 usage error.
# REFRESH_REFS_ROOT overrides the directory scanned (tests use it).
set -uo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${REFRESH_REFS_ROOT:-${SELF_DIR}/..}"
ROOT="$(cd "$ROOT" 2>/dev/null && pwd)" || { echo "✗ not a directory: ${REFRESH_REFS_ROOT:-}" >&2; exit 2; }

MODE=stat
MAX_AGE_DAYS=180
case "${1:-}" in
  "")          ;;
  --diff)      MODE="diff" ;;
  --write)     MODE="write" ;;
  --check-age) MODE=age; MAX_AGE_DAYS="${2:-180}" ;;
  *) echo "Usage: refresh-refs.sh [--diff | --write | --check-age [DAYS]]" >&2; exit 2 ;;
esac
case "$MAX_AGE_DAYS" in ''|*[!0-9]*) echo "✗ DAYS must be a number" >&2; exit 2 ;; esac

# Reference files that name a source in their first line.
REFS=()
while IFS= read -r f; do
  case "$(head -1 "$f")" in "<!-- Source: "*|"<!-- Sources: "*) REFS+=("$f") ;; esac
done < <(find "$ROOT/skills" -path '*/references/*.md' -type f | sort)
if [ "${#REFS[@]}" -eq 0 ]; then echo "✗ no reference file with a Source header under ${ROOT}/skills" >&2; exit 2; fi

epoch_of() { # epoch_of YYYY-MM-DD → seconds, GNU or BSD date
  date -d "$1" +%s 2>/dev/null || date -j -f '%Y-%m-%d' "$1" +%s 2>/dev/null
}

# ── --check-age: offline, warning only ─────────────────────────────────
if [ "$MODE" = age ]; then
  NOW=$(date +%s)
  for f in "${REFS[@]}"; do
    rel="${f#"$ROOT"/}"
    d=$(sed -n 's/^<!-- Retrieved: \([0-9-]*\) -->$/\1/p' "$f" | head -1)
    t=""; [ -n "$d" ] && t=$(epoch_of "$d")
    if [ -z "$t" ]; then msg="no readable 'Retrieved: YYYY-MM-DD' line"
    elif [ $(( (NOW - t) / 86400 )) -gt "$MAX_AGE_DAYS" ]; then
      msg="retrieved $d, $(( (NOW - t) / 86400 )) days ago (limit ${MAX_AGE_DAYS}): run scripts/refresh-refs.sh"
    else continue; fi
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::warning file=${rel}::${msg}"; else echo "! ${rel}: ${msg}"; fi
  done
  exit 0
fi

# ── download and compare ───────────────────────────────────────────────
WORK="$(mktemp -d "${TMPDIR:-/tmp}/refresh-refs.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
TODAY="$(date +%Y-%m-%d)"
FAILED=0
N_DIFF=0

body_of() { # text of a reference file without its leading comment lines and blank lines
  awk 'BEGIN{h=1} h && /^<!--/ {next} h && /^$/ {next} {h=0; print}' "$1"
}

for f in "${REFS[@]}"; do
  rel="${f#"$ROOT"/}"
  urls=$(head -1 "$f" | grep -oE 'https?://[^ ]+\.md')
  : > "${WORK}/upstream.md"; ok=1; first=1
  for u in $urls; do
    if ! curl -fsSL --connect-timeout 10 --max-time 60 -o "${WORK}/part.md" "$u" 2>/dev/null || [ ! -s "${WORK}/part.md" ]; then
      echo "✗ ${rel}: download failed: ${u}"; ok=0; FAILED=1; break
    fi
    if [ "$first" -eq 1 ]; then first=0; else printf '\n---\n\n' >> "${WORK}/upstream.md"; fi
    cat "${WORK}/part.md" >> "${WORK}/upstream.md"
  done
  [ "$ok" -eq 1 ] || continue

  body_of "$f" > "${WORK}/local.md"
  if cmp -s "${WORK}/local.md" "${WORK}/upstream.md"; then
    echo "= ${rel}: unchanged ($(wc -l < "${WORK}/local.md" | tr -d ' ') lines)"
    continue
  fi
  N_DIFF=$((N_DIFF + 1))
  added=$(diff "${WORK}/local.md" "${WORK}/upstream.md" | grep -c '^>')
  removed=$(diff "${WORK}/local.md" "${WORK}/upstream.md" | grep -c '^<')
  echo "~ ${rel}: differs from upstream, +${added} -${removed} lines ($(wc -l < "${WORK}/local.md" | tr -d ' ') local, $(wc -l < "${WORK}/upstream.md" | tr -d ' ') upstream)"
  [ "$MODE" = diff ] && diff -u --label "local/${rel}" --label "upstream/${rel}" "${WORK}/local.md" "${WORK}/upstream.md"

  if [ "$MODE" = write ]; then
    {
      awk '/^<!--/ {print; next} {exit}' "$f" | sed "s/^<!-- Retrieved: .* -->\$/<!-- Retrieved: ${TODAY} -->/"
      echo
      cat "${WORK}/upstream.md"
    } > "${WORK}/new.md" && cat "${WORK}/new.md" > "$f"
    echo "  → ${rel} rewritten (Retrieved: ${TODAY}); review it with git diff, then note it in CHANGELOG.md"
  fi
done

echo ""
if [ "$MODE" = write ]; then
  echo "${N_DIFF} file(s) rewritten."
else
  echo "${N_DIFF} file(s) differ. Nothing was written (use --write to update them)."
fi
[ "$FAILED" -eq 0 ]
