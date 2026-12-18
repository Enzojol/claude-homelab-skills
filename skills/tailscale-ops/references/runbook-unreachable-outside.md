# Runbook: homelab address unreachable from outside

Part of tailscale-ops. Reads are free. A policy change follows the policy workflow and the anti-lockout rule in SKILL.md.

A LAN address of the homelab (`192.0.2.x`) answers from outside only while
this client runs Tailscale **and** uses the route that a subnet router
advertises. In order:

1. Is Tailscale running on this client? (`runbook-connectivity.md`, step 0.)
2. The route is approved (`enabledRoutes`, `runbook-subnet-router.md` step 1) and this
   client uses it: Linux needs `tailscale set --accept-routes`.
3. The remote network you are on does not use the same private range as the
   home LAN (two LANs on 10.0.0.0/24 = broken; renumber or use 4via6).
4. Keep two ways to reach each important machine (its LAN address through
   the subnet route, and its tailnet name or 100.x address) and try both
   before concluding.
