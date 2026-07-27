#!/usr/bin/env bash
# health-check.sh — read-only Proxmox cluster health snapshot via API.
# Safe to run anytime. Usage: health-check.sh
set -uo pipefail

CRED_FILE="${HOME}/.config/claude-homelab/credentials.env"
# shellcheck source=/dev/null
[ -f "$CRED_FILE" ] && . "$CRED_FILE"

: "${PROXMOX_HOST:?✗ PROXMOX_HOST not set. → Run: bash ~/.claude/skills/proxmox-ops/scripts/setup.sh}"
: "${PROXMOX_TOKEN_ID:?✗ PROXMOX_TOKEN_ID not set. → Run setup.sh}"
: "${PROXMOX_TOKEN_SECRET:?✗ PROXMOX_TOKEN_SECRET not set. → Run setup.sh}"
command -v jq >/dev/null 2>&1 || { echo "✗ jq required."; exit 1; }

CURL_OPTS=(-sS --connect-timeout 5)
[ "${PROXMOX_VERIFY_TLS:-false}" != "true" ] && CURL_OPTS+=(-k)
API="https://${PROXMOX_HOST}/api2/json"
AUTH="Authorization: PVEAPIToken=${PROXMOX_TOKEN_ID}=${PROXMOX_TOKEN_SECRET}"

api() { curl "${CURL_OPTS[@]}" -H "$AUTH" "${API}$1"; }

VERSION=$(api /version | jq -r '.data.version // empty' 2>/dev/null)
if [ -z "$VERSION" ]; then
  echo "✗ Cannot reach Proxmox API at ${PROXMOX_HOST}"
  echo "→ Check host/port, then token: bash ~/.claude/skills/proxmox-ops/scripts/setup.sh"
  exit 1
fi

echo "Proxmox Health — PVE ${VERSION}"
echo "──────────────────────────────"

# Nodes
NODES=$(api /nodes)
echo "$NODES" | jq -r '.data[] | [.node, .status, ((.cpu // 0)*100|floor|tostring)+"%", ((.mem // 0)/(.maxmem // 1)*100|floor|tostring)+"% mem"] | @tsv' |
while IFS=$'\t' read -r node status cpu mem; do
  if [ "$status" = "online" ]; then echo "✓ node $node — $status, cpu $cpu, $mem"
  else echo "✗ node $node — $status"; fi
done

# Storage (per node, dedup by storage name)
echo ""
for NODE in $(echo "$NODES" | jq -r '.data[].node'); do
  api "/nodes/${NODE}/storage" | jq -r '.data[] | select(.active==1) | [.storage, ((.used // 0)/(.total // 1)*100|floor), .type] | @tsv' |
  while IFS=$'\t' read -r store pct type; do
    if [ "$pct" -ge 90 ]; then echo "✗ storage $store ($type) — ${pct}% FULL"
    elif [ "$pct" -ge 75 ]; then echo "! storage $store ($type) — ${pct}% used"
    else echo "✓ storage $store ($type) — ${pct}% used"; fi
  done
  api "/nodes/${NODE}/storage" | jq -r '.data[] | select(.active!=1) | .storage' |
  while read -r store; do echo "✗ storage $store — INACTIVE"; done
done

# Guests
echo ""
RES=$(api "/cluster/resources?type=vm")
RUNNING=$(echo "$RES" | jq '[.data[] | select(.status=="running")] | length')
STOPPED=$(echo "$RES" | jq '[.data[] | select(.status=="stopped")] | length')
TOTAL=$(echo "$RES" | jq '.data | length')
echo "✓ guests: ${TOTAL} total — ${RUNNING} running, ${STOPPED} stopped"
echo "$RES" | jq -r '.data[] | select(.lock != null and .lock != "") | "! \(.id) locked: \(.lock)"'

# Recent failed tasks (24h)
echo ""
SINCE=$(( $(date +%s) - 86400 ))
FAILED=0
for NODE in $(echo "$NODES" | jq -r '.data[].node'); do
  FAILS=$(api "/nodes/${NODE}/tasks?errors=1&limit=10" | jq -r --argjson since "$SINCE" \
    '.data[] | select(.starttime > $since) | "✗ task \(.type) \(.id // "") on \(.node): \(.status)"')
  if [ -n "$FAILS" ]; then echo "$FAILS"; FAILED=1; fi
done
[ "$FAILED" -eq 0 ] && echo "✓ no failed tasks in last 24h"

echo ""
echo "→ Next: ask Claude about any ✗/! line, e.g. \"why is storage local-lvm at 92%?\""
