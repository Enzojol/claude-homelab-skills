# Guest patterns — snapshots, start order, Tailscale, isolation

Patterns for VMs and LXC containers that come up in a homelab. Every write
here follows the golden rule in SKILL.md. Examples use CT 101; replace with
your vmid.

## 1. Snapshot or backup: pick the safety net that exists

Check before promising a snapshot:

```
pct config 101 | grep -E '^mp[0-9]+: /'
```

A match is a bind mount (or a device mount point): storage Proxmox does not
manage. Then `pct snapshot 101 <name>` fails with:

```
snapshot feature is not available
```

A snapshot that worked last week can fail today because a bind mount was
added since. Use a backup instead:

```
vzdump 101 --mode snapshot --storage <store> --compress zstd --notes-template '{{guestname}} pre-<change>'
```

Bind and device mount points are never in a container archive, so that data
needs its own backup (or a decision that it can be lost). Run long backups
detached (host-operations.md §2).

| Guest | Safety net |
|---|---|
| CT, all volumes on snapshot-capable storage, no bind/device mounts | `pct snapshot` (fast) |
| CT with a bind or device mount point | `vzdump --mode snapshot` + separate backup of the bind-mounted data |
| VM | `qm snapshot`, or `vzdump --mode snapshot` (QEMU live backup, any storage) |

**Snapshot hygiene.** Name snapshots `pre-<change>-<YYYYMMDD>` and give them a
description. Once the change is verified, propose deleting them
(`pct delsnapshot 101 <name>`, a write). On LVM-thin each snapshot is a thin
volume in the same pool as the guests and keeps the blocks that changed
since; a pool that fills stops writes for every guest on it. When a backup
log shows `WARNING: Sum of all thin volume sizes (…) exceeds the size of thin
pool …`, the pool is over-provisioned: check
`lvs -o lv_name,lv_size,data_percent,metadata_percent <vg>` and clear old
snapshots first. `scripts/health-check.sh` lists snapshots older than 14 days.

## 2. One write per command, then look

Do not do this:

```
set -e
pct snapshot 101 pre-change && pct snapshot 102 pre-change
pct set 101 --onboot 1
pct set 102 --onboot 1
```

If the second snapshot fails, the `pct set` lines never run and the only
output is one error line; it is easy to report the whole batch as done. Run
each write on its own, read its result, and re-read the state before the next
one (`pct listsnapshot 101`, `pct config 101`).

## 3. Start at boot, in order

A guest created without `onboot` stays down after a host reboot or a power
cut, and nothing says so until someone needs it.

```
pct config 101 | grep -E '^(onboot|startup)'          # read
pct set 101 --onboot 1 --startup order=1              # write: starts first
pct set 102 --onboot 1 --startup order=2,up=30        # write: then wait 30 s before the next
qm set 103 --onboot 1 --startup order=3               # VMs: same flags with qm
```

`order` sets the start sequence (shutdown runs in reverse); `up` is the delay
in seconds before the next guest starts. Put a guest that others depend on
(DNS, a database, a reverse proxy) first. The setting applies at the next
host boot; no restart is needed. Inside a Docker guest, the containers need a
restart policy too (`unless-stopped` or `always`). Test once with a planned
reboot (host-operations.md §3).

## 4. Tailscale inside an LXC container

Symptom: after the container or the host restarts, Tailscale shows the
container `offline, last seen <days> ago`, while its LAN address still
answers; inside, tailscaled cannot start because there is no `/dev/net/tun`.

Fix (a write, then a container restart):

```
pct set 101 --dev0 /dev/net/tun
pct reboot 101
```

Older setups add two lines to `/etc/pve/lxc/101.conf` instead:

```
lxc.cgroup2.devices.allow: c 10:200 rwm
lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file
```

If you edit the file by hand: when the container has snapshots, the file has
`[snapshot-name]` sections after the main config. The lines must go above
the first line that starts with `[`; appended at the end they land in a
snapshot section and do nothing. Check with `grep` first so you don't add
them twice, and back up `/etc/pve` before editing (`runbook-cluster-config.md`).

Alternative without the device: Tailscale's userspace networking mode.

## 5. An isolated guest without SSH

For a guest that holds sensitive data: unprivileged, no SSH server, reachable
by one peer on one port.

- **Create** with `--unprivileged 1 --onboot 1 --startup order=<n>` and
  `firewall=1` on `net0`. Pick a free address: no answer to `ping`, and
  `ip neigh` on the node shows it `FAILED` or `INCOMPLETE` (or use a DHCP
  reservation).
- **Firewall file** `/etc/pve/firewall/101.fw` (a write):

  ```
  [OPTIONS]
  enable: 1
  policy_in: DROP
  policy_out: ACCEPT

  [RULES]
  IN ACCEPT -source 192.0.2.20 -p tcp -dport 8080
  ```

  Guest rules only apply when the datacenter firewall is enabled
  (`enable: 1` in `/etc/pve/firewall/cluster.fw`; it is off by default).
  Enabling it blocks access to the web UI and SSH from anything outside the
  detected local network, a tailnet address for example. Before enabling it,
  add the addresses you manage from to the `management` IP set, and keep a
  console session open.
- **Administer from the node**: `pct exec 101 -- <cmd>` runs as root inside;
  files go in with `pct push 101 <src> <dst> --perms 600` and out with
  `pct pull`. To pass a secret from one guest to another, go through the node
  (`pct pull` from one, `pct push` into the other, delete the copy on the
  node), never through your workstation.
- **Install software from a signed repository** (key in `/etc/apt/keyrings`,
  a sources entry with `signed-by`) rather than `curl … | bash`. Claude Code's
  permission checks may refuse the piped form; that is not a reason to look
  for another way.

## 6. Least-privilege access for another agent or script

When an automation (a monitoring job, another agent) needs a few things from
a machine, give it a key that can run one fixed program, not a shell.

On the target, in `/root/.ssh/authorized_keys`, one line:

```
restrict,command="/usr/local/sbin/homelab-gate" ssh-ed25519 AAAA... monitor
```

`/usr/local/sbin/homelab-gate` (mode 755, owned by root):

```bash
#!/usr/bin/env bash
set -euo pipefail
case "${SSH_ORIGINAL_COMMAND:-}" in
  status)          uptime; df -h / ;;
  pending-updates) apt list --upgradable 2>/dev/null ;;
  *) echo "denied: ${SSH_ORIGINAL_COMMAND:-<none>}" >&2; exit 1 ;;
esac
```

Test right away: an allowed verb works (`ssh -i key root@<target> status`),
anything else is refused (`ssh -i key root@<target> 'rm -rf /'` prints
`denied: rm -rf /` and exits 1). Pair it with a read-only API token
(host-operations.md §6) for what the API can answer.

The gate is a security boundary: Claude proposes changes to it, the owner
applies them.
