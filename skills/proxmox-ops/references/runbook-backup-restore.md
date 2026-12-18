# Runbook: backup and restore (vzdump)

Part of proxmox-ops. Any write named here follows the golden rule in SKILL.md (safety net, exact command shown, explicit yes, one write per command).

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
