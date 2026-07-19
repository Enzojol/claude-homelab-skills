#!/usr/bin/env bash
# setup.sh — guided credential setup for claude-homelab-skills.
# Run this in YOUR terminal (not in Claude's chat): your token never
# touches the conversation.
# Usage: setup.sh [proxmox|tailscale]
set -uo pipefail

CONF_DIR="${HOME}/.config/claude-homelab"
CRED_FILE="${CONF_DIR}/credentials.env"
mkdir -p "$CONF_DIR"

# ── helpers ────────────────────────────────────────────────────────────
save_var() { # save_var KEY VALUE — upsert into credentials.env, keep 600
  local key=$1 val=$2
  touch "$CRED_FILE"; chmod 600 "$CRED_FILE"
  if grep -q "^${key}=" "$CRED_FILE" 2>/dev/null; then
    # portable in-place edit (macOS + Linux)
    local tmp; tmp=$(mktemp)
    grep -v "^${key}=" "$CRED_FILE" > "$tmp"
    printf '%s=%s\n' "$key" "$val" >> "$tmp"
    mv "$tmp" "$CRED_FILE"; chmod 600 "$CRED_FILE"
  else
    printf '%s=%s\n' "$key" "$val" >> "$CRED_FILE"
  fi
}

# ── proxmox ────────────────────────────────────────────────────────────
setup_proxmox() {
  echo ""
  echo "Proxmox setup — writes credentials to ${CRED_FILE} (chmod 600)."
  echo "The token is entered here, in your terminal, and never shown again."
  echo ""
  while true; do
    echo "Host = IP or hostname of your Proxmox web UI, port usually 8006."
    printf "Proxmox host [host:port]: "
    read -r PM_HOST
    [ -n "$PM_HOST" ] || { echo "✗ Empty. Try again."; continue; }
    case "$PM_HOST" in *:*) ;; *) PM_HOST="${PM_HOST}:8006";; esac

    echo ""
    echo "Token: Datacenter → Permissions → API Tokens → Add"
    echo "  User: claude@pve (create it under Permissions → Users if needed)"
    echo "  Privilege Separation: CHECKED"
    echo "  Then give the TOKEN a role: Permissions → Add → API Token Permission,"
    echo "  path '/', token claude@pve!<name>, role PVEAuditor (read-only start)"
    printf "Token ID [user@realm!name]: "
    read -r PM_TOKEN_ID
    printf "Token secret (hidden): "
    read -rs PM_SECRET; echo ""

    echo "→ Testing connection..."
    RESP=$(curl -ksS --connect-timeout 5 -w '\n%{http_code}' \
      -H "Authorization: PVEAPIToken=${PM_TOKEN_ID}=${PM_SECRET}" \
      "https://${PM_HOST}/api2/json/version" 2>&1)
    CODE=$(printf '%s' "$RESP" | tail -1)
    BODY=$(printf '%s' "$RESP" | sed '$d')

    if [ "$CODE" = "200" ]; then
      VER=$(printf '%s' "$BODY" | jq -r '.data.version' 2>/dev/null || echo "?")
      # count guests for a friendly confirmation
      GUESTS=$(curl -ksS -H "Authorization: PVEAPIToken=${PM_TOKEN_ID}=${PM_SECRET}" \
        "https://${PM_HOST}/api2/json/cluster/resources?type=vm" 2>/dev/null)
      NVMS=$(printf '%s' "$GUESTS" | jq '[.data[] | select(.type=="qemu")] | length' 2>/dev/null || echo "?")
      NCTS=$(printf '%s' "$GUESTS" | jq '[.data[] | select(.type=="lxc")] | length' 2>/dev/null || echo "?")
      echo "✓ Connected to pve ${VER} — ${NVMS} VMs, ${NCTS} containers found"
      save_var PROXMOX_HOST "$PM_HOST"
      save_var PROXMOX_TOKEN_ID "$PM_TOKEN_ID"
      save_var PROXMOX_TOKEN_SECRET "$PM_SECRET"
      save_var PROXMOX_VERIFY_TLS "false"
      break
    elif [ "$CODE" = "401" ]; then
      echo "✗ 401 — token invalid or missing permissions. Check the role assignment"
      echo "  (API Token Permission on path '/', role PVEAuditor)."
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
  echo "Tailscale setup — writes credentials to ${CRED_FILE} (chmod 600)."
  echo "The token is entered here, in your terminal, and never shown again."
  echo ""
  while true; do
    echo "Token: Admin console → Settings → Keys → API access token → Generate"
    echo "  Scopes: minimal (devices:read + policy is enough to start)"
    echo "  Expiration: 90 days recommended"
    printf "API token (hidden): "
    read -rs TS_KEY; echo ""

    echo "→ Testing connection..."
    RESP=$(curl -sS --connect-timeout 5 -w '\n%{http_code}' \
      -H "Authorization: Bearer ${TS_KEY}" \
      "https://api.tailscale.com/api/v2/tailnet/-/devices" 2>&1)
    CODE=$(printf '%s' "$RESP" | tail -1)
    BODY=$(printf '%s' "$RESP" | sed '$d')

    if [ "$CODE" = "200" ]; then
      NDEV=$(printf '%s' "$BODY" | jq '.devices | length' 2>/dev/null || echo "?")
      NAME=$(printf '%s' "$BODY" | jq -r '.devices[0].name // ""' 2>/dev/null | cut -d. -f2- )
      echo "✓ Connected — tailnet ${NAME:-found}, ${NDEV} devices"
      save_var TAILSCALE_API_KEY "$TS_KEY"
      save_var TAILSCALE_TAILNET "-"
      break
    elif [ "$CODE" = "401" ]; then
      echo "✗ 401 — token invalid, expired, or missing scopes. Regenerate with"
      echo "  devices:read at minimum."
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
  echo "claude-homelab-skills setup"
  echo "───────────────────────────"
  echo "1) proxmox"
  echo "2) tailscale"
  echo "3) both"
  printf "Choose [1-3]: "
  read -r N
  case "$N" in
    1) CHOICE=proxmox;; 2) CHOICE=tailscale;; 3) CHOICE=both;;
    *) echo "✗ Invalid choice."; exit 1;;
  esac
fi

case "$CHOICE" in
  proxmox)   setup_proxmox;;
  tailscale) setup_tailscale;;
  both)      setup_proxmox; setup_tailscale;;
  *) echo "✗ Usage: setup.sh [proxmox|tailscale]"; exit 1;;
esac

echo ""
echo "✓ Done. Go back to Claude Code and type /homelab to verify."
