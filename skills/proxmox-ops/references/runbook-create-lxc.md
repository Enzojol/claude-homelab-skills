# Runbook: create an LXC from a template

Part of proxmox-ops. Any write named here follows the golden rule in SKILL.md (safety net, exact command shown, explicit yes, one write per command).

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
4. Before calling it done: `onboot` and `startup` set (guest-patterns.md §3);
   `/dev/net/tun` if it will run Tailscale (guest-patterns.md §4); firewall file if it should
   only accept a few peers (guest-patterns.md §5).
