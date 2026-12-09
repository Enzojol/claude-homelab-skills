#!/usr/bin/env bash
# diagnose.sh — structured Tailscale connectivity diagnosis for this client.
# Usage: diagnose.sh [peer-hostname-or-ip]
# Runs: status --json → netcheck → (ping peer) and prints the probable cause.
# Exit: 0 nothing found · 1 a problem was found or the check could not run.
set -uo pipefail

command -v jq >/dev/null 2>&1 || { echo "✗ jq required."; exit 1; }

MAC_CLI="/Applications/Tailscale.app/Contents/MacOS/Tailscale"
if command -v tailscale >/dev/null 2>&1; then
  TS="tailscale"
elif [ -x "$MAC_CLI" ]; then
  TS="$MAC_CLI"
  echo "· tailscale is not on PATH; using the CLI inside the macOS app"
else
  echo "✗ tailscale CLI not found on this machine."
  echo "  → macOS: the App Store build ships it at $MAC_CLI; the standalone build installs it from Settings → CLI integration."
  exit 1
fi

PEER="${1:-}"
ISSUES=0

echo "Tailscale diagnosis"
echo "───────────────────"

# 1. This client
STATUS_JSON=$("$TS" status --json 2>/dev/null) || true
BACKEND=$(jq -r '.BackendState // empty' 2>/dev/null <<<"$STATUS_JSON")
if [ -z "$BACKEND" ]; then
  echo "✗ tailscaled is not answering on this machine."
  echo "  → Linux: sudo systemctl start tailscaled · macOS/Windows: open the Tailscale app"
  exit 1
fi
if [ "$BACKEND" != "Running" ]; then
  echo "✗ Tailscale on this machine: $BACKEND (expected Running)"
  case "$BACKEND" in
    Stopped)    echo "  → Start it (app, or: tailscale up). Until it runs, tailnet addresses and LAN addresses reached through a subnet router are unreachable from here." ;;
    NeedsLogin) echo "  → Log in: tailscale up (or from the app)" ;;
  esac
  exit 1
fi
echo "✓ This client runs Tailscale (online: $(jq -r '.Self.Online' <<<"$STATUS_JSON"))"

# 2. Netcheck
NETCHECK=$("$TS" netcheck 2>/dev/null) || true
if [ -z "$NETCHECK" ]; then
  echo "! netcheck gave no output — skipped"
else
  UDP_OK=$(grep -i 'UDP:' <<<"$NETCHECK" | head -1 | grep -oiE 'true|false')
  HARD_NAT=$(grep -i 'MappingVariesByDestIP' <<<"$NETCHECK" | head -1 | grep -oiE 'true|false')
  PORTMAP=$(grep -i 'PortMapping' <<<"$NETCHECK" | head -1 | sed 's/^[[:space:]]*//')
  DERP_NEAR=$(grep -i 'Nearest DERP' <<<"$NETCHECK" | head -1 | sed 's/^[[:space:]]*//')
  if [ "$UDP_OK" = "false" ]; then
    echo "✗ UDP blocked — this network drops UDP. Direct connections are impossible; DERP falls back to HTTPS."
    echo "  → Fix outbound UDP on this network first. Everything else is secondary."
    ISSUES=$((ISSUES + 1))
  else
    echo "✓ UDP works"
  fi
  if [ "$HARD_NAT" = "true" ]; then
    echo "! Hard NAT (MappingVariesByDestIP) — direct connections unlikely without port mapping"
    ISSUES=$((ISSUES + 1))
  fi
  [ -n "$PORTMAP" ] && echo "  $PORTMAP"
  [ -n "$DERP_NEAR" ] && echo "  $DERP_NEAR"
fi

# 3. Peer
if [ -n "$PEER" ]; then
  echo ""
  echo "Peer: $PEER"
  PEER_JSON=$(jq -c --arg p "$PEER" '
      ($p | ascii_downcase) as $q
      | [(.Peer // {})[] | select(
            ((.HostName // "") | ascii_downcase) == $q
            or ((.DNSName // "") | ascii_downcase | startswith($q + "."))
            or any((.TailscaleIPs // [])[]; . == $p))]
      | first // empty' 2>/dev/null <<<"$STATUS_JSON")
  if [ -z "$PEER_JSON" ]; then
    echo "✗ Peer not found in this tailnet. → Check the name: tailscale status"
    exit 1
  fi
  P_ONLINE=$(jq -r '.Online' <<<"$PEER_JSON")
  P_EXPIRED=$(jq -r '.Expired // false' <<<"$PEER_JSON")
  P_LASTSEEN=$(jq -r '.LastSeen // empty' <<<"$PEER_JSON")
  P_RELAY=$(jq -r '.Relay // empty' <<<"$PEER_JSON")

  if [ "$P_EXPIRED" = "true" ]; then
    echo "✗ Peer key EXPIRED. → On the peer: tailscale up (re-auth), or disable key expiry for it in the admin console"
    exit 1
  fi
  if [ "$P_ONLINE" != "true" ]; then
    echo "✗ Peer is OFFLINE${P_LASTSEEN:+ (last seen $P_LASTSEEN)} — not a network path problem."
    echo "  → Check that the peer is up and that tailscaled runs there."
    echo "  → If the peer is an LXC container whose LAN address still answers, tailscaled inside it has"
    echo "    probably lost /dev/net/tun since its last restart: see proxmox-ops,"
    echo "    references/guest-patterns.md, \"Tailscale inside an LXC container\"."
    exit 1
  fi
  echo "✓ Peer online"

  echo "→ Pinging (stops at the first direct pong)..."
  PING_OUT=$("$TS" ping -c 10 "$PEER" 2>&1) || true
  LAST_PONG=$(grep 'pong from' <<<"$PING_OUT" | tail -1)
  [ -n "$LAST_PONG" ] && echo "  $LAST_PONG"
  case "$LAST_PONG" in
    "")
      echo "✗ No pong while the peer shows online — the Tailscale path itself fails (UDP blocked, a firewall on the peer, or tailscaled stuck on the peer)."
      echo "  → tailscale ping does not test the access policy. To check the policy, compare"
      echo "    'tailscale ping --tsmp $PEER' with 'tailscale ping --icmp $PEER': TSMP ok + ICMP fails = the policy blocks it."
      ISSUES=$((ISSUES + 1)) ;;
    *"via peer-relay"*)
      echo "! Path goes through a peer relay — works and beats DERP, but it is not direct."
      echo "  → For a direct path: allow UDP 41641 or enable UPnP/NAT-PMP on one side."
      ISSUES=$((ISSUES + 1)) ;;
    *"via DERP"*)
      echo "! Relayed via DERP${P_RELAY:+ ($P_RELAY)} — works but adds latency."
      echo "  Remediation order:"
      echo "  1. Allow outbound UDP 41641, or open 41641/udp on ONE side"
      echo "  2. Enable UPnP or NAT-PMP on one router"
      echo "  3. Accept DERP relay (functional, adds latency)"
      ISSUES=$((ISSUES + 1)) ;;
    *)
      echo "✓ Direct connection" ;;
  esac
fi

echo ""
if [ "$ISSUES" -eq 0 ]; then
  echo "✓ No network-level issues found."
  [ -z "$PEER" ] && echo "→ Next: re-run with a peer name to test a specific path: diagnose.sh <peer>"
  exit 0
fi
echo "→ $ISSUES issue(s) above, each with its fix, in order of impact."
exit 1
