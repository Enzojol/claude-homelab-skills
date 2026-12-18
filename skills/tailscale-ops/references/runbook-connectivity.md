# Runbook: connectivity diagnosis

Part of tailscale-ops. Reads are free. A policy change follows the policy workflow and the anti-lockout rule in SKILL.md.

When "X can't reach Y" / "it's slow" / "ping fails" — run in this exact
order (or `scripts/diagnose.sh [peer]` of this skill, which
automates 0–3):

0. **Is Tailscale running on this client?** `tailscale status`. On macOS the
   CLI is often not on PATH (`command not found`): the App Store build ships
   it as `/Applications/Tailscale.app/Contents/MacOS/Tailscale`, the
   standalone build installs it from Settings → CLI integration. `Tailscale
   is stopped.` means nothing on the tailnet, and no LAN address behind a
   subnet router, is reachable from here: ask the user to start it before
   diagnosing anything else.
1. `tailscale status --json` — check `Self.Online`, find the peer, check
   its `Online`, `LastSeen`, `CurAddr` (empty = no direct connection),
   `Relay` (which DERP region).
2. `tailscale netcheck` — read `UDP: true|false`, `MappingVariesByDestIP`
   (true = hard NAT), nearest DERP latency, `PortMapping` (UPnP/NAT-PMP/PCP
   available?).
3. `tailscale ping <peer>` — up to 10 probes, stops at the first direct
   reply. Judge the **last** `pong` line: `via DERP(xxx)` = relayed,
   `via peer-relay(…)` = through a peer relay, `via <ip>:<port>` = direct.
4. Interpret:
   - **Peer offline** → not a network problem. Check the peer machine, key
     expiry (`Expired` in status JSON), `tailscale up` on the peer. A peer
     `offline, last seen <days> ago` whose LAN address still answers is
     often an LXC container that lost `/dev/net/tun` (proxmox-ops
     `references/guest-patterns.md` §4).
   - **DERP relay, never direct** → both sides behind hard NAT / blocked
     UDP. Remediation order: (a) allow outbound UDP 41641 or open port
     41641/udp on one side, (b) enable UPnP/NAT-PMP on one router,
     (c) accept DERP — it works, just adds latency.
   - **Peer relay** → works and beats DERP; the same remediation gets a
     direct path.
   - **`UDP: false` in netcheck** → firewall blocks all UDP; even DERP
     over UDP fails, falls back to HTTPS DERP. Fix the firewall first,
     nothing else matters until UDP works.
   - **Reachable but wrong service** → not connectivity; check the policy
     (does a rule allow that port?) and the host firewall on the peer.
   - **ACL suspected** → read the policy, check `src`/`dst` match. The
     default `tailscale ping` stops before the policy check, so compare
     `tailscale ping --tsmp <peer>` with `tailscale ping --icmp <peer>` (or a
     regular `ping` of the Tailscale IP, which goes through the policy):
     TSMP ok + ICMP fails = the policy blocks it.
   - **Everything times out, both the tailnet and the LAN address** → say
     "unreachable" and list what was tried; if the host itself may be down,
     use proxmox-ops `references/host-operations.md` §4 (host unreachable).
