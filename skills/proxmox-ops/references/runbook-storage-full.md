# Runbook: storage full

Part of proxmox-ops. Any write named here follows the golden rule in SKILL.md (safety net, exact command shown, explicit yes, one write per command).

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
   may add up to more than the pool (the `Sum of all thin volume sizes` warning in a backup log): fine until
   the blocks are really written. Act before data or metadata use reaches
   80–90 %: a full pool makes writes fail for every guest on it. Old snapshots
   are thin volumes in the same pool: they go first.
7. Deleting any of it is a write → golden rule. Propose a deletion list with
   sizes and let the user pick.
