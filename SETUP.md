# SETUP — the details, for those who want to understand

## How it works

No server. No MCP. No background process. Claude Code reads the SKILL.md
files (workflow rules + runbooks), and when it needs live data it runs the
bundled bash scripts, which call the APIs directly with `curl`:

```
┌─────────────┐   reads    ┌──────────────────────────────┐
│ Claude Code │──────────▶│ SKILL.md                      │
│             │            │  workflows · guardrails ·    │
│             │            │  runbooks · decision matrices│
│             │   runs     └──────────────────────────────┘
│             │──────────▶ scripts/*.sh
└─────────────┘                │ curl + jq
                               ▼
              ┌────────────────────────────────┐
              │ Tailscale API  ·  Proxmox API  │
              └────────────────────────────────┘
                               ▲
                               │ sourced (chmod 600)
              ~/.config/claude-homelab/credentials.env
```

Dependencies: `bash`, `curl`, `jq`, `git` (install only). That's all.

## Install

### Method 1 — one command (repo must be public/accessible to you)

```bash
curl -fsSL https://raw.githubusercontent.com/Enzojol/claude-homelab-skills/main/install.sh | bash
```

### Method 2 — clone

```bash
git clone https://github.com/Enzojol/claude-homelab-skills.git
bash claude-homelab-skills/install.sh
```

Both copy `skills/` → `~/.claude/skills/`, the `/homelab` command →
`~/.claude/commands/`, and the canonical `setup.sh` →
`~/.config/claude-homelab/setup.sh`.

**Update** = re-run either method — old copies are replaced cleanly,
credentials untouched.

## Creating the tokens

⚠ Both consoles show the secret **only once**, at creation time. Have the
setup terminal ready before you click Generate.

### Proxmox — read-only first

1. **Create a dedicated user**: Datacenter → Permissions → Users → Add.
   User name `claude`, realm `pve` (Proxmox VE authentication). No need
   for a password — the token authenticates by itself.
2. **Create the token**: Datacenter → Permissions → API Tokens → Add.
   User `claude@pve`, Token ID e.g. `claude`, **Privilege Separation:
   CHECKED** (the token gets only the permissions you grant IT, not the
   user's).
3. **Grant the token a role**: Datacenter → Permissions → Add → API Token
   Permission. Path `/`, API Token `claude@pve!claude`, Role
   **PVEAuditor** (read-only), Propagate checked.
4. Run `bash ~/.claude/skills/proxmox-ops/scripts/setup.sh` in your
   terminal, paste host and token when prompted (input is hidden).

### Privilege escalation for the write phase

Start read-only. When you're ready to let Claude perform write operations,
don't widen to Administrator — grant a scoped role on a scoped path:

- Datacenter → Permissions → Add → API Token Permission
- Path: `/vms/<id-of-a-TEST-vm>` (e.g. `/vms/999`)
- Role: **PVEVMAdmin**
- This allows start/stop/config/snapshot on that one guest and nothing
  else. Widen the path only as trust grows.

### Tailscale

1. Admin console → **Settings → Keys → API access token → Generate
   access token…**
2. Scopes: minimal. `devices:read` + `policy_file` read/write covers
   everything these skills do. Avoid all-scope tokens.
3. Expiration: 90 days (you'll rotate via the same setup.sh).
4. Run `bash ~/.claude/skills/tailscale-ops/scripts/setup.sh` and paste
   the token (hidden input, tested immediately).

## Credentials file

`~/.config/claude-homelab/credentials.env`, `chmod 600`, sourced by every
script. Environment variables of the same names take effect as fallback if
the file is absent — for those who prefer their own secret management.

```
PROXMOX_HOST=192.168.1.10:8006
PROXMOX_TOKEN_ID=claude@pve!claude
PROXMOX_TOKEN_SECRET=…
PROXMOX_VERIFY_TLS=false
TAILSCALE_API_KEY=tskey-api-…
TAILSCALE_TAILNET=-
TAILSCALE_API_BASE=        # optional — headscale users point this at their instance
```

Rule enforced by both skills: **if a token is ever pasted into the chat,
Claude warns you, tells you to revoke it, and redirects to setup.sh.**
Conversation history is not a secret store.

## Troubleshooting

| Symptom | Cause & fix |
|---|---|
| `401` from Proxmox | Token invalid **or role missing**. The #1 miss: creating the token but forgetting step 3 (API Token Permission). With Privilege Separation, the *token* needs its own grant. |
| `401` from Tailscale | Token expired (90-day default) or missing scopes. Regenerate, re-run setup.sh. |
| Timeout to Proxmox | Wrong IP/port. Web UI port is **8006**. Firewall between you and the host? On the tailnet, use the Tailscale IP. |
| SSL errors | Self-signed cert (Proxmox default). Scripts use `-k` unless `PROXMOX_VERIFY_TLS=true`. For proper certs, set it to `true`. |
| Skill doesn't trigger | Check it's listed: `/skills` in Claude Code. Folder must be `~/.claude/skills/<name>/SKILL.md` — one level, exact name. Re-run install.sh if missing. |
| `/homelab` unknown | `~/.claude/commands/homelab.md` missing — re-run install.sh. |
| `jq: command not found` | `brew install jq` / `apt install jq`. |
| setup.sh test succeeds but Claude gets 401 | Two different credential sources — check env vars aren't overriding the file (or vice versa). |

## Uninstall

```bash
bash uninstall.sh
```

Removes skills and the `/homelab` command, then asks before deleting
`~/.config/claude-homelab` (that one holds your credentials). Manual
equivalent:

```bash
rm -rf ~/.claude/skills/tailscale-ops ~/.claude/skills/proxmox-ops \
       ~/.claude/commands/homelab.md ~/.config/claude-homelab
```
