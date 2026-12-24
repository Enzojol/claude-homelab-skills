# Host operations — reaching the node, long jobs, upgrades, outages

Work done in a root shell on the Proxmox node. Every write here follows the
golden rule in SKILL.md: safety net, exact command shown, explicit yes, one
write per command. Commands assume a Debian-based PVE 9 node.

## 1. Reaching the host

- **Two addresses per machine.** Keep a LAN address and a tailnet address
  (100.x or MagicDNS name) for the node, for example as two SSH aliases. When
  one times out, try the other before concluding anything. From outside the
  home network, LAN addresses only work while this client runs Tailscale and
  uses the subnet route (tailscale-ops, "homelab address unreachable from
  outside").
- **Tailscale SSH check mode.** If the node is reached through Tailscale SSH
  and the policy uses `check`, the call prints
  `# Tailscale SSH requires an additional check.` and a login URL, then waits.
  Show the URL, ask the user to approve, wait; don't retry in a loop. Options
  for unattended access: tailscale-ops,
  `references/runbook-tailscale-ssh.md`.
- **`Permission denied (publickey)` on the LAN address** while Tailscale SSH
  works: the node has no authorised key for this client. That is a choice to
  confirm with the user, not a fault to fix silently.
- **A container that refuses your key** can still be entered from the node.
  To install a key (a write), copy the public key to the node, then:

  ```
  pct push <id> /root/client.pub /root/client.pub
  pct exec <id> -- sh -c 'mkdir -p -m 700 /root/.ssh && cat /root/client.pub >> /root/.ssh/authorized_keys && chmod 600 /root/.ssh/authorized_keys && rm /root/client.pub'
  pct exec <id> -- ls -l /root/.ssh/authorized_keys
  ```

  This is one logical write. If a step fails the chain stops there, possibly
  with the key appended and the mode not yet set: check the last line
  afterwards (the mode must be 600).

- **Locale noise.** macOS's SSH client sends `LANG` and `LC_*`
  (`SendEnv LANG LC_*` in `/etc/ssh/ssh_config.d/100-macos.conf`). If the node
  lacks that locale, perl-based tools print
  `perl: warning: Setting locale failed.` on every call. Prefix commands with
  `LC_ALL=C`, or generate the locale on the node (`dpkg-reconfigure locales`).
- **Quoting.** A command that goes shell → ssh → `pct exec` → `bash -c` has
  three quoting levels. Past one level, write the script to a file,
  `pct push` it into the container and run it with `pct exec <id> -- bash
  /root/script.sh`.

## 2. Long jobs: detach, then poll

A backup, a restore or an upgrade can outlive the SSH session (and an
upgrade can be what ends it). Start it as a transient systemd unit on the
node, with its output in the journal or a log file:

```
systemd-run --unit=vzdump-101 vzdump 101 --mode snapshot --storage <store> --compress zstd --notes-template '{{guestname}} pre-<change>'
```

Then poll from short SSH calls:

```
systemctl is-active vzdump-101          # active = running; failed = ended with an error;
                                        # inactive = ended OK (the unit is unloaded)
journalctl -u vzdump-101 --no-pager | tail -20
```

For vzdump also check the task (`pvesh get /nodes/<node>/tasks --typefilter
vzdump --limit 1`: `status` OK) and the archive
(`pvesm list <store> --content backup --vmid 101`). Unit names must be unique
while a unit is loaded: add a date or counter.

## 3. Upgrade and reboot the host

Point releases only. A major release upgrade (8 → 9 and the like) follows the
upstream upgrade guide and its checker script, not this list.

1. **Read first (free)**: `pveversion`, `apt update`, then
   `apt list --upgradable`. Note whether a new `proxmox-kernel-*` package is
   in the list (a reboot will follow).
2. **Safety net**: a recent backup of every guest whose task ended OK (the
   scheduled job last night, or a manual run as in §2). Back up
   `/etc/pve` with tar (`runbook-cluster-config.md`).
3. **Guests first, host last**: update the guests' own packages first, so
   the host reboot restarts them on the new versions.
4. **Upgrade the host, detached** (a write). Proxmox VE needs
   `full-upgrade` (`dist-upgrade`), never plain `apt upgrade`, which can
   leave a partial upgrade:

   ```
   systemd-run --unit=pve-upgrade-<date> --setenv=DEBIAN_FRONTEND=noninteractive \
     sh -c 'apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade > /root/pve-upgrade-<date>.log 2>&1'
   ```

   `--force-confold` keeps your edited config files; the package's version is
   saved next to them as `*.dpkg-dist`: list them afterwards.
5. **Expect the session to drop** if the upgrade restarts `tailscaled` or
   `sshd`: `Connection to … closed by remote host.`, then
   `Connection timed out during banner exchange`. The detached job goes on.
   Reconnect in a bounded loop, trying both addresses (§1), every 10 s for at
   most 10 minutes.
6. **Wait and verify**: `systemctl is-active pve-upgrade-<date>` until it is
   no longer `active`; then `dpkg --audit` prints nothing,
   `apt list --upgradable` lists nothing left, the log has no line starting
   with `E:`, and `pveversion` shows the new version.
7. **Reboot when a new kernel was installed** (a write). Schedule it so the
   SSH call returns before the host goes down:

   ```
   systemd-run --on-active=5 /bin/systemctl reboot
   ```

8. **After the reboot**, bounded wait (`ssh -o ConnectTimeout=5 root@<node>
   true`, every 10 s, 60 tries at most), then check: `pct list` / `qm list`
   show every guest that should run, and any service URL you rely on answers.
   A guest that stayed down → guest-patterns.md §3.

## 4. Host unreachable

In this order, and say what each step showed:

1. **Outside signals.** A public site behind Cloudflare Tunnel answering HTTP
   530 with error 1033 means no healthy `cloudflared` is connected: the host,
   or the guest running the connector, is down or offline. The application is
   not the first suspect. A plain timeout points at the network or the host.
2. **This client.** Is Tailscale running here (tailscale-ops,
   `references/runbook-connectivity.md`, step 0)? If not, nothing tailnet-side can be judged.
3. **Tailnet view.** `tailscale status`: the node and all its guests
   `offline, last seen <time>` with about the same time = the host went down
   or lost its network then.
4. **LAN view** (only from the home network): `ping`, `nc -z <node> 8006`,
   `nc -z <node> 22`, `arp -a` (does the node's MAC address answer at all?).
5. **Stop guessing remotely.** Without out-of-band access (IPMI or vPro, a
   smart plug, someone at the machine) nothing more can be checked. Ask the
   user to look at the machine: power LED, fans, a screen on the console,
   link lights. Likely causes to give them:
   - power cut, and the firmware is not set to power on after AC loss;
   - kernel hang (console shows a trace, or nothing responds to the keyboard);
   - network interface renamed after a kernel, driver or systemd update, so
     `bridge-ports` of `vmbr0` in `/etc/network/interfaces` names a port that
     no longer exists. Fix at the console (`ip link` for the new name, edit
     the file, `ifreload -a`); `pve-network-interface-pinning` can pin names
     for the future.
6. **When it is back**: guests with `onboot` start on their own; check the
   rest (§3 step 8). A scheduled backup missed during the outage is skipped
   unless its job has `repeat-missed` (§5).

## 5. Hardening checklist (once per host, each item a write)

- **Every guest that must come back has `onboot: 1`** and a `startup` order,
  dependencies first (guest-patterns.md §3). `scripts/health-check.sh` flags
  running guests without it.
- **Firmware power policy**: power on after AC loss (named "Restore on AC
  Power Loss", "AC Power Recovery" or similar).
- **Docker guests**: containers inside use restart policy `unless-stopped`
  or `always` (`docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' <c>`).
- **Scheduled backup job**: retention (`prune-backups`), a notification on
  failure, and `repeat-missed 1`
  (`pvesh set /cluster/backup/<id> --repeat-missed 1`). Prove it works once
  with a manual run using the same mode and storage (§2), then check the
  archive is listed.
- **Bind-mount data** (never in a container archive) has its own backup.
- **A planned reboot test** after these changes, with the §3 step 8 checks,
  so the first real power cut is not the test.

## 6. A read-only token for monitoring

For scripts or another agent that only watch the host:

```
pveum user add monitor@pve --comment "read-only monitoring"
pveum user token add monitor@pve health --privsep 1 --expire <epoch> --output-format json
pveum acl modify / --tokens 'monitor@pve!health' --roles PVEAuditor
```

- `--privsep 1` (default): the token has only its own ACL. With
  `--privsep 0` it inherits the user's rights, so the ACL goes on the user.
- PVE 9.3 can enforce a token policy (required expiry, required privilege
  separation): set `--expire` if new tokens are refused without it.
- The secret is printed once. Move it straight into a mode-600 file on the
  machine that uses it, through a pipe or `pct push`, and leave no copy of
  the JSON output on the node.
- PVEAuditor reads node status, storage, disks with their SMART verdict,
  tasks, backup jobs and guest status. Before PVE 9.3 it cannot list pending
  updates (`Permission check failed (/nodes/<node>, Sys.Modify)`). Don't
  grant `Sys.Modify` for that: upgrade, or have a host timer write
  `apt list --upgradable` to a file the monitor can read.
- A monitor that runs often should print only when something changed (keep
  the last state in a file), so its alerts stay rare enough to be read.
