# claude-homelab-skills

![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)
![Claude Code](https://img.shields.io/badge/Claude_Code-skills-orange)
![Shell](https://img.shields.io/badge/scripts-bash-green)

**The safety and orchestration layer your homelab AI is missing.**

Two Claude Code skills — `tailscale-ops` and `proxmox-ops` — that give
Claude *judgment*, not just tools.

## The problem

I wanted Claude to manage my tailnet and my Proxmox box. What I found:
8+ Tailscale MCP servers and 6+ Proxmox ones, some exposing 120 raw
tools. They give Claude **hands** — none give it **judgment**. Nothing
stops it from applying an ACL policy that locks you out of your own
tailnet, or deleting a VM without checking for a backup.

So I wrote down the workflows I'd want anyone — human or AI — to follow
on my own infra:

- **Validation before application** — every Tailscale policy change goes
  through `GET current → diff → /acl/validate → user confirmation → apply`,
  with ETag concurrency protection.
- **Lockout prevention** — before applying any policy, verify the admin
  keeps access (policy `tests` assertions do the proving). In doubt: refuse.
- **Snapshot-before-write** — destructive Proxmox operations require a
  fresh snapshot or verified recent backup, the exact command shown, and
  explicit confirmation. UPID tasks are polled to completion — success is
  never announced from an accepted request.
- **Ordered diagnostic runbooks** — "subnet router not routing" walks
  advertised-vs-approved routes → IP forwarding → client flags → route
  conflicts → firewall, in the order that finds the cause fastest.
- **Zero-friction onboarding** — one install command, one `/homelab` hub,
  one guided `setup.sh`. Your API tokens never touch the chat.

## Zero-install philosophy

No Node, no Docker, no MCP server process. A skill is a folder of markdown
and bash; the only runtime dependencies are `curl` and `jq`. Credentials
live in one `chmod 600` file.

```
Claude Code ──reads──▶ SKILL.md (workflows + guardrails)
     │
     └──runs──▶ scripts/*.sh ──curl──▶ Tailscale / Proxmox API
                     ▲
                     └── ~/.config/claude-homelab/credentials.env (600)
```

## Quick start

```bash
curl -fsSL https://raw.githubusercontent.com/Enzojol/claude-homelab-skills/main/install.sh | bash
# then open Claude Code and type:  /homelab
# and follow the guide.
```

(Or clone first: `git clone https://github.com/Enzojol/claude-homelab-skills.git && bash claude-homelab-skills/install.sh`.)

Needs: macOS or Linux, [Claude Code](https://claude.com/claude-code), `curl`, `jq`, `git`. Nothing else.

`/homelab` shows connection status per service, and for anything not yet
configured, tells you exactly where to create the token and which command
to run **in your own terminal** — the secret never enters the conversation:

```
Homelab Skills — Status
─────────────────────────
Proxmox    ✓ connected — pve 9.1.1, 3 VMs, 2 containers
Tailscale  ✗ not configured

Tailscale setup
  1. Create token: Admin console → Settings → Keys → API access token
  2. → Run in YOUR terminal (not here): bash ~/.claude/skills/tailscale-ops/scripts/setup.sh
     (your token stays out of the chat)

→ Next: run Tailscale setup.sh in your terminal, then re-run /homelab
```

## What the validation workflow looks like

Ask: *"open port 8096 on my media server to my family group"*

1. Claude reads your current policy (HuJSON, comments preserved).
2. Shows you a **unified diff** — not a rewritten file.
3. Runs it through `POST /acl/validate` and shows the verdict.
4. Verifies your admin devices still have access (anti-lockout check,
   backed by a policy `tests` assertion).
5. Applies **only after you confirm the diff** — with `If-Match` so a
   concurrent edit fails instead of being silently overwritten.

Ask: *"delete VM 104"*

1. Claude checks for a recent backup of 104 — none? It proposes one first.
2. Shows the exact API call it intends to make.
3. Waits for your confirmation.
4. Polls the task (UPID) to its final state before reporting the result.

## Comparison

| | claude-homelab-skills | MCP servers (various) | 0oAstro/tailscale-skill | 3shn/skill-proxmox |
|---|---|---|---|---|
| Runtime deps | curl + jq | Node/Docker + running process | curl + jq | none (advisory) |
| Policy validate-before-apply | ✓ mandatory workflow | ✗ raw tool | ✓ available | n/a |
| Anti-lockout verification | ✓ refuses on doubt | ✗ | ✗ | n/a |
| Ordered diagnostic runbooks | ✓ | ✗ | ✗ | partial |
| UPID poll-to-completion | ✓ mandatory | varies | n/a | ✗ |
| Guided credential onboarding | ✓ /homelab + setup.sh | manual env vars | manual env vars | manual |
| Secrets kept out of chat | ✓ by design | depends | depends | depends |

## Documentation

- [SETUP.md](SETUP.md) — how it works in detail, token creation with full
  UI paths, privilege escalation for write operations, troubleshooting.
- `skills/*/references/` — official Tailscale docs pinned with retrieval
  dates, Proxmox CLI cheatsheet.

## Plugin install (alternative)

The repo doubles as a Claude Code plugin marketplace, so this works too:

```
/plugin marketplace add Enzojol/claude-homelab-skills
/plugin install claude-homelab-skills@claude-homelab-skills
```

## Uninstall

```bash
bash uninstall.sh   # asks before touching your credentials
```

## Author

I'm Enzo ([@Enzojol](https://github.com/Enzojol)). I built and tested
this against my own homelab — Proxmox VE on a Ryzen 7840HS mini-PC
running my LXC fleet, plus my personal Tailscale tailnet. Every workflow
in here is one I actually run, not a mock: the snapshot-before-write
rule exists because it's my containers on the line.

## License

[MIT](LICENSE) © Enzo
