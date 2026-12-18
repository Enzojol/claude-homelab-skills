# Runbook: subnet router not routing

Part of tailscale-ops. Reads are free. A policy change follows the policy workflow and the anti-lockout rule in SKILL.md.

In order:

1. **Advertised vs approved**: `GET /device/{id}/routes` — routes appear in
   `advertisedRoutes` but not `enabledRoutes` = not approved. Approve in
   admin console (Machines → route settings) or
   `POST /device/{id}/routes` with the routes to enable. Check
   `autoApprovers` in policy for future routes.
2. **IP forwarding on the router host** (the #1 cause):
   `sysctl net.ipv4.ip_forward` and `net.ipv6.conf.all.forwarding` must
   be 1. Fix: `printf 'net.ipv4.ip_forward = 1\nnet.ipv6.conf.all.forwarding = 1\n' | sudo tee -a /etc/sysctl.d/99-tailscale.conf && sudo sysctl -p /etc/sysctl.d/99-tailscale.conf`.
3. **Client side**: Linux clients need `--accept-routes`; check with
   `tailscale debug prefs | grep RouteAll`.
4. **Route conflicts**: the advertised subnet must not overlap the
   client's own LAN (two LANs on 10.0.0.0/24 = broken; renumber or use
   4via6). Also check the policy: `dst` must allow the subnet CIDR, not
   just tailnet IPs — `autogroup:internet` does NOT cover private
   subnets.
5. **Firewall on the router host**: FORWARD chain must accept, and
   masquerading is handled by tailscaled unless `--snat-subnet-routes=false`
   was set (then the LAN needs a return route).
