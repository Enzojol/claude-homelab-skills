---
name: proxmox-ops
description: >
  Careful Proxmox VE administration over the API or a root shell on the
  node: VM and LXC lifecycle with a backup or snapshot before every write,
  vzdump backups and restores, task (UPID) polling, storage and thin-pool
  checks, host upgrades and reboots, guests that stay down after a reboot,
  an unreachable host, Tailscale inside LXC containers, and qm, pct, pvesm,
  vzdump and pveum command guidance.
when_to_use: >
  Use for any work on a Proxmox host or its guests, also when the request
  does not say "Proxmox": "update the server", "reboot the host", "back up
  before the change", "the homelab is unreachable", "the app on my server
  did not come back after a reboot", "this container is offline in
  Tailscale". Keywords: proxmox, pve, vm, lxc, container, vzdump, backup,
  snapshot, qemu, cluster, storage pool, thin pool, passthrough, homelab
  virtualization.
metadata:
  author: Enzo (@Enzojol)
---

# proxmox-ops

Judgment layer for Proxmox VE. The API and the shell give you hands; this
skill is the part that checks twice. Read operations are free. Write
operations follow the golden rule, whichever path they take. No exceptions.

## Two access paths

| Path | Use it for |
|---|---|
| API token (`scripts/health-check.sh`, curl) | Reading: nodes, storage, guests, tasks, backup jobs. Starts read-only (PVEAuditor). |
| Root shell on the node over SSH | Most writes in a homelab: `pct`, `qm`, `vzdump`, `pveum`, `apt`, files under `/etc/pve`, and `pct exec` into containers. |

Both are normal. Use the API when the token's rights cover the job; use the
shell for what the API cannot do or the token may not do. Same discipline on
both: show the exact command, then the golden rule. How to reach the host
(Tailscale SSH check mode, keys, locale noise): `references/host-operations.md`.

## Credentials (API path)

Scripts source `~/.config/claude-homelab/credentials.env` (mode 600), falling
back to environment variables. Never open or print that file: it holds the
secret. Keys:

```
PROXMOX_HOST=192.0.2.10:8006          # host[:port]
PROXMOX_TOKEN_ID=claude@pve!claude    # user@realm!tokenname
PROXMOX_TOKEN_SECRET=<uuid>
PROXMOX_VERIFY_TLS=false              # self-signed default; true with a proper certificate
```

API auth header: `Authorization: PVEAPIToken=<token id>=<secret>`.
Base URL: `https://<host>/api2/json`.

- **Never a root@pam token.** A dedicated user (`claude@pve`), a token with
  privilege separation (the default), and its own ACL: `PVEAuditor` on `/`.
  With `--privsep 0` the token inherits the user's rights instead; then the
  ACL goes on the user. If the configured token is root@pam, warn and
  recommend recreating it before anything else.
- **Write phase**: `PVEVMAdmin` on a restricted path (`/vms/<test-id>`), not
  Administrator. Creating privileged containers needs `Sys.Modify` (PVE 9).
- **PVE 9.3 token policy** can require an expiry or privilege separation:
  a new token may be refused without them.
- **Pending updates**: before PVE 9.3, `GET /nodes/{node}/apt/update` with an
  auditor token fails with `Permission check failed (/nodes/<node>,
  Sys.Modify)`; 9.3 accepts `Sys.Audit`. Don't widen the role for this: read
  `apt list --upgradable` over SSH, or upgrade.
- **Missing credentials or 401**: don't improvise. Show the state, point to
  `/homelab`, stop.
- **Token pasted in chat**: warn (it is in the history now), tell the user to
  delete it in Datacenter → Permissions → API Tokens, and to run
  `bash "${CLAUDE_SKILL_DIR}/scripts/setup.sh"` in their own terminal.

## Golden rule — write operations

Applies to every change, API or shell: start, stop, shutdown, reboot, reset or
delete of a guest; `qm set` / `pct set` (onboot, startup, mount points,
devices included); edits under `/etc/pve` (guest configs, firewall files,
storage.cfg); snapshot create, delete or rollback; restore; migration;
storage changes; host `apt` upgrades and reboots; `pveum` users, tokens and
ACLs; backup job changes. Before ANY of these:

1. **Safety net when relevant**: destructive and config changes need a fresh
   snapshot or a verified recent backup. Pick the net from `pct config <id>`
   / `qm config <id>`: a container with a bind or device mount point (an
   `mpN:` line whose source starts with `/`) cannot be snapshotted
   (`snapshot feature is not available`), so take a vzdump instead
   (`references/guest-patterns.md`). A backup counts once its task ended with
   exitstatus `OK` and `pvesm list <store> --content backup` lists the
   archive. Start and stop need no net, but check for locks first.
2. **Show the exact operation**: the full API call (method + path + body) or
   the exact shell command, before running it.
3. **Explicit user confirmation** on that exact operation. A yes to "restart
   the VM?" is not a yes to `qm stop`.

Then:

- **One write per command.** Never chain several writes in one `set -e`
  script or `&&` line: when one fails, the rest silently does not run and a
  single error line is all you see. Snapshot, check it exists, change, then
  re-read the state (`pct config`, `pct listsnapshot`, `qm config`) before
  the next write.
- **Long jobs run detached** (vzdump, restore, host upgrade) with
  `systemd-run --unit=<name> …` on the node, then poll: a dropped SSH
  session no longer kills them. See `references/host-operations.md`.
- **Name what you create**: snapshots `pre-<change>-<YYYYMMDD>`, vzdump notes
  `--notes-template '{{guestname}} pre-<change>'`. Say when a snapshot can
  go, and once the change is verified propose `pct delsnapshot` /
  `qm delsnapshot` (a write): old snapshots hold space in the pool.
- **Before a risky change inside a guest** (a database migration, a major
  upgrade), take a vzdump of the guest even if the application has its own
  dump.
- **If Claude Code's permission checks refuse a command**, do not look for
  another way to run it. Finish what does not depend on it, then give the
  user the exact command and the reason, and let them run it.

Read operations (status, list, config read, task log read,
`pct listsnapshot`) are always free.

## Async tasks (UPID) — poll before claiming success

Almost every Proxmox write returns at once with a UPID string
(`UPID:node:...`), not a result. The operation may still fail afterwards.

Never announce success from the UPID alone. Poll:

```
GET /nodes/{node}/tasks/{upid}/status   → repeat while "status": "running"
pvesh get /nodes/<node>/tasks/<upid>/status   (same, from a shell on the node)
```

Terminal state: `status: "stopped"`. Then check `exitstatus`: `"OK"` =
success; anything else = failure. Fetch the log
(`GET /nodes/{node}/tasks/{upid}/log`) and show the failing lines. Poll every
2 s, timeout about 5 min for normal operations; backup, restore and migration
take longer: say so and keep polling.

## Symptom → first check

| Symptom or exact text | Likely cause | Where |
|---|---|---|
| `snapshot feature is not available` | bind or device mount point in the container | guest-patterns §1 |
| A guest stayed down after a reboot or power cut | `onboot` not set | guest-patterns §3 |
| Tailscale shows a container `offline, last seen …` while its LAN address answers | the container lost `/dev/net/tun` | guest-patterns §4 |
| SSH drops during a host upgrade (`closed by remote host`, then `timed out during banner exchange`) | the upgrade restarted tailscaled or sshd | host-operations §2, §3 |
| Web UI, SSH and all tailnet peers silent; a public site behind Cloudflare Tunnel returns 530 / error 1033 | host off or without network | host-operations §4 |
| `WARNING: Sum of all thin volume sizes (…) exceeds the size of thin pool` in a backup log | thin pool over-provisioned | storage runbook, step 6 |
| `Permission check failed (/nodes/<node>, Sys.Modify)` with an auditor token | listing updates before PVE 9.3 | Credentials |
| `can't lock file … got timeout`, `lock: backup` in the config | stale lock | VM won't start, step 4 |
| `perl: warning: Setting locale failed.` floods the output | the SSH client forwards a locale the host lacks | host-operations §1 |

## Runbook: VM won't start

In order:

1. **Task log first**: the failed start created a task —
   `GET /nodes/{node}/tasks?vmid={vmid}&limit=5`, read the error of the
   most recent `qmstart`. The error usually names the culprit directly.
2. **Config**: `GET /nodes/{node}/qemu/{vmid}/config` — missing ISO in a
   cdrom drive, a hostpci device that disappeared, a bridge that does not
   exist (`vmbr` typo), memory above host capacity.
3. **Storage**: is the disk's storage active? `GET /nodes/{node}/storage`
   → `active: 1`? Full? Volume present (`pvesm list <storage> --vmid <vmid>`)?
4. **Locks**: `lock:` field in the config (backup, snapshot, migrate). A stale
   lock after an interrupted backup is classic. Clearing it
   (`qm unlock <vmid>`) is a write → golden rule, and only after checking that
   no backup or migration is really running
   (`GET /nodes/{node}/tasks?source=active`).

## Runbook: storage full

Identify the consumers, biggest first:

1. Overview: `GET /nodes/{node}/storage` — which store, how full.
2. **Orphan disks**: `pvesm list <storage>` against existing guests — volumes
   of deleted guests, and `unused0/unused1` entries in guest configs.
3. **Backup accumulation**: vzdump files beyond retention —
   `GET /nodes/{node}/storage/{storage}/content?content=backup`, sort by
   `ctime`, compare with `prune-backups`.
4. **Old templates/ISOs**: `content=iso,vztmpl`.
5. **Snapshot sprawl**: guests with many or old snapshots
   (`pct listsnapshot <id>`, `qm listsnapshot <id>`); they grow with the delta.
6. **Thin pool (LVM-thin)**: on the node,
   `lvs -o lv_name,lv_size,data_percent,metadata_percent <vg>`. Guest volumes
   may add up to more than the pool (the backup-log warning above): fine until
   the blocks are really written. Act before data or metadata use reaches
   80–90 %: a full pool makes writes fail for every guest on it. Old snapshots
   are thin volumes in the same pool: they go first.
7. Deleting any of it is a write → golden rule. Propose a deletion list with
   sizes and let the user pick.

## Runbook: backup & restore (vzdump)

- **Backup one guest**: `vzdump <vmid> --storage <store> --mode snapshot
  --compress zstd --notes-template '{{guestname}} pre-<change>'`. VMs:
  snapshot mode is a QEMU live backup and works on any storage. Containers:
  snapshot mode needs snapshot-capable storage (ZFS, LVM-thin, btrfs) for
  every backed-up volume; bind and device mounts are never in the archive,
  so their content needs its own backup. `suspend` is kept for compatibility;
  `stop` = clean shutdown, most consistent. Run it detached (golden rule).
- **Restore**: `qmrestore <archive> <vmid>` / `pct restore <vmid> <archive>`.
  Over an existing vmid it needs `--force 1` and destroys the current guest →
  golden rule, backup check, confirm. From PVE 9.3, a backup of a different
  guest identity is refused unless `--allow-identity-mismatch 1`: stop and
  ask before adding it.
- **Migration**: online needs shared storage or `--with-local-disks`
  (block copy, slow). Check target capacity first
  (`GET /nodes/{target}/status`). It's a task: poll the UPID.
- **Failed backups**: task log; classic causes = storage full, guest lock,
  qemu-guest-agent absent while fsfreeze is expected.
- **Scheduled jobs**: `repeat-missed` off means a run missed while the host
  was down is skipped, not caught up (`pvesh set /cluster/backup/<id>
  --repeat-missed 1`, a write). `scripts/health-check.sh` flags it.

## Runbook: LXC unprivileged vs privileged

Default and recommendation: **unprivileged** (`unprivileged: 1`). Root in the
container = uid 100000 on the host.

uid/gid mapping traps:
- **Bind mounts**: host files owned by uid 1000 appear as `nobody` in the
  container. Fix: chown host-side to 101000 (100000 + container uid), or a
  custom idmap in `/etc/pve/lxc/<id>.conf` (`lxc.idmap` entries + matching
  `/etc/subuid`, `/etc/subgid` on the host). A bind mount also rules out
  `pct snapshot` (golden rule step 1).
- **NFS/CIFS mounts inside the CT**: blocked in unprivileged. Mount on the
  host, bind-mount into the CT (`mp0: /host/path,mp=/ct/path`).
- **Docker inside LXC**: needs `features: nesting=1,keyctl=1`; works
  unprivileged on recent PVE. Set `onboot` on the container and a restart
  policy on the containers inside it. A VM is still the more isolated choice.
- **Tailscale inside LXC**: needs `/dev/net/tun` (guest-patterns §4).
- Privileged only when a device or kernel feature really requires it — say
  why when recommending it.

## Pattern: create LXC from template

1. Template present? `pvesm list <store> --content vztmpl`; else
   `pveam update && pveam available --section system` then
   `pveam download <store> <template>`.
2. Recommended create (adjust sizes to need):

```
pct create <vmid> <store>:vztmpl/<template> \
  --hostname <name> --unprivileged 1 \
  --cores 2 --memory 2048 --swap 512 \
  --rootfs <store>:8 \
  --net0 name=eth0,bridge=vmbr0,ip=dhcp,firewall=1 \
  --features nesting=1 \
  --onboot 1 --startup order=<n> \
  --start 0
```

3. It's a write → golden rule (show the command, confirm). Then start, poll
   the UPID, and check with `pct exec <vmid> -- ip a`.
4. Before calling it done: `onboot` and `startup` set (guest-patterns §3);
   `/dev/net/tun` if it will run Tailscale (§4); firewall file if it should
   only accept a few peers (§5).

## Pattern: cluster config changes

Before ANY change under `/etc/pve` (storage.cfg, corosync, firewall,
guest configs): `tar czf /root/pve-backup-$(date +%F-%H%M).tar.gz /etc/pve`
over SSH. `/etc/pve` is the pmxcfs fuse mount; guest snapshots don't cover
it. Single-node "cluster": no quorum issues; in a real cluster, never edit
corosync.conf without understanding quorum — see the cheatsheet.

## GPU/device passthrough (basic)

Precondition: IOMMU on (`dmesg | grep -i iommu`), device in its own IOMMU
group. VM must be `machine: q35`; add `hostpci0: <bus:dev.fn>,pcie=1`.
Host must not claim the device (blacklist the driver or bind vfio-pci early).
Config change = write → golden rule + snapshot/backup first.

## References & scripts

- `references/cli-cheatsheet.md` — qm/pct/pvesm/vzdump/pvesh/pveum flags that
  matter, known traps.
- `references/host-operations.md` — reaching the host, long jobs, host
  upgrade and reboot, host unreachable, hardening checklist, a read-only
  monitoring token.
- `references/guest-patterns.md` — snapshots and bind mounts, one write per
  step, start at boot, Tailscale in a container, an isolated guest without
  SSH, least-privilege access for another agent.
- `bash "${CLAUDE_SKILL_DIR}/scripts/health-check.sh"` — read-only API check:
  nodes, storage and thin pools, SMART verdicts, pending updates, guests
  (locks, onboot, old snapshots), backup jobs and the last backup task,
  failed tasks. Exit 0 = nothing flagged, 2 = lines flagged, 1 = no API.
  Safe anytime.
- `scripts/setup.sh` — credential onboarding; run by the USER in their own
  terminal, never by Claude.

## Validating this skill (test runs only)

These two phases apply only when the user is testing or validating this
skill itself on a real cluster. Normal operations follow the golden rule
above.

- Phase 1: READ ONLY (status, list, health-check).
- Phase 2 (only after the user's explicit GO): writes ONLY on the designated
  test VM/CT — never anything else.
