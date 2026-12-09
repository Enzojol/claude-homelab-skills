#!/usr/bin/env bash
# setup.sh — guided credential setup for the homelab-ops skills.
# Run this in YOUR terminal (not in Claude's chat): your token never
# touches the conversation.
# Usage: setup.sh [proxmox|tailscale|both]
set -uo pipefail
umask 077

CONF_DIR="${HOME}/.config/claude-homelab"
CRED_FILE="${CONF_DIR}/credentials.env"
mkdir -p "$CONF_DIR"
command -v jq >/dev/null 2>&1 || { echo "✗ jq required (brew install jq / apt install jq)."; exit 1; }

# ── helpers ────────────────────────────────────────────────────────────
save_var() { # save_var KEY VALUE — upsert into credentials.env, shell-quoted, mode 600
  local key=$1 val=$2 tmp
  touch "$CRED_FILE"; chmod 600 "$CRED_FILE"
  tmp=$(mktemp "${CONF_DIR}/.credentials.XXXXXX") || { echo "✗ cannot write in ${CONF_DIR}"; exit 1; }
  grep -v "^${key}=" "$CRED_FILE" > "$tmp" || true
  printf '%s=%q\n' "$key" "$val" >> "$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$CRED_FILE"
}

# http_get URL AUTH_HEADER [extra curl args...] — prints body, then the HTTP code
# on the last line. The header goes to curl on stdin, never in its argument list.
http_get() {
  local url=$1 auth=$2; shift 2
  curl -sS --connect-timeout 5 --max-time 15 -w '\n%{http_code}' "$@" -H @- "$url" <<<"$auth" 2>/dev/null
}

# ── proxmox ────────────────────────────────────────────────────────────
setup_proxmox() {
  echo ""
  echo "Proxmox setup — writes credentials to ${CRED_FILE} (mode 600)."
  echo "The token is entered here, in your terminal, and never shown again."
  echo ""
  while true; do
    echo "Host = IP or hostname of your Proxmox web UI, port usually 8006."
    printf "Proxmox host [host:port]: "
    read -r PM_HOST
    [ -n "$PM_HOST" ] || { echo "✗ Empty. Try again."; continue; }
    case "$PM_HOST" in *:*) ;; *) PM_HOST="${PM_HOST}:8006" ;; esac

    echo ""
    echo "Token: Datacenter → Permissions → API Tokens → Add"
    echo "  User: claude@pve (create it under Permissions → Users if needed)"
    echo "  Privilege Separation: CHECKED"
    echo "  If the form requires an expiry date (token policy, PVE 9.3+), set one and note it."
    echo "  Then give the TOKEN a role: Permissions → Add → API Token Permission,"
    echo "  path '/', token claude@pve!<name>, role PVEAuditor (read-only start)"
    printf "Token ID [user@realm!name]: "
    read -r PM_TOKEN_ID
    printf "Token secret (hidden): "
    read -rs PM_SECRET; echo ""

    AUTH="Authorization: PVEAPIToken=${PM_TOKEN_ID}=${PM_SECRET}"
    echo "→ Testing connection..."
    RESP=$(http_get "https://${PM_HOST}/api2/json/version" "$AUTH" -k)
    CODE=$(tail -n1 <<<"$RESP")
    BODY=$(sed '$d' <<<"$RESP")

    if [ "$CODE" = "200" ]; then
      VER=$(jq -r '.data.version // "?"' 2>/dev/null <<<"$BODY")
      GUESTS=$(http_get "https://${PM_HOST}/api2/json/cluster/resources?type=vm" "$AUTH" -k | sed '$d')
      NVMS=$(jq '[.data[]? | select(.type=="qemu")] | length' 2>/dev/null <<<"$GUESTS" || echo "?")
      NCTS=$(jq '[.data[]? | select(.type=="lxc")] | length' 2>/dev/null <<<"$GUESTS" || echo "?")
      echo "✓ Connected to pve ${VER} — ${NVMS} VMs, ${NCTS} containers visible"
      [ "${NVMS}${NCTS}" = "00" ] && echo "! No guests visible: if you have some, the token has no role yet (API Token Permission, step above)."
      save_var PROXMOX_HOST "$PM_HOST"
      save_var PROXMOX_TOKEN_ID "$PM_TOKEN_ID"
      save_var PROXMOX_TOKEN_SECRET "$PM_SECRET"
      save_var PROXMOX_VERIFY_TLS "false"
      break
    elif [ "$CODE" = "401" ]; then
      echo "✗ 401 — token ID or secret wrong, or the token expired."
    elif [ "$CODE" = "000" ] || [ -z "$CODE" ]; then
      echo "✗ Host unreachable — check IP and port 8006 (timeout or DNS failure)."
    else
      echo "✗ HTTP ${CODE} — unexpected. Check host and token."
    fi
    echo "→ Let's retry (Ctrl-C to abort)."
    echo ""
  done
}

# ── tailscale ──────────────────────────────────────────────────────────
setup_tailscale() {
  echo ""
  echo "Tailscale setup — writes credentials to ${CRED_FILE} (mode 600)."
  echo "The token is entered here, in your terminal, and never shown again."
  echo ""
  while true; do
    echo "Token: Admin console → Settings → Keys → Generate access token"
    echo "  An API access token has no scopes: it acts with the rights of the user who creates it."
    echo "  Expiry: 1 to 90 days (90 recommended; re-run this script to rotate)."
    printf "API access token (hidden): "
    read -rs TS_KEY; echo ""

    echo "→ Testing connection..."
    RESP=$(http_get "https://api.tailscale.com/api/v2/tailnet/-/devices" "Authorization: Bearer ${TS_KEY}")
    CODE=$(tail -n1 <<<"$RESP")
    BODY=$(sed '$d' <<<"$RESP")

    if [ "$CODE" = "200" ]; then
      NDEV=$(jq '.devices | length' 2>/dev/null <<<"$BODY" || echo "?")
      NAME=$(jq -r '.devices[0].name // ""' 2>/dev/null <<<"$BODY" | cut -d. -f2-)
      echo "✓ Connected — tailnet ${NAME:-found}, ${NDEV} devices"
      save_var TAILSCALE_API_KEY "$TS_KEY"
      save_var TAILSCALE_TAILNET "-"
      break
    elif [ "$CODE" = "401" ] || [ "$CODE" = "403" ]; then
      echo "✗ ${CODE} — token invalid or expired. Generate a new one."
    elif [ "$CODE" = "000" ] || [ -z "$CODE" ]; then
      echo "✗ api.tailscale.com unreachable — check your internet connection."
    else
      echo "✗ HTTP ${CODE} — unexpected."
    fi
    echo "→ Let's retry (Ctrl-C to abort)."
    echo ""
  done
}

# ── main ───────────────────────────────────────────────────────────────
CHOICE="${1:-}"
if [ -z "$CHOICE" ]; then
  echo "homelab-ops setup"
  echo "─────────────────"
  echo "1) proxmox"
  echo "2) tailscale"
  echo "3) both"
  printf "Choose [1-3]: "
  read -r N
  case "$N" in
    1) CHOICE=proxmox ;; 2) CHOICE=tailscale ;; 3) CHOICE=both ;;
    *) echo "✗ Invalid choice."; exit 1 ;;
  esac
fi

case "$CHOICE" in
  proxmox)   setup_proxmox ;;
  tailscale) setup_tailscale ;;
  both)      setup_proxmox; setup_tailscale ;;
  *) echo "✗ Usage: setup.sh [proxmox|tailscale|both]"; exit 1 ;;
esac

echo ""
echo "✓ Done. Go back to Claude Code and type /homelab to verify."
