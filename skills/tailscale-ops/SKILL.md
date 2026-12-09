---
name: tailscale-ops
description: >
  Careful Tailscale administration: policy file edits (ACLs and grants) with
  validation before apply and lockout prevention, connectivity diagnosis
  (DERP, peer relays, NAT, netcheck), subnet routers and exit nodes,
  Tailscale SSH and its check mode, Tailscale inside containers, and serve
  vs funnel vs Cloudflare Tunnel decisions.
when_to_use: >
  Use for anything about tailscale, headscale, a tailnet, ACL policy,
  grants, exit nodes, subnet routers, MagicDNS, Tailscale SSH or exposing
  homelab services; also when a homelab address cannot be reached from
  outside the home network, when an SSH call waits on a Tailscale login URL,
  or when a device shows offline in Tailscale.
metadata:
  author: Enzo (@Enzojol)
---

# tailscale-ops

Judgment layer for Tailscale administration. Raw API access is easy — this
skill exists to prevent the two disasters that matter: **locking yourself out
of your own tailnet** and **applying a broken policy**. Read operations are
free. Policy writes follow a strict workflow. No exceptions.

## Credentials

Scripts source `~/.config/claude-homelab/credentials.env` (mode 600), falling
back to environment variables. Never open or print that file: it holds the
secret. Keys:

```
TAILSCALE_API_KEY=tskey-api-...
TAILSCALE_TAILNET=-        # "-" means the default tailnet of the key
TAILSCALE_API_BASE=        # optional — set for headscale (e.g. https://headscale.example.com)
```

An API access token (`tskey-api-…`) has no scopes: it acts with the full
rights of the user who created it, and expires after 1 to 90 days. Scopes
exist only on OAuth clients (for example `policy_file:read` +
`devices:core:read` for read-only use), whose access tokens last one hour;
the bundled scripts use an API access token.

**If credentials are missing or a request returns 401:** do not improvise.
Show the current state, point the user to `/homelab`, and stop.

**If the user pastes a token into the chat:** warn them immediately — the
token is now in the conversation history. Tell them to revoke it in the
admin console (Settings → Keys), then run
`bash "${CLAUDE_SKILL_DIR}/scripts/setup.sh"` in their own terminal so the
replacement never touches the chat.

## API basics

Base URL: `https://api.tailscale.com/api/v2`. Auth: `Authorization: Bearer <token>`.

| Action | Endpoint |
|---|---|
| Read policy file | `GET /tailnet/-/acl` (Accept: application/hujson) |
| Validate policy | `POST /tailnet/-/acl/validate` |
| Apply policy | `POST /tailnet/-/acl` (If-Match: `"<etag>"`) |
| List devices | `GET /tailnet/-/devices` |
| Device routes | `GET /device/{id}/routes` |
| Approve routes | `POST /device/{id}/routes` |

`-` in paths means "default tailnet for this key" — always usable.

## Policy modification workflow (MANDATORY)

Every change to the tailnet policy file (ACLs, grants, tags, autoApprovers,
ssh, anything) follows these five steps in order. Never skip, never reorder.

1. **Read current policy**: `GET /tailnet/-/acl` with header
   `Accept: application/hujson` to preserve comments. Save the `ETag`
   response header.
2. **Propose the diff**: show the user a unified diff between current and
   proposed policy — never just the new file. Explain in one line per hunk
   what changes and why.
3. **Validate**: `bash "${CLAUDE_SKILL_DIR}/scripts/validate-policy.sh" <file>`
   (or `POST /tailnet/-/acl/validate` with the full proposed file). Valid =
   HTTP 200 with an empty body. Errors come back as a 4xx (historically 400)
   with `message` and a `data` list, or on some servers as a 200 with a
   non-empty `message`: show them verbatim and fix before continuing. The
   endpoint also accepts a bare JSON array of tests, run against the current
   policy.
4. **Anti-lockout check** (see below). If it fails or cannot be verified,
   refuse to apply.
5. **Apply only after explicit user confirmation** — the user must say yes
   to the diff, not to a summary. Apply with `If-Match: "<etag>"` from
   step 1 so a concurrent edit fails loudly instead of being clobbered.

`tests` and `sshTests` sections in the policy run at validate time. When
adding or changing rules, add a `tests` entry asserting the access that must
keep working — validation then guards it forever. For new rules prefer
`grants` (the pinned syntax reference recommends them); keep existing ACLs
unless the user asks to migrate.

## Anti-lockout rule

Before applying ANY policy, verify the admin keeps access:

1. Identify the admin's devices: `GET /tailnet/-/devices`, match on the
   admin's login name.
2. Check the proposed policy still contains at least one rule (ACL or
   grant) whose `src` matches the admin user (directly, via group, or via
   `*`) with a `dst` that is not empty.
3. Strongest check: add a `tests` block to the proposed policy asserting
   the admin's access (e.g. `{"src": "admin@example.com", "accept":
   ["tag:server:22"]}`) and let `/acl/validate` prove it.
4. **Tailscale SSH**: if the admin reaches some hosts only through Tailscale
   SSH, the proposed `ssh` rules must still allow it. Assert it with an
   `sshTests` entry (e.g. `{"src": "admin@example.com", "dst":
   ["tag:server"], "accept": ["root"]}`, or `"check"` if the rule uses check
   mode).
5. **If in doubt, refuse to apply.** Say exactly what could not be verified.
   A rejected apply costs a minute; a lockout costs the tailnet.

Special case: policies where `"acls": []` and `"grants": []` (deny-all) or
removal of the admin from all groups — refuse outright, require the user to
type the confirmation phrase "I understand this may lock me out".

## Runbook: connectivity diagnosis

When "X can't reach Y" / "it's slow" / "ping fails" — run in this exact
order (or `bash "${CLAUDE_SKILL_DIR}/scripts/diagnose.sh" [peer]`, which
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
     often an LXC container that lost `/dev/net/tun` (see "Tailscale inside
     containers").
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
     use proxmox-ops `references/host-operations.md`, "Host unreachable".

## Runbook: homelab address unreachable from outside

A LAN address of the homelab (`192.0.2.x`) answers from outside only while
this client runs Tailscale **and** uses the route that a subnet router
advertises. In order:

1. Step 0 above: Tailscale running on this client?
2. The route is approved (`enabledRoutes`, next runbook step 1) and this
   client uses it: Linux needs `tailscale set --accept-routes`.
3. The remote network you are on does not use the same private range as the
   home LAN (two LANs on 10.0.0.0/24 = broken; renumber or use 4via6).
4. Keep two ways to reach each important machine (its LAN address through
   the subnet route, and its tailnet name or 100.x address) and try both
   before concluding.

## Runbook: subnet router not routing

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

## Tailscale SSH and agents

The default policy allows Tailscale SSH to your own devices in **check
mode**. A call then prints:

```
# Tailscale SSH requires an additional check.
# To authenticate, visit: https://login.tailscale.com/a/<id>
```

and waits; `BatchMode=yes` does not turn this into an error. Once the user
approves in a browser it prints `# Authentication checked with Tailscale
SSH.` and the command continues; later connections skip the check until the
check period ends (12 h by default).

- Show the URL to the user, ask them to approve, and wait. Do not retry in
  a loop or treat the wait as a failure.
- For unattended access the choices are the user's: change that `ssh` rule
  from `check` to `accept` for chosen devices (a policy change: full
  workflow above), change `checkPeriod` (the pinned syntax reference marks
  it as a paid-plan setting), or use a regular SSH key on the host, possibly
  restricted to one command (proxmox-ops `references/guest-patterns.md`,
  §6).

## Upgrades over Tailscale

Upgrading the `tailscale` package, or anything that restarts `tailscaled`,
drops every session carried over Tailscale, Tailscale SSH included. Run such
upgrades detached on the target (`systemd-run`, output to a log), expect the
disconnect, reconnect in a bounded loop and check the result. Procedure:
proxmox-ops `references/host-operations.md`, "Upgrade and reboot".

## Tailscale inside containers

An unprivileged LXC container needs `/dev/net/tun` passed through
(`pct set <id> --dev0 /dev/net/tun`, then restart it), or Tailscale's
userspace networking mode. Without it tailscaled cannot start after the next
restart and the peer shows `offline`. Details: proxmox-ops
`references/guest-patterns.md`, §4.

## Decision matrix: serve vs funnel vs Cloudflare Tunnel

| Criterion | `tailscale serve` | `tailscale funnel` | Cloudflare Tunnel |
|---|---|---|---|
| Audience | tailnet only | public internet | public internet |
| Auth built in | tailnet identity | none (public) | Cloudflare Access optional |
| WAF / caching / DDoS | n/a (private) | none | yes |
| Custom domain | no (`ts.net`) | no (`ts.net`) | yes |
| Ports | any | 443, 8443, 10000 only | any (via tunnel) |
| Setup cost | one command | one command + DNS wait (~10 min) | cloudflared install + CF account |

Concrete rules:
- Internal dashboard, another tailnet user needs it → **serve**.
- Quick public demo, webhook receiver, short-lived share → **funnel**.
- Production public site, needs custom domain, caching, WAF, or
  protection from scrapers → **Cloudflare Tunnel**.
- Never funnel an unauthenticated admin UI (Proxmox, router, NAS). If it
  must be public, put Cloudflare Access or authentication in front.
- On Linux and the open-source macOS client, serving a file, a directory or
  a Unix socket with serve or funnel needs root (`sudo`); forwarding to a
  local port does not.
- A Cloudflare Tunnel hostname answering HTTP 530 with error 1033 means no
  healthy `cloudflared` is connected (the machine or container running it is
  down), not that the app behind it failed.

Details and full CLI syntax: `references/serve-funnel.md`.

## References

- `references/policy-syntax.md` — full HuJSON policy file syntax, ACLs
  AND grants (pinned from official docs; retrieval date in header).
- `references/acl-examples.md` — official ACL examples.
- `references/grant-examples.md` — official grants examples.
- `references/serve-funnel.md` — serve + funnel docs.

Consult references before writing policy from memory — syntax evolves
(grants notably). If a reference contradicts memory, the reference wins.

## Scripts

- `scripts/validate-policy.sh <file>` — validates a policy file against
  the API; prints the verdict and each failing test. Exit 0 valid, 1 invalid
  or request failed.
- `scripts/diagnose.sh [peer]` — this client's state, netcheck, and a ping
  to the peer judged on its last reply. Exit 0 = nothing found, 1 = a
  problem is listed with its fix.
- `scripts/setup.sh` — credential onboarding; run by the USER in their own
  terminal, never by Claude.

## Test rules (when operating on a real tailnet)

- Read operations: always allowed.
- NEVER apply a policy change to the real tailnet without the full
  5-step workflow AND explicit confirmation on the diff.
- For testing policy changes, `/acl/validate` is sufficient — it never
  modifies anything.
- If Claude Code's permission checks refuse a command, do not look for
  another way to run it: give the user the exact command and the reason.
