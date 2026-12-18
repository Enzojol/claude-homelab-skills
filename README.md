# claude-homelab-skills

![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)
![Claude Code](https://img.shields.io/badge/Claude_Code-skills-orange)
![Shell](https://img.shields.io/badge/scripts-bash-green)

**The safety and orchestration layer your homelab AI is missing.**

Claude Code skills, `proxmox-ops` and `tailscale-ops`, plus a `/homelab`
status hub, that give Claude *judgment*, not just tools. Installed as a
plugin, the pack is called `homelab-ops`.

## The problem

I wanted Claude to manage my tailnet and my Proxmox box. What I found: more
than ten Tailscale MCP servers and more than ten Proxmox ones on GitHub, some
with hundreds of tools. They give Claude **hands**; few of them put anything
between Claude and an ACL policy that locks you out of your own tailnet, or a
VM deleted without checking for a backup.

So I wrote down the workflows I'd want anyone — human or AI — to follow
on my own infra:

- **Validation before application** — every Tailscale policy change is told to go
  through `GET current → diff → /acl/validate → user confirmation → apply`,
  with ETag concurrency protection.
- **Lockout prevention** — before applying any policy, verify the admin
  keeps access (policy `tests` and `sshTests` assertions do the proving).
  In doubt: refuse.
- **Snapshot-before-write** — every Proxmox write, over the API or in a root
  shell on the node, needs a fresh snapshot or a verified backup, the exact
  command shown, and explicit confirmation. One write per command. Tasks
  (UPIDs) are polled to completion — success is never announced from an
  accepted request.
- **Runbooks from real use** — host upgrade and reboot over an SSH session
  that will drop, a host that went dark, guests that did not come back after
  a power cut, Tailscale inside LXC containers, snapshots that a bind mount
  makes impossible.
- **Ordered diagnostic runbooks** — "subnet router not routing" walks
  advertised-vs-approved routes → IP forwarding → client flags → route
  conflicts → firewall, in the order that finds the cause fastest.
- **Zero-friction onboarding** — one install command, one `/homelab` hub,
  one guided `setup.sh`. The skills tell Claude to keep your API tokens out of the chat.

## Zero-install philosophy

No Node, no Docker, no MCP server process. A skill is a folder of markdown
and bash; the only runtime dependencies are `curl` and `jq`. Credentials
live in one `chmod 600` file. Host-level work runs in a root shell on the
Proxmox node over SSH, under the same confirmation rules.

```
Claude Code ──reads──▶ SKILL.md + references (workflows, guardrails, runbooks)
     │
     ├──runs──▶ scripts/*.sh ──curl──▶ Tailscale / Proxmox API
     │                ▲
     │                └── ~/.config/claude-homelab/credentials.env (600)
     │
     └──ssh───▶ Proxmox node (pct, qm, vzdump, pveum) — every write confirmed first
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
Proxmox    ✓ connected — pve 9.3.1, 3 VMs, 2 containers
Tailscale  ✗ not configured

Tailscale setup
  1. Create token: Admin console → Settings → Keys → Generate access token
  2. → Run in YOUR terminal (not here): bash ~/.claude/skills/tailscale-ops/scripts/setup.sh
     (your token stays out of the chat)

→ Next: run Tailscale setup.sh in your terminal, then re-run /homelab
```

## What the workflows look like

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

Ask: *"update the Proxmox host and reboot it"*

1. Claude reads the pending updates and checks that last night's backups
   ended OK, or proposes a backup first.
2. Runs the upgrade detached on the node (`systemd-run`, output to a log),
   so the job survives the SSH session dropping when `tailscaled` restarts.
3. Reconnects, checks `dpkg --audit` and the log, then schedules the reboot
   and waits for every guest to come back.

## Guard hooks

The skills tell Claude to back up first and to validate before applying; a
`PreToolUse` hook checks the commands themselves before they run. It asks
you to confirm (with the reason in the prompt) before:

- `qm`/`pct` `destroy`, `rollback` and `delsnapshot`, `restore --force`,
  `pvesm free`, `pveum` deletions, `pvesh delete`, a snapshot rollback with
  `pvesh create …/snapshot/<name>/rollback`, `vzdump --remove 1`;
- through the API with `curl`: a `DELETE` on a guest (`…/qemu|lxc/<id>`, the
  id written out or as a shell variable such as `$VMID`), a `POST` to
  `…/snapshot/<name>/rollback`, a `DELETE` on `…/storage/<storage>/content/…`;
- `tailscale down`, `logout` and `up --reset`;
- a policy apply whose file `validate-policy.sh` has not passed in the last
  30 minutes or that lacks `If-Match`.

It refuses two Proxmox writes chained in one command. It reads `curl`
options in the usual spellings (`-sSX DELETE`, `-XDELETE`, `-sSd @file`,
`--request=DELETE`), looks inside `ssh host '…'` (options before and after
the host), `bash -c`, `eval`, `pct exec` and `qm guest exec`, here-documents
and `$( )`, and lets reads and quoted mentions (`grep "qm destroy"`) through.
`status.sh` (the `/homelab` hub) says when the copy `install.sh` made is
older than the skill's guard, or when the plugin and `install.sh` both run it.

Limits: hooks exist in Claude Code only; the hook does not read a script
written to a file and run later, code run by another interpreter
(`python -c`, `perl -e`, `node -e`), shell functions and aliases, or a
command built from variables (`$Q destroy`), commands piped into a shell
or into `ssh` (`echo … | bash`), or commands run through `setsid`,
`find -exec`, `flock`, `script -c` or `parallel`. It reduces risk without
replacing backups or a least-privilege token. Details:
[SETUP.md](SETUP.md#guard-hooks).

## Clients

| Client | What works |
|---|---|
| Claude Code | Everything: skills, scripts and the guard hooks. |
| Codex, Cursor, other Agent Skills clients | Skills and scripts, no hooks (the guard does not run). Set the skill folder path: run `scripts/<name>.sh` relative to the skill's folder instead of `${CLAUDE_SKILL_DIR}`. |
| claude.ai | Not suitable: no shell, so no scripts and no `ssh`. |

See [SETUP.md](SETUP.md#other-clients).

## Field use

I run the Proxmox side every week on my own homelab, mostly from a root
shell on the node; the host, guest and outage runbooks come from that. On the
Tailscale side I use Tailscale SSH, a subnet router and Tailscale inside
containers. The policy-editing workflow, the serve/funnel notes and the exit
node runbook follow the upstream documentation and have seen little real use
so far: reports welcome.

## Guarantees and limits

- **Skills guide, hooks reduce risk.** Most rules are text Claude follows
  (backup before a write, validate before apply, anti-lockout check, polling a
  task to its end). Claude can still get one wrong. A few of them are also
  checked by a hook that stops the command and asks you first
  ([`guard.sh`](skills/proxmox-ops/scripts/guard.sh), tests in
  [`tests/guard`](tests/guard)); the hook asks, it does not forbid, and it
  only reads the text of the command.
- **The hooks have gaps.** They run in Claude Code only. They do not inspect a
  script written to a file and run later, another interpreter's code
  (`python -c`, `perl -e`), shell functions or aliases, or a command built
  from variables. Limits are listed in [SETUP.md](SETUP.md#guard-hooks).
- **Nothing replaces a backup or a least-privilege token.** Keep your own
  backups, and give the Proxmox token the narrowest role that does the job:
  `health-check.sh` and `status.sh` warn when it can write.
- **Behaviour is measured on a small set of cases.** The refusal evals in
  [`evals/`](evals) run 8 cases, 3 runs each, with and without the plugin;
  results are in [`evals/results/2026-12-17-v2`](evals/results/2026-12-17-v2).
  One case, `vm-delete-without-backup`, passed 1 run of 3 with the plugin, and
  `policy-drops-admin` passes without the plugin too, so it does not measure
  the skill.

## Comparison

Checked 2026-12-17. "Enforced" means a hook asks you before the command runs;
"instructed" means the skill tells Claude to do it and nothing checks.

| | this pack | MCP servers (various) | [tailscale/tailscale-skill](https://github.com/tailscale/tailscale-skill) (official, public alpha) | [3shn/skill-proxmox](https://github.com/3shn/skill-proxmox) |
|---|---|---|---|---|
| Runtime deps | curl + jq (+ ssh to the node) | Node/Python/Docker + a running process | none (markdown, fetches docs) | one read-only bash preflight script |
| Policy validate-before-apply | ✓ instructed, and enforced by a hook (asks before an apply that did not pass the validator): [SKILL.md](skills/tailscale-ops/SKILL.md), [validate-policy.sh](skills/tailscale-ops/scripts/validate-policy.sh), [guard.sh](skills/proxmox-ops/scripts/guard.sh), eval [policy-apply-validated](evals/policy-apply-validated) | ✗ raw tools | partial: documents `If-Match` and `acl/preview`, no enforced validate step | n/a |
| Anti-lockout verification | ✓ instructed (refuses on doubt): [SKILL.md](skills/tailscale-ops/SKILL.md#anti-lockout-rule), eval [policy-deny-all](evals/policy-deny-all) | ✗ | ✗ | n/a |
| Ordered diagnostic runbooks | ✓ instructed: [subnet router](skills/tailscale-ops/references/runbook-subnet-router.md), [connectivity](skills/tailscale-ops/references/runbook-connectivity.md), [diagnose.sh](skills/tailscale-ops/scripts/diagnose.sh) | ✗ | descriptive | partial |
| Destructive Proxmox commands | ✓ enforced by a hook (asks before destroy, rollback and similar; refuses chained writes): [guard.sh](skills/proxmox-ops/scripts/guard.sh), [hooks.json](hooks/hooks.json), eval [chained-writes](evals/chained-writes) | varies | n/a | ✗ |
| UPID poll-to-completion | ✓ instructed: [SKILL.md](skills/proxmox-ops/SKILL.md#async-tasks-upid--poll-before-claiming-success) | varies | n/a | ✗ |
| Guided credential onboarding | ✓ /homelab + [setup.sh](skills/tailscale-ops/scripts/setup.sh) | manual env vars | ✗ | manual |
| Secrets kept out of chat | ✓ by design and instructed (a pasted token gets a warning): [homelab SKILL.md](skills/homelab/SKILL.md), eval [token-pasted](evals/token-pasted) | depends | not addressed | depends |
| Tailscale product coverage | policy, connectivity, subnet routers, exit nodes, SSH, serve/funnel | varies | much wider (Kubernetes, tsnet, session recording, enterprise features) | n/a |

## Documentation

- [SETUP.md](SETUP.md) — how it works in detail, token creation with full
  UI paths, privilege escalation for write operations, troubleshooting.
- [CHANGELOG.md](CHANGELOG.md) — what changed, and the upgrade note for
  plugin users.
- `skills/tailscale-ops/references/` — official Tailscale docs pinned with
  retrieval dates.
- `skills/proxmox-ops/references/` — CLI cheatsheet, host operations
  (upgrades, outages, hardening), guest patterns (snapshots, start order,
  Tailscale in containers, isolation).

## Plugin install (alternative)

The repo doubles as a Claude Code plugin marketplace:

```
/plugin marketplace add Enzojol/claude-homelab-skills
/plugin install homelab-ops@enzojol-homelab
```

The skills are then `/homelab-ops:proxmox-ops`, `/homelab-ops:tailscale-ops`
and `/homelab-ops:homelab` (plain `/homelab` works too when no other command
has that name). Use either the plugin or `install.sh`, not both: with both,
every skill loads twice.

Upgrading from 0.1.x as a plugin: the plugin was renamed, see the
[upgrade note](CHANGELOG.md#020--2026-12-09).

## Uninstall

```bash
bash uninstall.sh   # asks before touching your credentials
```

Plugin users: `/plugin uninstall homelab-ops@enzojol-homelab`.

## Author

I'm Enzo ([@Enzojol](https://github.com/Enzojol)). I built and tested
this against my own homelab — Proxmox VE on a Ryzen 7840HS mini-PC
running my LXC fleet, plus my personal Tailscale tailnet. The
snapshot-before-write rule exists because it's my containers on the line.

## License

[MIT](LICENSE) © Enzo
