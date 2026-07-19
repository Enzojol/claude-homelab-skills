# Proxmox CLI cheatsheet — the flags that matter

Curated for real use, not a man-page dump. Traps at the bottom.

## qm (QEMU VMs)

| Command | Notes |
|---|---|
| `qm list` | All VMs on this node with status/mem/disk |
| `qm status <vmid> --verbose` | Detailed runtime state incl. balloon, agent |
| `qm start <vmid>` | Fails on lock — check `qm config` first |
| `qm shutdown <vmid> --timeout 120` | ACPI clean shutdown; falls back never — use `stop` after timeout yourself |
| `qm stop <vmid>` | Hard poweroff. Data-loss risk on DB workloads |
| `qm config <vmid> [--current]` | `--current` shows pending changes applied at next boot |
| `qm unlock <vmid>` | Clears stale lock. VERIFY no task actually running first |
| `qm snapshot <vmid> <name> [--vmstate 1]` | `--vmstate` includes RAM = truly consistent |
| `qm rollback <vmid> <snapname>` | DESTROYS current state — confirm + recent backup |
| `qm agent <vmid> ping` | Tests qemu-guest-agent — needed for IP report, fsfreeze |
| `qm migrate <vmid> <node> [--online] [--with-local-disks]` | `--with-local-disks` block-copies, slow |
| `qm importdisk <vmid> <image> <storage>` | Import qcow2/raw/vmdk; attaches as `unused` — attach + set boot order after |

## pct (LXC)

| Command | Notes |
|---|---|
| `pct list` | All CTs on node |
| `pct create <vmid> <store>:vztmpl/<tmpl> ...` | See SKILL.md pattern; `--unprivileged 1` default choice |
| `pct exec <vmid> -- <cmd>` | No API equivalent — SSH-only path |
| `pct enter <vmid>` | Interactive shell (human use) |
| `pct push/pull <vmid> <src> <dst>` | File copy host↔CT without network |
| `pct mount <vmid>` / `pct unmount` | Inspect CT filesystem while stopped. Unmount before start |
| `pct resize <vmid> rootfs +4G` | Grow only. Shrink = restore from backup |
| `pct restore <vmid> <archive>` | Over existing vmid destroys it |

## pvesm (storage)

| Command | Notes |
|---|---|
| `pvesm status` | All stores: type, total/used, active |
| `pvesm list <store> [--vmid N]` | Volumes; orphan hunt: compare vmid column to `qm list`+`pct list` |
| `pvesm alloc/free` | Manual volume ops — rarely needed, prefer guest-level commands |
| `pvesm path <volid>` | Resolve volume to filesystem path |

Storage content types matter: a store only accepts what its `content` list
allows (`images`, `rootdir`, `vztmpl`, `backup`, `iso`, `snippets`).
"storage does not support content type" = fix in Datacenter → Storage.

## vzdump

| Command | Notes |
|---|---|
| `vzdump <vmid> --storage <store> --mode snapshot --compress zstd` | Standard one-shot |
| `--mode snapshot` | Minimal downtime; needs snapshot-capable storage (ZFS, LVM-thin, qcow2) |
| `--mode suspend` | Pause during backup — consistent, downtime |
| `--mode stop` | Shutdown, backup, boot. Most consistent |
| `--notes-template '{{guestname}} {{node}}'` | Searchable backup notes |
| `--prune-backups keep-last=3,keep-weekly=2` | Inline retention |
| `qmrestore <archive> <vmid> [--storage <store>]` | VM restore |
| `pct restore <vmid> <archive>` | CT restore |

## pveam (templates)

```
pveam update                      # refresh index
pveam available --section system  # list downloadable
pveam download <store> <template>
pveam list <store>                # what's already there
```

## Known traps

- **Stale locks**: interrupted backup/migration leaves `lock: backup` in
  config. Symptom: "can't lock file ... got timeout". Check
  `/nodes/{node}/tasks?running=1` BEFORE `qm unlock` — unlocking a live
  backup corrupts it.
- **Single-node quorum**: a node that was in a cluster and lost its peers
  becomes read-only ("cluster not ready - no quorum"). Escape hatch:
  `pvecm expected 1` (temporary!). Never do this while other nodes might
  still be alive — split-brain.
- **`/etc/pve` is pmxcfs** (fuse, DB-backed): no hardlinks, 1 MiB file
  limit, vanishes without quorum. Back it up with tar, not snapshots.
- **UPID ≠ success**: every async op returns a UPID immediately. Poll
  `/tasks/{upid}/status` until `stopped`, then check `exitstatus == "OK"`.
- **Ballooning + min memory**: VM "using" less RAM than expected — check
  `balloon`/`shares` in config before chasing leaks.
- **`local` vs `local-lvm`**: `local` (dir) holds ISO/templates/backups;
  `local-lvm` (LVM-thin) holds disks. "no space" on one doesn't mean the
  other is full.
- **Snapshot with RAM on HA VMs**: vmstate snapshots pin machine state;
  restoring across different CPU models can fail to resume.
- **CT resize is one-way**: `pct resize` grows only; shrinking a rootfs
  means backup + recreate + restore.
