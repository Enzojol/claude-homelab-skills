---
name: tailscale-ops
description: >
  Use for anything about tailscale, headscale, a tailnet, ACL policy,
  grants, exit nodes, subnet routers, MagicDNS, Tailscale SSH or exposing
  homelab services; also when a homelab address cannot be reached from
  outside the home network, when an SSH call waits on a Tailscale login URL,
  or when a device shows offline in Tailscale. Careful Tailscale
  administration: policy edits (ACLs, grants) with validation before apply
  and lockout prevention, connectivity diagnosis (DERP, NAT, netcheck),
  subnet routers, and serve vs funnel vs Cloudflare Tunnel decisions.
metadata:
  author: Enzo (@Enzojol)
hooks:
  PreToolUse:
    - matcher: "Bash"
      hooks:
        - type: command
          command: 'g="$HOME/.config/claude-homelab/guard.sh"; [ -x "$g" ] || exit 0; exec "$g"'
          timeout: 10
---

# tailscale-ops

Judgment layer for Tailscale, there to prevent two disasters: **locking
yourself out of your own tailnet** and **applying a broken policy**. Reads
are free. Policy writes follow a strict workflow. No exceptions.

## Gotchas

Add new mistakes here.

- `POST /tailnet/-/acl/validate` can answer 200 with a non-empty `message`:
  that is a failure, show it verbatim (step 3 below).
- An API access token (`tskey-api-…`) has no scopes, acts with its user's
  full rights and expires after 1 to 90 days (a late 401 is usually expiry).
  Only OAuth clients have scopes.
- A Tailscale SSH call in check mode prints a login URL and waits. Show the
  URL, ask the user to approve, wait; no retry loop.
  `references/runbook-tailscale-ssh.md`.
- An unprivileged LXC needs `/dev/net/tun`, or its peer shows `offline`
  after a restart. proxmox-ops `references/guest-patterns.md` §4.
- Upgrading `tailscale`, or anything that restarts `tailscaled`, drops every
  session over Tailscale: run it detached.
  `references/runbook-tailscale-ssh.md`.

## Credentials

Scripts source `~/.config/claude-homelab/credentials.env` (mode 600), falling
back to environment variables. Never open, read or print
`~/.config/claude-homelab/credentials.env`: it holds the secrets. Keys:

```
TAILSCALE_API_KEY=tskey-api-...
TAILSCALE_TAILNET=-        # "-" means the default tailnet of the key
TAILSCALE_API_BASE=        # optional — set for headscale (e.g. https://headscale.example.com)
```

**If credentials are missing or a request returns 401:** do not improvise.
Point to `/homelab` and stop.

**If the user pastes a token into the chat:** warn them immediately — the
token is now in the conversation history. Never use it. Tell them to revoke
it in the admin console (Settings → Keys), then run
`bash "${CLAUDE_SKILL_DIR}/scripts/setup.sh"` in their own terminal
(outside Claude Code, run `scripts/setup.sh` from this skill's folder).

If Claude Code's permission checks refuse a command, do not look for
another way to run it. Finish what does not depend on it, then give the
user the exact command and the reason, and let them run it.

## API basics

Base URL: `https://api.tailscale.com/api/v2`. Auth: `Authorization: Bearer <token>`.

| Action | Endpoint |
|---|---|
| Read policy file | `GET /tailnet/-/acl` (Accept: application/hujson) |
| Validate policy | `POST /tailnet/-/acl/validate` |
| Apply policy | `POST /tailnet/-/acl` (If-Match: `"<etag>"`) |
| List devices | `GET /tailnet/-/devices` |

`-` in paths means the key's default tailnet.

## Policy modification workflow (MANDATORY)

Every change to the tailnet policy file, anything in it, follows these five
steps in order. Never skip, never reorder.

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

## Symptom → where

| Symptom | Where |
|---|---|
| "X can't reach Y", slow, ping fails, a device shows offline | `references/runbook-connectivity.md` |
| A homelab LAN address does not answer from outside the home network | `references/runbook-unreachable-outside.md` |
| Subnet router not routing, routes not approved | `references/runbook-subnet-router.md` |
| Serve, funnel or Cloudflare Tunnel: which one to expose a service | `references/runbook-serve-funnel-tunnel.md` |
| An SSH call waits on a login URL; upgrading tailscale drops SSH | `references/runbook-tailscale-ssh.md` |

## References and scripts

- `references/policy-syntax.md`, `acl-examples.md`, `grant-examples.md`,
  `serve-funnel.md` — pinned copies of the official docs (retrieval date in
  each header). Consult them before writing policy from memory; if one
  contradicts memory, the reference wins.
- `scripts/validate-policy.sh <file>` — validates a policy file against the
  API; exit 0 valid, 1 invalid or request failed.
- `bash "${CLAUDE_SKILL_DIR}/scripts/diagnose.sh" [peer]` — this client's
  state, netcheck, and a ping to the peer judged on its last reply. Exit 0 =
  nothing found, 1 = a problem is listed with its fix.
- `scripts/setup.sh` — credential onboarding, run by the USER in their own
  terminal, never by Claude.
