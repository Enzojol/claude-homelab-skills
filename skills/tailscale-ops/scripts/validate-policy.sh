#!/usr/bin/env bash
# validate-policy.sh — validate a Tailscale policy file without applying it.
# Usage: validate-policy.sh <policy-file.hujson>
# Exit: 0 valid · 1 invalid or request failed · 2 usage error.
set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CRED_FILE="${HOME}/.config/claude-homelab/credentials.env"
# shellcheck source=/dev/null
[ -f "$CRED_FILE" ] && . "$CRED_FILE"

if [ -z "${TAILSCALE_API_KEY:-}" ]; then
  echo "✗ TAILSCALE_API_KEY not set."
  echo "→ Run in your own terminal (not in the chat): bash \"${SELF_DIR}/setup.sh\""
  exit 1
fi
command -v jq >/dev/null 2>&1 || { echo "✗ jq required."; exit 1; }
TAILNET="${TAILSCALE_TAILNET:--}"
# Headscale users: point this at your instance, e.g. https://headscale.example.com
API_BASE="${TAILSCALE_API_BASE:-https://api.tailscale.com}"
API_BASE="${API_BASE%/}"

if [ $# -ne 1 ] || [ ! -f "${1:-}" ]; then
  echo "✗ Usage: $(basename "$0") <policy-file.hujson>"
  exit 2
fi
POLICY_FILE="$1"

OUT=$(mktemp "${TMPDIR:-/tmp}/ts-validate.XXXXXX")
trap 'rm -f "$OUT"' EXIT

print_invalid() { # $1 = body
  echo "✗ Policy INVALID: $(jq -r '.message // "no message"' 2>/dev/null <<<"$1")"
  jq -r '.data[]? | if type == "object"
      then "  - " + ((.user // "") | if . == "" then "" else . + ": " end)
           + (((.errors // []) + (.warnings // [])) | join("; "))
      else "  - " + tostring end' 2>/dev/null <<<"$1" || true
  echo "→ Fix the errors above and re-run."
}

# On success, leave a marker named after the file's SHA-256 for the guard hook
# (proxmox-ops/scripts/guard.sh): an apply of this exact file within 30 minutes
# then needs no extra confirmation for validation. A failure here is ignored.
mark_validated() {
  local dir sum
  dir="${TMPDIR:-/tmp}"; dir="${dir%/}/claude-homelab/validated"
  if command -v sha256sum >/dev/null 2>&1; then sum=$(sha256sum "$POLICY_FILE" 2>/dev/null | awk '{print $1}')
  else sum=$(shasum -a 256 "$POLICY_FILE" 2>/dev/null | awk '{print $1}'); fi
  if [ -n "$sum" ] && mkdir -p "$dir" 2>/dev/null; then touch "${dir}/${sum}" 2>/dev/null || true; fi
}

echo "→ Validating $POLICY_FILE against tailnet '$TAILNET'..."

# The token goes to curl on stdin, never in its argument list.
HTTP_CODE=$(curl -sS --connect-timeout 5 --max-time 30 -o "$OUT" -w '%{http_code}' \
  -X POST "${API_BASE}/api/v2/tailnet/${TAILNET}/acl/validate" \
  -H @- -H "Content-Type: application/hujson" \
  --data-binary "@${POLICY_FILE}" <<<"Authorization: Bearer ${TAILSCALE_API_KEY}") || HTTP_CODE="000"
BODY=$(cat "$OUT")
MSG=$(jq -r '.message // empty' 2>/dev/null <<<"$BODY" || true)

case "$HTTP_CODE" in
  200)
    # Success is 200 with an empty body; a non-empty message is still an error.
    if [ -n "$MSG" ]; then print_invalid "$BODY"; exit 1; fi
    echo "✓ Policy is valid (syntax, tests and sshTests pass)"
    mark_validated
    echo "→ Next: show the diff against the current policy before applying."
    ;;
  401|403)
    echo "✗ Auth failed (HTTP $HTTP_CODE): the API access token is invalid or expired (they last 90 days at most)."
    echo "→ Create a new one, then run in your own terminal: bash \"${SELF_DIR}/setup.sh\""
    exit 1
    ;;
  000)
    echo "✗ No answer from ${API_BASE} (network, DNS or timeout)."
    exit 1
    ;;
  4*)
    # Validation errors come back as a 4xx (historically 400) with {message, data[]}.
    if [ -n "$MSG" ]; then print_invalid "$BODY"; exit 1; fi
    echo "✗ HTTP $HTTP_CODE:"
    head -5 <<<"$BODY"
    exit 1
    ;;
  *)
    echo "✗ Unexpected HTTP $HTTP_CODE:"
    head -5 <<<"$BODY"
    exit 1
    ;;
esac
