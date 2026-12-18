# Runbook: VM won't start

Part of proxmox-ops. Any write named here follows the golden rule in SKILL.md (safety net, exact command shown, explicit yes, one write per command).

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
