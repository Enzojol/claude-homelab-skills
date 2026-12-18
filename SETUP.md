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

`SKILL.md` holds the rules that apply every time (gotchas, credentials, the
golden rule or the policy workflow, a symptom table). The runbooks live in
`references/runbook-*.md` and are read only when the symptom table sends
Claude there, so a session that only polls a task does not carry them.

## Other clients

The skill folders follow the open Agent Skills layout, so another client that
reads `SKILL.md` can use them. What carries over:

| Client | What works |
|---|---|
| Claude Code | Everything, hooks included (plugin or `install.sh`). |
| Codex, Cursor, other Agent Skills clients | The skills and the scripts. No hooks: the guard does not run. Set the skill folder path where a script is named: the `${CLAUDE_SKILL_DIR}` variable is a Claude Code feature, so run `scripts/<name>.sh` relative to the skill's folder. `disable-model-invocation` and `hooks` in the frontmatter are Claude Code keys that these clients may ignore: the `homelab` hub may then load on its own. |
| claude.ai | Not suitable: the skills need a shell to run the scripts and `ssh`. |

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
`~/.claude/skills/`, the canonical `setup.sh` to
`~/.config/claude-homelab/setup.sh`, and the guard hook script to
`~/.config/claude-homelab/guard.sh` (see [Guard hooks](#guard-hooks)).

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

## Guard hooks

The skills are instructions; Claude can still get a command wrong. The pack
adds a `PreToolUse` hook on Claude Code's Bash tool,
`skills/proxmox-ops/scripts/guard.sh`, that reads each command before it
runs. It never runs the command, opens no connection and reads no
credential.

| The command contains | The hook |
|---|---|
| `qm`/`pct` `destroy`, `rollback`, `delsnapshot`; `qmrestore` or `pct restore` with `--force`; `pvesm free`; `pvesh delete`; `pvesh create …/snapshot/<name>/rollback` | asks: confirm a backup or snapshot of this guest exists and was checked |
| `curl` with method `DELETE` on `/api2/json/nodes/<node>/qemu\|lxc/<id>` (`<id>` written out or a shell variable: `$VMID`, `${VMID}`, `"$id"`), or `POST` (explicit, or implied by `-d`) on `…/qemu\|lxc/<id>/snapshot/<name>/rollback` | asks: same reason |
| `vzdump … --remove 1`; `curl` with method `DELETE` on `/api2/json/nodes/<node>/storage/<storage>/content/<volume>` | asks: the backups it deletes must not be the only good copy |
| `pveum` with `delete`/`remove` (users, tokens, ACLs) | asks: another admin login must still work |
| `tailscale down`, `tailscale logout`, `tailscale up --reset` | asks: another way into the node must be ready |
| `POST`/`PUT` to `/api/v2/tailnet/<tailnet>/acl` (not `/acl/validate`) | asks unless `validate-policy.sh` passed this exact file (same SHA-256) in the last 30 minutes, and when there is no `If-Match` header; an inline body always asks |
| two or more of `qm`/`pct` `set`, `destroy`, `stop`, `shutdown`, `reboot`, `start`, `migrate`, `rollback`, `resize` | refuses: one write per command |
| anything else, including reads | stays silent; the normal permission flow decides |

"Asks" means Claude Code shows its permission prompt with the reason and a
source label (`[plugin:homelab-ops]` or `[skill]`); you decide. In a
non-interactive run (`claude -p`) nobody can answer, so the call is refused
and Claude reads the reason instead.

The hook splits the command on `&&`, `||`, `;`, `|`, `&`, parentheses and
newlines, removes quotes, and skips `sudo`, `env`, variable assignments,
`timeout`, `nohup` and full paths such as `/usr/sbin/qm`. It follows the
quoted command of `ssh host '…'` (with `ssh` options before and after the
host skipped: `ssh pve -t qm destroy 100` is seen), `bash -c`/`sh -c`,
`eval`, `pct exec <id> --` and `qm guest exec <id> --` (the words after the
id stay whole, so `sh -c "tailscale logout"` is seen), the here-document fed
to `ssh` or a shell, and `$( )` or backticks. It reads `curl` options in
the usual spellings: combined short options (`-sX DELETE`, `-ksSX DELETE`,
`-sSd @file`), a value attached to its letter (`-XDELETE`, `-d@file`), and
`--name=value` (`--request=DELETE`, `--data-binary=@file`); `-d`, `--data*`,
`--json` and `-F` without `-X` mean `POST`, `-T` means `PUT`, `-G` keeps
`GET`. Words inside quotes are arguments, so `grep "qm destroy" notes.md`
and a commit message that mentions a command pass silently. `qm destroy
--help` asks too: the hook does not read option meanings.

`validate-policy.sh` records each file it passes as
`${TMPDIR:-/tmp}/claude-homelab/validated/<sha256>`. The hook resolves
`--data-binary @file` (or `-d @file`, `-T file`) against the session's
working directory and looks for that marker. A file edited after validation,
a marker older than 30 minutes, or a file that lives on another host (inside
`ssh '…'`) all lead to the prompt.

**How it is wired.** Plugin install: `hooks/hooks.json` runs the script for
every Bash call while the plugin is enabled. `install.sh`: the `proxmox-ops`
and `tailscale-ops` frontmatter declares the hook, which runs the copy at
`~/.config/claude-homelab/guard.sh`; a frontmatter hook starts only once the
skill has been used in the session, so a destructive command typed before
any homelab skill loaded is not checked. In a plugin install that copy is
absent and the frontmatter hook does nothing, so the check never runs twice.
With both installs (plugin and `install.sh`), it runs twice and asks twice;
`status.sh` (the `/homelab` hub) says so, and says when the copy differs from
the skill's `guard.sh` (an older install: run `install.sh` again).

**Limits.**

- Hooks exist only in Claude Code. Other Agent Skills clients get the skills
  and scripts without the guard.
- Not inspected: a script written to a file and then run
  (`bash cleanup.sh`); code run by another interpreter (`python -c`,
  `perl -e`, `node -e`); shell functions and aliases defined elsewhere, such
  as in your shell profile (the hook sees the name, not the body); a command built from variables (`$Q destroy`); an API call
  made with another HTTP client than `curl` (`wget`, `http`, a script);
  `curl` options read from a `-K`/`--config` file; the `/api2/extjs/` API
  path (the rules match `/api2/json/`); commands piped into a shell or into
  `ssh` (`echo "qm destroy 100" | bash`); commands run through `setsid`,
  `find -exec`, `flock`, `script -c` or `parallel`; `tailscale up
  --force-reauth`.
- The hook needs `jq`. Without it, it reports an error and checks nothing.
  It has 10 seconds; past that, Claude Code drops its answer and the normal
  permission flow decides.
- It reduces risk; it does not replace backups, or a least-privilege token
  that cannot destroy anything in the first place.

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
| `homelab guard: jq not found` after Bash calls | The guard hook cannot check commands without `jq`; install it. |
| A policy apply asks although you validated | The file changed after validation, the validation is older than 30 minutes, or `validate-policy.sh` ran with a different `TMPDIR`. Validate the exact file again, then apply. |
| setup.sh test succeeds but Claude gets 401 | Two different credential sources — check env vars aren't overriding the file (or vice versa). |

## Uninstall

```bash
bash uninstall.sh
```

Removes the three skills, the guard hook copy
(`~/.config/claude-homelab/guard.sh`) and the 0.1.x `/homelab` command file
if present, then asks before deleting `~/.config/claude-homelab` (that one
holds your credentials). Manual equivalent:

```bash
rm -rf ~/.claude/skills/tailscale-ops ~/.claude/skills/proxmox-ops \
       ~/.claude/skills/homelab ~/.config/claude-homelab
```

Plugin users: `/plugin uninstall homelab-ops@enzojol-homelab`.
