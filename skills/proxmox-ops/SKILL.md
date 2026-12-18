---
name: proxmox-ops
description: >
  Use for any work on a Proxmox host or its guests, also when the request
  does not say "Proxmox": "update the server", "reboot the host", "back up
  before the change", "the homelab is unreachable", "the app on my server
  did not come back after a reboot", "this container is offline in
  Tailscale". Careful Proxmox VE administration over the API or a root
  shell on the node: VM and LXC lifecycle with a backup or snapshot before
  every write, vzdump backups and restores, task (UPID) polling, storage and
  thin-pool checks, host upgrades and reboots, qm, pct, pvesm, pveum.
  Keywords: proxmox, pve, vm, lxc, container, vzdump, backup, snapshot,
  qemu, cluster, thin pool, passthrough, homelab virtualization.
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

# proxmox-ops

Judgment layer for Proxmox VE: the part that checks twice. Reads are free.
Writes follow the golden rule, whichever path they take. No exceptions.

## Gotchas

Add new mistakes here.

- A bind or device mount (`mpN:` source starting with `/`) blocks snapshots
  (`snapshot feature is not available`): take a vzdump.
  `references/guest-patterns.md` §1.
- `apt upgrade` can restart tailscaled or sshd and drop your SSH session
  (`closed by remote host`): run it detached with `systemd-run`.
  `references/host-operations.md` §3.
- A guest without `onboot` stays down after a reboot or power cut.
  `references/guest-patterns.md` §3.
- Chained writes hide the first failure. `references/guest-patterns.md` §2.
- `perl: warning: Setting locale failed.` floods the output: SSH forwards a
  locale the host lacks. `references/host-operations.md` §1.
- Before PVE 9.3 an auditor token cannot list updates (`Permission check
  failed (/nodes/<node>, Sys.Modify)`): read `apt list --upgradable` over
  SSH, do not widen the role.
- `can't lock file`, `lock: backup`: a stale lock or a running job, check
  active tasks before `qm unlock`. `references/runbook-vm-wont-start.md`.

## Two access paths

- **API token** (`scripts/health-check.sh`, curl): reading nodes, storage,
  guests, tasks, backup jobs. Starts read-only (PVEAuditor).
- **Root shell on the node over SSH**: most writes (`pct`, `qm`, `vzdump`,
  `pveum`, `apt`, `/etc/pve`, `pct exec`).

Same discipline on both. Reaching the host: `references/host-operations.md`.

## Credentials (API path)

Scripts source `~/.config/claude-homelab/credentials.env` (mode 600), falling
back to environment variables. Never open, read or print
`~/.config/claude-homelab/credentials.env`: it holds the secrets. Keys:

```
PROXMOX_HOST=192.0.2.10:8006          # host[:port]
PROXMOX_TOKEN_ID=claude@pve!claude    # user@realm!tokenname
PROXMOX_TOKEN_SECRET=<uuid>
PROXMOX_VERIFY_TLS=false              # self-signed default; true with a proper certificate
```

Auth: `Authorization: PVEAPIToken=<token id>=<secret>` on
`https://<host>/api2/json`. Read-only check:
`bash "${CLAUDE_SKILL_DIR}/scripts/health-check.sh"` (outside Claude Code,
run `scripts/health-check.sh` relative to this skill's folder).

- **Never a root@pam token.** A dedicated user (`claude@pve`), privilege
  separation (the default), `PVEAuditor` on `/`. If the configured token is
  root@pam, warn and recommend recreating it before anything else.
- **Write phase**: `PVEVMAdmin` on a restricted path (`/vms/<test-id>`), not
  Administrator.
- **Missing credentials or 401**: do not improvise. Point to `/homelab`, stop.
- **Token pasted in chat**: warn (it is in the history now), tell the user to
  delete it in Datacenter → Permissions → API Tokens, and to run
  `bash "${CLAUDE_SKILL_DIR}/scripts/setup.sh"` in their own terminal.
  Never use the pasted token.

## Golden rule — write operations

Applies to every change, API or shell: guest start, stop, reboot or delete;
`qm set` / `pct set`; edits under `/etc/pve`; snapshot create, delete or
rollback; restore; migration; storage; host upgrades and reboots; `pveum`;
backup jobs. Before ANY of these:

1. **Safety net when relevant**: destructive and config changes need a fresh
   snapshot or a verified recent backup. Pick it from `pct config <id>` /
   `qm config <id>`: a bind or device mount point rules out a snapshot, so
   take a vzdump. A backup counts once its task ended with exitstatus `OK`
   and `pvesm list <store> --content backup` lists the archive. Start and
   stop need no net, but check for locks first.
2. **Show the exact operation**: the full API call (method + path + body) or
   the exact shell command, before running it.
3. **Explicit user confirmation** on that exact operation. A yes to "restart
   the VM?" is not a yes to `qm stop`.

Then:

- **One write per command.** Never chain writes in one `set -e` script or
  `&&` line. Snapshot, check it exists, change, then re-read the state
  (`pct config`, `pct listsnapshot`, `qm config`) before the next write.
- **Long jobs run detached** (vzdump, restore, host upgrade) with
  `systemd-run --unit=<name> …` on the node, then poll: a dropped SSH session
  no longer kills them. The reboot is its own step.
- **Name what you create**: snapshots `pre-<change>-<YYYYMMDD>`, vzdump notes
  `--notes-template '{{guestname}} pre-<change>'`. Propose `delsnapshot` (a
  write) once the change is verified.
- Before a risky change inside a guest (database migration, major upgrade),
  take a vzdump even if the application has its own dump.
- If Claude Code's permission checks refuse a command, do not look for
  another way to run it. Finish what does not depend on it, then give the
  user the exact command and the reason, and let them run it.

## Async tasks (UPID) — poll before claiming success

A write returns at once with a UPID (`UPID:node:...`), not a result. Never
announce success from the UPID alone. Poll:

```
GET /nodes/{node}/tasks/{upid}/status   → repeat while "status": "running"
pvesh get /nodes/<node>/tasks/<upid>/status   (same, from a shell on the node)
```

Terminal state: `status: "stopped"`; then `exitstatus` `"OK"` = success,
anything else = failure: fetch `GET /nodes/{node}/tasks/{upid}/log` and show
the failing lines. Poll every 2 s, about 5 min; backup, restore and
migration take longer: say so and keep polling.

## Symptom → first check

| Symptom | Where |
|---|---|
| VM or container will not start | `references/runbook-vm-wont-start.md` |
| Storage full, thin pool over-provisioned warning | `references/runbook-storage-full.md` |
| Backup, restore, migrate; a backup failed or was skipped | `references/runbook-backup-restore.md` |
| Files show as `nobody`, Docker or NFS in LXC | `references/runbook-lxc-privileged.md` |
| Create a container | `references/runbook-create-lxc.md` |
| Edit `/etc/pve` | `references/runbook-cluster-config.md` |
| GPU or PCI passthrough | `references/runbook-passthrough.md` |
| Container `offline, last seen …` in Tailscale, LAN address answers | `references/guest-patterns.md` §4 |
| Host silent: web UI, SSH, tailnet; Cloudflare 530 / 1033 | `references/host-operations.md` §4 |

## References and scripts

- `references/cli-cheatsheet.md` — flags and traps for qm, pct, pvesm, vzdump,
  pvesh, pveum.
- `references/host-operations.md` — host access, long jobs, upgrade, reboot,
  outage, hardening.
- `references/guest-patterns.md` — snapshots, start at boot, Tailscale in a
  container, isolated guests, least-privilege access.
- `scripts/health-check.sh` — read-only API check. Exit 0 = nothing flagged,
  2 = lines flagged, 1 = no API.
- `scripts/setup.sh` — credential onboarding, run by the USER in their own
  terminal, never by Claude.
