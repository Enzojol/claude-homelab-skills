#!/usr/bin/env bash
# diagnose.sh — structured Tailscale connectivity diagnosis.
# Usage: diagnose.sh [peer-hostname-or-ip]
# Runs: status --json → netcheck → (ping peer) and prints probable cause.
set -uo pipefail

command -v tailscale >/dev/null 2>&1 || { echo "✗ tailscale CLI not found on this machine."; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "✗ jq required."; exit 1; }

PEER="${1:-}"
ISSUES=0

echo "Tailscale diagnosis"
echo "───────────────────"

# 1. Status
STATUS_JSON=$(tailscale status --json 2>/dev/null) || { echo "✗ tailscaled not running. → sudo systemctl start tailscaled (or open the app)"; exit 1; }

SELF_ONLINE=$(echo "$STATUS_JSON" | jq -r '.Self.Online')
BACKEND=$(echo "$STATUS_JSON" | jq -r '.BackendState')
if [ "$BACKEND" != "Running" ]; then
  echo "✗ Backend state: $BACKEND (expected Running)"
  [ "$BACKEND" = "NeedsLogin" ] && echo "→ Run: tailscale up"
  exit 1
fi
echo "✓ This node online: $SELF_ONLINE (backend: $BACKEND)"

# 2. Netcheck
NETCHECK=$(tailscale netcheck 2>/dev/null)
UDP_OK=$(echo "$NETCHECK" | grep -i 'UDP:' | head -1 | grep -oi 'true\|false')
HARD_NAT=$(echo "$NETCHECK" | grep -i 'MappingVariesByDestIP' | grep -oi 'true\|false')
PORTMAP=$(echo "$NETCHECK" | grep -i 'PortMapping' | sed 's/^[[:space:]]*//')
DERP_NEAR=$(echo "$NETCHECK" | grep -i 'Nearest DERP' | sed 's/^[[:space:]]*//')

if [ "$UDP_OK" = "false" ]; then
  echo "✗ UDP blocked — firewall drops all UDP. Direct connections impossible; DERP falls back to HTTPS."
  echo "  → Fix outbound UDP on this network first. Everything else is secondary."
  ISSUES=$((ISSUES+1))
else
  echo "✓ UDP works"
fi
[ "$HARD_NAT" = "true" ] && { echo "! Hard NAT (MappingVariesByDestIP) — direct connections unlikely without port mapping"; ISSUES=$((ISSUES+1)); }
[ -n "$PORTMAP" ] && echo "  $PORTMAP"
[ -n "$DERP_NEAR" ] && echo "  $DERP_NEAR"

# 3. Peer analysis
if [ -n "$PEER" ]; then
  echo ""
  echo "Peer: $PEER"
  PEER_JSON=$(echo "$STATUS_JSON" | jq --arg p "$PEER" '.Peer[] | select((.HostName == $p) or (.DNSName | startswith($p + ".")) or (.TailscaleIPs[]? == $p))' 2>/dev/null | head -c 100000)
  if [ -z "$PEER_JSON" ]; then
    echo "✗ Peer not found in tailnet. → Check name: tailscale status"
    exit 1
  fi
  P_ONLINE=$(echo "$PEER_JSON" | jq -r '.Online' | head -1)
  P_CUR=$(echo "$PEER_JSON" | jq -r '.CurAddr' | head -1)
  P_RELAY=$(echo "$PEER_JSON" | jq -r '.Relay' | head -1)
  P_EXPIRED=$(echo "$PEER_JSON" | jq -r '.Expired // false' | head -1)

  if [ "$P_EXPIRED" = "true" ]; then
    echo "✗ Peer key EXPIRED. → On the peer: tailscale up (re-auth), or disable key expiry in admin console"
    exit 1
  fi
  if [ "$P_ONLINE" != "true" ]; then
    echo "✗ Peer is OFFLINE — not a network path problem."
    echo "  → Check the peer machine is up and tailscaled is running there."
    exit 1
  fi
  echo "✓ Peer online"

  echo "→ Pinging (watch for DERP → direct upgrade)..."
  PING_OUT=$(tailscale ping -c 6 "$PEER" 2>&1 | tail -3)
  echo "  ${PING_OUT//$'\n'/$'\n  '}"
  if echo "$PING_OUT" | grep -q 'via DERP'; then
    echo "! Connection relayed via DERP ($P_RELAY) — works but slower."
    echo "  Remediation order:"
    echo "  1. Allow outbound UDP 41641, or open 41641/udp on ONE side"
    echo "  2. Enable UPnP or NAT-PMP on one router"
    echo "  3. Accept DERP relay (functional, adds latency)"
  elif echo "$PING_OUT" | grep -q 'pong'; then
    echo "✓ Direct connection ($P_CUR)"
  else
    echo "✗ Ping failed while peer shows online — likely ACL blocks it."
    echo "  → Check policy: does a rule allow this src→dst? Use validate-policy.sh + tests."
  fi
fi

echo ""
if [ "$ISSUES" -eq 0 ]; then
  echo "✓ No network-level issues found."
  [ -z "$PEER" ] && echo "→ Next: re-run with a peer name to test a specific path: diagnose.sh <peer>"
else
  echo "→ $ISSUES issue(s) above, listed with fixes in order of impact."
fi
