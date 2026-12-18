#!/usr/bin/env bash
# check-placeholders.sh — fail when a tracked file holds something that looks
# like a real address or secret. This repo is public: examples must use
# placeholders. Repo maintainer script, not installed by install.sh.
# Usage: bash scripts/check-placeholders.sh [directory]   (default: repo root)
# Exit: 0 clean · 1 something flagged · 2 usage or setup error.
#
# Flagged:
#   - IPv4 addresses in 10/8, 172.16/12, 192.168/16, 169.254/16 and
#     100.64/10 (the Tailscale range), with or without /len
#   - addresses in the Tailscale IPv6 range (the fd7a ULA prefix)
#   - <something>.ts.net where <something> is not "example" or "tailnet-name"
#   - tskey- followed by anything beyond the documented "tskey-api-" placeholder
#   - UUIDs (a Proxmox API token secret is one)
# Exceptions: exact tokens listed in scripts/placeholders.allow.
set -uo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ALLOW_FILE="${SELF_DIR}/placeholders.allow"
TARGET="${1:-${SELF_DIR}/..}"
TARGET="$(cd "$TARGET" 2>/dev/null && pwd)" || { echo "✗ not a directory: ${1:-}" >&2; exit 2; }
[ -f "$ALLOW_FILE" ] || { echo "✗ missing ${ALLOW_FILE}" >&2; exit 2; }

cd "$TARGET" || exit 2
LIST="$(mktemp "${TMPDIR:-/tmp}/placeholders.XXXXXX")"
HITS="$(mktemp "${TMPDIR:-/tmp}/placeholders.XXXXXX")"
trap 'rm -f "$LIST" "$HITS"' EXIT

if git rev-parse --is-inside-work-tree >/dev/null 2>&1 && [ -n "$(git ls-files | head -1)" ]; then
  git ls-files -z > "$LIST"
else
  find . -path ./.git -prune -o -type f -print0 > "$LIST"
fi

allowed() { # allowed TOKEN — exact line in the allow file
  grep -qxF -- "$1" "$ALLOW_FILE"   # tokens never start with #, so comment lines cannot match
}

in_flagged_range() { # in_flagged_range A B
  local a=$1 b=$2
  [ "$a" -eq 10 ] && return 0
  [ "$a" -eq 192 ] && [ "$b" -eq 168 ] && return 0
  [ "$a" -eq 169 ] && [ "$b" -eq 254 ] && return 0
  [ "$a" -eq 172 ] && [ "$b" -ge 16 ] && [ "$b" -le 31 ] && return 0
  [ "$a" -eq 100 ] && [ "$b" -ge 64 ] && [ "$b" -le 127 ] && return 0
  return 1
}

# scan RULE REGEX — append "file:line: RULE token" for every match that is not allowed.
scan() {
  local rule=$1 regex=$2 where token file line rest
  while IFS= read -r where; do
    # where = file:line:token  (the token has no colon except for the IPv6 rule)
    file="${where%%:*}"; rest="${where#*:}"; line="${rest%%:*}"; token="${rest#*:}"
    case "$rule" in
      ipv4)
        local a b
        a="${token%%.*}"; b="${token#*.}"; b="${b%%.*}"
        in_flagged_range "$a" "$b" || continue ;;
      tsnet)
        local label="${token%.ts.net}"; label="${label##*.}"
        case "$label" in example|tailnet-name) continue ;; esac
        allowed "${label}.ts.net" && continue ;;
      tskey)
        case "$token" in tskey-|tskey-api-|tskey-api) continue ;; esac ;;
    esac
    allowed "$token" && continue
    printf '%s:%s: [%s] %s\n' "$file" "$line" "$rule" "$token" >> "$HITS"
  done < <(xargs -0 grep -InoE -- "$regex" < "$LIST" 2>/dev/null)
}

scan ipv4  '[0-9]{1,3}(\.[0-9]{1,3}){3}(/[0-9]{1,2})?'
# The prefix is split so that this file does not match its own rule.
scan ipv6  'fd7a:115c:''a1e0[0-9a-fA-F:]*'
scan tsnet '[A-Za-z0-9.-]+\.ts\.net'
scan tskey 'tskey-[A-Za-z0-9_-]*'
scan uuid  '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'

if [ -s "$HITS" ]; then
  echo "✗ placeholder check failed: these look like real addresses or secrets."
  echo "  Replace them with documentation values (192.0.2.x, 198.51.100.x, 203.0.113.x,"
  echo "  example.com, tailnet-name.ts.net) or, if one is a documented placeholder,"
  echo "  add it to scripts/placeholders.allow."
  sort -u "$HITS" | sed 's/^/  /'
  exit 1
fi
echo "✓ placeholder check: nothing that looks like a real address or secret"
