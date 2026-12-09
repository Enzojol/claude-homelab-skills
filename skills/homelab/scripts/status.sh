#!/usr/bin/env bash
# status.sh — one status line per service for the /homelab hub.
# Reads the credentials itself; never prints a secret value.
# Usage: status.sh
set -uo pipefail

CRED_FILE="${HOME}/.config/claude-homelab/credentials.env"
# shellcheck source=/dev/null
[ -f "$CRED_FILE" ] && . "$CRED_FILE"
command -v jq >/dev/null 2>&1 || { echo "✗ jq required (brew install jq / apt install jq)."; exit 1; }

# get URL AUTH_HEADER [extra curl args...] — body, then the HTTP code on the last line.
get() {
  local url=$1 auth=$2; shift 2
  curl -sS --connect-timeout 5 --max-time 10 -w '\n%{http_code}' "$@" -H @- "$url" <<<"$auth" 2>/dev/null
}

echo "Homelab Skills — Status"
echo "─────────────────────────"

# ── Proxmox ────────────────────────────────────────────────────────────
if [ -z "${PROXMOX_HOST:-}" ] || [ -z "${PROXMOX_TOKEN_ID:-}" ] || [ -z "${PROXMOX_TOKEN_SECRET:-}" ]; then
  echo "Proxmox    ✗ not configured"
else
  TLS=(); [ "${PROXMOX_VERIFY_TLS:-false}" != "true" ] && TLS=(-k)
  AUTH="Authorization: PVEAPIToken=${PROXMOX_TOKEN_ID}=${PROXMOX_TOKEN_SECRET}"
  RESP=$(get "https://${PROXMOX_HOST}/api2/json/version" "$AUTH" "${TLS[@]+"${TLS[@]}"}")
  CODE=$(tail -n1 <<<"$RESP")
  case "$CODE" in
    200)
      VER=$(sed '$d' <<<"$RESP" | jq -r '.data.version // "?"' 2>/dev/null)
      RES=$(get "https://${PROXMOX_HOST}/api2/json/cluster/resources?type=vm" "$AUTH" "${TLS[@]+"${TLS[@]}"}" | sed '$d')
      NVM=$(jq '[.data[]? | select(.type == "qemu" and (.template // 0) != 1)] | length' 2>/dev/null <<<"$RES" || echo "?")
      NCT=$(jq '[.data[]? | select(.type == "lxc" and (.template // 0) != 1)] | length' 2>/dev/null <<<"$RES" || echo "?")
      LINE="Proxmox    ✓ connected — pve ${VER}, ${NVM} VMs, ${NCT} containers"
      [ "${NVM}${NCT}" = "00" ] && LINE="${LINE} (none visible: does the token have a role?)"
      echo "$LINE"
      ;;
    401) echo "Proxmox    ✗ connection failed — 401: token ID or secret wrong, or the token expired" ;;
    000|"") echo "Proxmox    ✗ connection failed — ${PROXMOX_HOST} unreachable (check IP and port 8006, or that this machine is on the tailnet)" ;;
    *) echo "Proxmox    ✗ connection failed — HTTP ${CODE}" ;;
  esac
fi

# ── Tailscale ──────────────────────────────────────────────────────────
if [ -z "${TAILSCALE_API_KEY:-}" ]; then
  echo "Tailscale  ✗ not configured"
else
  BASE="${TAILSCALE_API_BASE:-https://api.tailscale.com}"
  RESP=$(get "${BASE%/}/api/v2/tailnet/${TAILSCALE_TAILNET:--}/devices" "Authorization: Bearer ${TAILSCALE_API_KEY}")
  CODE=$(tail -n1 <<<"$RESP")
  case "$CODE" in
    200)
      BODY=$(sed '$d' <<<"$RESP")
      NDEV=$(jq '.devices | length' 2>/dev/null <<<"$BODY" || echo "?")
      NAME=$(jq -r '.devices[0].name // ""' 2>/dev/null <<<"$BODY" | cut -d. -f2-)
      echo "Tailscale  ✓ connected — tailnet ${NAME:-found}, ${NDEV} devices"
      ;;
    401|403) echo "Tailscale  ✗ connection failed — ${CODE}: token invalid or expired (90 days at most)" ;;
    000|"") echo "Tailscale  ✗ connection failed — ${BASE} unreachable" ;;
    *) echo "Tailscale  ✗ connection failed — HTTP ${CODE}" ;;
  esac
fi
