# Runbook: cluster config changes

Part of proxmox-ops. Any write named here follows the golden rule in SKILL.md (safety net, exact command shown, explicit yes, one write per command).

Before ANY change under `/etc/pve` (storage.cfg, corosync, firewall,
guest configs): `tar czf /root/pve-backup-$(date +%F-%H%M).tar.gz /etc/pve`
over SSH. `/etc/pve` is the pmxcfs fuse mount; guest snapshots don't cover
it. Single-node "cluster": no quorum issues; in a real cluster, never edit
corosync.conf without understanding quorum — see `cli-cheatsheet.md`.
