# Proxmox CLI cheatsheet — the flags that matter

Curated for real use, not a man-page dump. Checked against the Proxmox VE 9.3
man pages (2026-12-09). Traps at the bottom. Every write below follows the
golden rule in SKILL.md.

## qm (QEMU VMs)

| Command | Notes |
|---|---|
| `qm list` | All VMs on this node with status/mem/disk |
| `qm status <vmid> --verbose` | Detailed runtime state incl. balloon, agent |
| `qm config <vmid> [--current]` | `--current` shows the running values instead of pending changes |
| `qm start <vmid>` | Fails on lock — check `qm config` first |
| `qm shutdown <vmid> --timeout 120 [--forceStop 1]` | ACPI shutdown; with `--forceStop 1` it hard-stops after the timeout (data-loss risk) |
| `qm stop <vmid>` | Hard poweroff. Data-loss risk on DB workloads |
| `qm set <vmid> --onboot 1 --startup order=<n>[,up=<s>]` | Start at host boot, in order; `up` = seconds to wait before the next guest |
| `qm unlock <vmid>` | Clears a stale lock. VERIFY no task is running first |
| `qm snapshot <vmid> <name> [--vmstate 1]` | `--vmstate` includes RAM = truly consistent |
| `qm listsnapshot <vmid>` / `qm delsnapshot <vmid> <name>` | List; delete once the change it protected is verified |
| `qm rollback <vmid> <snapname>` | DESTROYS current state — confirm + recent backup |
| `qm agent <vmid> ping` | Tests qemu-guest-agent — needed for IP report, fsfreeze |
| `qm migrate <vmid> <node> [--online] [--with-local-disks]` | `--with-local-disks` block-copies, slow |
| `qm importdisk <vmid> <image> <storage>` | Alias of `qm disk import`; attaches as `unused` — attach + set boot order after |
| `qm destroy <vmid> --purge 1 [--destroy-unreferenced-disks 1]` | Deletes the VM; `--purge` also removes it from backup, replication and HA jobs. Backup first |

## pct (LXC)

| Command | Notes |
|---|---|
| `pct list` | All CTs on node |
| `pct config <vmid>` | Look for `mpN:` lines with a `/host/path` source (bind mounts: no `pct snapshot`), `onboot`, `startup`, `devN` |
| `pct create <vmid> <store>:vztmpl/<tmpl> ...` | See `runbook-create-lxc.md`; `--unprivileged 1` default choice |
| `pct set <vmid> --onboot 1 --startup order=<n>[,up=<s>]` | Start at host boot, in order |
| `pct set <vmid> --dev0 /dev/net/tun` | Device passthrough, e.g. for Tailscale inside the CT; restart the CT after |
| `pct set <vmid> --features nesting=1,keyctl=1` | Replaces the whole `features` value: include the ones already set |
| `pct exec <vmid> -- <cmd>` | No API equivalent — runs as root inside the CT |
| `pct enter <vmid>` | Interactive shell (human use) |
| `pct push <vmid> <src> <dst> [--perms 600]` / `pct pull <vmid> <src> <dst>` | File copy host↔CT without network |
| `pct snapshot <vmid> <name>` | Fails with `snapshot feature is not available` when a bind or device mount point exists |
| `pct listsnapshot <vmid>` / `pct delsnapshot <vmid> <name>` | List; delete once the change it protected is verified |
| `pct reboot <vmid>` | Clean restart (applies `devN` and `lxc.*` changes) |
| `pct mount <vmid>` / `pct unmount` | Inspect CT filesystem while stopped. Unmount before start |
| `pct resize <vmid> rootfs +4G` | Grow only. Shrink = restore from backup. Exits non-zero on failure from 9.3 |
| `pct restore <vmid> <archive> --force 1` | Over an existing vmid: destroys it. 9.3: different guest identity needs `--allow-identity-mismatch 1` |

## pvesm (storage)

| Command | Notes |
|---|---|
| `pvesm status [--content backup]` | All stores: type, total/used, active |
| `pvesm list <store> [--vmid N] [--content backup]` | Volumes; orphan hunt: compare the vmid column with `qm list` + `pct list` |
| `pvesm alloc/free` | Manual volume ops — rarely needed, prefer guest-level commands |
| `pvesm path <volid>` | Resolve volume to filesystem path |

Storage content types matter: a store only accepts what its `content` list
allows (`images`, `rootdir`, `vztmpl`, `backup`, `iso`, `snippets`, `import`).
"storage does not support content type" = fix in Datacenter → Storage.

LVM-thin pools, on the node: `lvs -o lv_name,lv_size,data_percent,metadata_percent <vg>`.

## vzdump

| Command | Notes |
|---|---|
| `vzdump <vmid> --storage <store> --mode snapshot --compress zstd` | Standard one-shot; run detached with `systemd-run` (host-operations.md) |
| `--mode snapshot` | VMs: QEMU live backup, any storage. CTs: every backed-up volume on snapshot-capable storage (ZFS, LVM-thin, btrfs) |
| `--mode suspend` | Kept for compatibility; for VMs snapshot mode is recommended instead |
| `--mode stop` | Shutdown, backup, boot. Most consistent |
| `--notes-template '{{guestname}} pre-<change>'` | Searchable notes; needs `--storage`. Variables `{{cluster}} {{guestname}} {{node}} {{vmid}}`, plus `{{uid}}` on 9.3 (refused by older nodes) |
| `--prune-backups keep-last=3,keep-weekly=2` | Inline retention |
| `--protected 1` | The archive cannot be pruned or removed until unprotected; needs `--storage` |
| `--fleecing enabled=1,storage=<fast-local-store>` | VM backups: buffers writes so a slow backup target slows the guest less |
| `qmrestore <archive> <vmid> [--storage <store>] [--force 1]` | VM restore; see pct restore for the 9.3 identity guard |

Bind and device mount points are never in a CT archive.

## pveam (templates)

```
pveam update                      # refresh index
pveam available --section system  # list downloadable
pveam download <store> <template>
pveam list <store>                # what's already there
```

## pvesh (the API from a shell on the node, as root)

| Command | Notes |
|---|---|
| `pvesh get /nodes/<node>/tasks --source active` | Running tasks (check before `qm unlock`) |
| `pvesh get /nodes/<node>/tasks/<upid>/status` | Poll a task from the shell |
| `pvesh get /cluster/backup` | Scheduled backup jobs, incl. `repeat-missed` |
| `pvesh set /cluster/backup/<id> --repeat-missed 1` | Catch up a run missed while the host was down |
| `pvesh get /cluster/nextid` | Next free vmid |

## pveum (users, tokens, ACLs)

| Command | Notes |
|---|---|
| `pveum user add monitor@pve --comment "read-only monitoring"` | Dedicated user, no password needed for token use |
| `pveum user token add monitor@pve health --privsep 1 [--expire <epoch>] --output-format json` | Secret shown once; `--privsep 1` (default) = the token needs its own ACL |
| `pveum acl modify / --tokens 'monitor@pve!health' --roles PVEAuditor` | Read-only on everything |
| `pveum acl modify / --users monitor@pve --roles PVEAuditor` | Needed instead when the token has `--privsep 0` |

## Known traps

- **Stale locks**: an interrupted backup or migration leaves `lock: backup` in
  the config. Symptom: "can't lock file ... got timeout". Check
  `/nodes/{node}/tasks?source=active` BEFORE `qm unlock` — unlocking a live
  backup corrupts it.
- **Single-node quorum**: a node that was in a cluster and lost its peers
  becomes read-only ("cluster not ready - no quorum"). Escape hatch:
  `pvecm expected 1` (temporary!). Never do this while other nodes might
  still be alive — split-brain.
- **`/etc/pve` is pmxcfs** (RAM-resident, database-backed fuse mount): 128 MiB
  total size limit, no symbolic links, read-only without quorum. Back it up
  with tar, not snapshots.
- **UPID ≠ success**: every async op returns a UPID immediately. Poll
  `/tasks/{upid}/status` until `stopped`, then check `exitstatus == "OK"`.
- **Ballooning + min memory**: VM "using" less RAM than expected — check
  `balloon`/`shares` in config before chasing leaks.
- **`local` vs `local-lvm`**: `local` (dir) holds ISO/templates/backups;
  `local-lvm` (LVM-thin) holds disks. "no space" on one doesn't mean the
  other is full.
- **Thin over-provisioning**: `WARNING: Sum of all thin volume sizes (…)
  exceeds the size of thin pool …` in a backup log means guest volumes can
  outgrow the pool. Watch data and metadata use; snapshots count too.
- **Snapshot with RAM on HA VMs**: vmstate snapshots pin machine state;
  restoring across different CPU models can fail to resume.
- **CT resize is one-way**: `pct resize` grows only; shrinking a rootfs
  means backup + recreate + restore.
- **Batches hide failures**: one `set -e` script with several writes stops at
  the first error and skips the rest without saying so. One write per
  command, then re-read the state.
