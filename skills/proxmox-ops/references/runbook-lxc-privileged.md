# Runbook: LXC unprivileged vs privileged

Part of proxmox-ops. Any write named here follows the golden rule in SKILL.md (safety net, exact command shown, explicit yes, one write per command).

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
- **Tailscale inside LXC**: needs `/dev/net/tun` (guest-patterns.md §4).
- Privileged only when a device or kernel feature really requires it — say
  why when recommending it.
