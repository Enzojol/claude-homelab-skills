#!/usr/bin/env bash
# validate-policy.sh — validate a Tailscale policy file without applying it.
# Usage: validate-policy.sh <policy-file.hujson>
set -euo pipefail

CRED_FILE="${HOME}/.config/claude-homelab/credentials.env"
# shellcheck source=/dev/null
[ -f "$CRED_FILE" ] && . "$CRED_FILE"

: "${TAILSCALE_API_KEY:?✗ TAILSCALE_API_KEY not set. → Run: bash ~/.claude/skills/tailscale-ops/scripts/setup.sh}"
TAILNET="${TAILSCALE_TAILNET:--}"
# Headscale users: point this at your instance, e.g. https://headscale.example.com
API_BASE="${TAILSCALE_API_BASE:-https://api.tailscale.com}"

if [ $# -ne 1 ] || [ ! -f "${1:-}" ]; then
  echo "✗ Usage: $(basename "$0") <policy-file.hujson>"
  exit 2
fi
POLICY_FILE="$1"

echo "→ Validating $POLICY_FILE against tailnet '$TAILNET'..."

HTTP_CODE=$(curl -sS -o /tmp/ts-validate-out.$$ -w "%{http_code}" \
  -X POST "${API_BASE}/api/v2/tailnet/${TAILNET}/acl/validate" \
  -H "Authorization: Bearer ${TAILSCALE_API_KEY}" \
  -H "Content-Type: application/hujson" \
  --data-binary "@${POLICY_FILE}")
BODY=$(cat /tmp/ts-validate-out.$$); rm -f /tmp/ts-validate-out.$$

case "$HTTP_CODE" in
  200)
    # 200 + non-empty "message" still means a validation error
    MSG=$(printf '%s' "$BODY" | jq -r '.message // empty' 2>/dev/null || true)
    if [ -n "$MSG" ]; then
      echo "✗ Policy INVALID:"
      echo "$MSG"
      echo "→ Fix the errors above and re-run."
      exit 1
    fi
    echo "✓ Policy is valid (ACL syntax + tests + sshTests all pass)"
    echo "→ Next: review the diff with the current policy before applying."
    ;;
  401|403)
    echo "✗ Auth failed (HTTP $HTTP_CODE): token invalid, expired, or missing 'acl' scope."
    echo "→ Run: bash ~/.claude/skills/tailscale-ops/scripts/setup.sh"
    exit 1
    ;;
  *)
    echo "✗ Unexpected HTTP $HTTP_CODE:"
    printf '%s\n' "$BODY" | head -5
    exit 1
    ;;
esac
