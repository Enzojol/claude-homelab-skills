# SETUP — the details, for those who want to understand

## How it works

No server. No MCP. No background process. Claude Code reads the SKILL.md
files (workflow rules + runbooks) and their references when needed. For live
data it runs the bundled bash scripts, which call the APIs directly with
`curl`; for host work it runs commands in a root shell on the Proxmox node,
always showing the exact command and waiting for your yes:

```
┌─────────────┐   reads    ┌──────────────────────────────┐
│ Claude Code │──────────▶│ SKILL.md + references         │
│             │            │  workflows · guardrails ·    │
│             │            │  runbooks · decision matrices│
│             │   runs     └──────────────────────────────┘
│             │──────────▶ scripts/*.sh ── curl + jq ──▶ Tailscale API · Proxmox API
│             │                ▲
│             │                │ sourced (chmod 600)
│             │            ~/.config/claude-homelab/credentials.env
│             │   ssh
│             │──────────▶ Proxmox node: pct · qm · vzdump · pveum · apt
└─────────────┘
```

Dependencies: `bash`, `curl`, `jq`, `git` (install only), and `ssh` for host
work. That's all.

## Install

### Method 1 — one command

```bash
curl -fsSL https://raw.githubusercontent.com/Enzojol/claude-homelab-skills/main/install.sh | bash
```

### Method 2 — clone

```bash
git clone https://github.com/Enzojol/claude-homelab-skills.git
bash claude-homelab-skills/install.sh
```

Both copy the three skills (`proxmox-ops`, `tailscale-ops`, `homelab`) to
`~/.claude/skills/`, and the canonical `setup.sh` to
`~/.config/claude-homelab/setup.sh`.

**Update** = re-run either method — old copies are replaced cleanly,
credentials untouched. Coming from 0.1.x, it also removes the old
`~/.claude/commands/homelab.md` (the hub is a skill now).

### Method 3 — plugin

```
/plugin marketplace add Enzojol/claude-homelab-skills
/plugin install homelab-ops@enzojol-homelab
```

Use one method, not the plugin and `install.sh` together. Plugin users
upgrading from 0.1.x: see the upgrade note in [CHANGELOG.md](CHANGELOG.md).

## Creating the tokens

⚠ Both consoles show the secret **only once**, at creation time. Have the
setup terminal ready before you click Generate.

The setup script, with an `install.sh` install:
`bash ~/.config/claude-homelab/setup.sh` (it asks which service). With a
plugin install, type `/homelab`: it prints the full path of the script.

### Proxmox — read-only first

1. **Create a dedicated user**: Datacenter → Permissions → Users → Add.
   User name `claude`, realm `pve` (Proxmox VE authentication). No need
   for a password — the token authenticates by itself.
2. **Create the token**: Datacenter → Permissions → API Tokens → Add.
   User `claude@pve`, Token ID e.g. `claude`, **Privilege Separation:
   CHECKED** (the token gets only the permissions you grant IT, not the
   user's). On PVE 9.3 a token policy may require an expiry date: set one
   and note it.
3. **Grant the token a role**: Datacenter → Permissions → Add → API Token
   Permission. Path `/`, API Token `claude@pve!claude`, Role
   **PVEAuditor** (read-only), Propagate checked.
4. Run the setup script in your terminal, choose `proxmox`, paste host and
   token when prompted (input is hidden).

Before PVE 9.3, PVEAuditor cannot list pending package updates; the health
check says so instead of failing. Don't widen the role for it.

### Privilege escalation for the write phase

Start read-only. When you're ready to let Claude perform write operations
through the API, don't widen to Administrator — grant a scoped role on a
scoped path:

- Datacenter → Permissions → Add → API Token Permission
- Path: `/vms/<id-of-a-TEST-vm>` (e.g. `/vms/999`)
- Role: **PVEVMAdmin**
- This allows start/stop/config/snapshot on that one guest and nothing
  else. Widen the path only as trust grows. Creating privileged containers
  also needs `Sys.Modify` (PVE 9).

### Shell access to the node

Most host work (upgrades, `pct`, `vzdump`, `pveum`) happens in a root shell
on the node: give Claude Code an SSH path you are comfortable with (a key
for `root@<node>`, or Tailscale SSH). With Tailscale SSH in check mode, the
first connection prints a login URL and waits until you approve it in your
browser. Every command still goes through the confirmation rule.

### Tailscale

1. Admin console → **Settings → Keys → Generate access token…**
2. An API access token has **no scopes**: it acts with the full rights of
   the user who creates it. Create it from an account whose rights you are
   fine with Claude using.
3. Expiration: up to 90 days (rotate by re-running the setup script).
4. Run the setup script, choose `tailscale`, and paste the token (hidden
   input, tested immediately).

## Credentials file

`~/.config/claude-homelab/credentials.env`, `chmod 600`, sourced by every
script, never read into the chat. Environment variables of the same names
take effect as fallback if the file is absent — for those who prefer their
own secret management. The setup script shell-quotes values.

```
PROXMOX_HOST=192.0.2.10:8006
PROXMOX_TOKEN_ID=claude@pve\!claude
PROXMOX_TOKEN_SECRET=…
PROXMOX_VERIFY_TLS=false
TAILSCALE_API_KEY=tskey-api-…
TAILSCALE_TAILNET=-
TAILSCALE_API_BASE=        # optional — headscale users point this at their instance
```

Rule enforced by the skills: **if a token is ever pasted into the chat,
Claude warns you, tells you to revoke it, and redirects to setup.sh.**
Conversation history is not a secret store.

## Troubleshooting

| Symptom | Cause & fix |
|---|---|
| `401` from Proxmox | Token ID or secret wrong, or the token expired. |
| `0 VMs, 0 containers` although you have guests | The token has no role. The #1 miss: creating the token but forgetting step 3 (API Token Permission). With Privilege Separation, the *token* needs its own grant. |
| `Permission check failed (/nodes/<node>, Sys.Modify)` | PVE before 9.3 reading pending updates with PVEAuditor. Expected; upgrade or ignore. |
| `401` from Tailscale | Token expired (90 days at most). Generate a new one, re-run setup.sh. |
| Timeout to Proxmox | Wrong IP/port (web UI port is **8006**), a firewall in between, or you are away from home and Tailscale is not running on this machine. |
| SSL errors | Self-signed cert (Proxmox default). Scripts use `-k` unless `PROXMOX_VERIFY_TLS=true`. For proper certs, set it to `true`. |
| Skill doesn't trigger | Check it's listed: `/skills` in Claude Code. With install.sh the folder must be `~/.claude/skills/<name>/SKILL.md`; with the plugin, check `/plugin`. Re-install if missing. |
| `/homelab` unknown | The `homelab` skill is missing: re-run install.sh, or check the plugin is installed and enabled. |
| Every skill listed twice | Both install.sh and the plugin are installed. Remove one. |
| `jq: command not found` | `brew install jq` / `apt install jq`. |
| setup.sh test succeeds but Claude gets 401 | Two different credential sources — check env vars aren't overriding the file (or vice versa). |

## Uninstall

```bash
bash uninstall.sh
```

Removes the three skills (and the 0.1.x `/homelab` command file if present),
then asks before deleting `~/.config/claude-homelab` (that one holds your
credentials). Manual equivalent:

```bash
rm -rf ~/.claude/skills/tailscale-ops ~/.claude/skills/proxmox-ops \
       ~/.claude/skills/homelab ~/.config/claude-homelab
```

Plugin users: `/plugin uninstall homelab-ops@enzojol-homelab`.
