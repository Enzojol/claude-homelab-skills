# Changelog

All notable changes to this project. Versions follow
[Semantic Versioning](https://semver.org/); before 1.0, a minor version may
break things and says so.

## 0.2.0 — 2026-12-09

### Upgrade note (plugin users)

The plugin is now `homelab-ops` and its marketplace `enzojol-homelab`: the
validator refuses third-party plugin names that start with `claude-`.
Reinstall once:

```
/plugin uninstall claude-homelab-skills@claude-homelab-skills
/plugin marketplace remove claude-homelab-skills
/plugin marketplace add Enzojol/claude-homelab-skills
/plugin install homelab-ops@enzojol-homelab
```

Then restart Claude Code. Your credentials in
`~/.config/claude-homelab/credentials.env` are kept. `install.sh` users:
re-run `install.sh`.

### Changed

- Plugin renamed to `homelab-ops`, marketplace to `enzojol-homelab`. The
  GitHub repository keeps its name.
- `/homelab` is now a skill (`skills/homelab/`) instead of a command file. It
  runs `scripts/status.sh` and no longer reads the credentials file into the
  conversation.
- `proxmox-ops` treats a root shell on the node as a first-class path next to
  the API, under the same golden rule, which now also covers `pct set`/`qm
  set`, `/etc/pve` edits, host upgrades and reboots, `pveum` and backup jobs;
  adds one write per command, detached long jobs, snapshot naming and
  cleanup, and stopping when Claude Code's permission checks refuse a command.
- `proxmox-ops`: the two test phases (read-only first, then writes on a
  designated test guest only) now say they apply when validating the skill
  itself; day-to-day work follows the golden rule. The old heading read as
  a limit on every real cluster.
- Skill descriptions name the situations people actually type ("update the
  server", "the homelab is unreachable", "container offline in Tailscale").
- `health-check.sh` now also checks thin-pool over-provisioning and
  metadata, SMART verdicts, pending updates, running guests without
  `onboot`, snapshots older than 14 days, backup jobs without
  `repeat-missed`, and the age of the last backup task. Exit codes: 0
  nothing flagged, 1 API unreachable, 2 lines flagged.
- `diagnose.sh` exits 1 when it lists a problem.
- `version` is set only in `plugin.json`.

### Added

- `proxmox-ops/references/host-operations.md`: reaching the host, detached
  long jobs, host upgrade and reboot, host unreachable, hardening checklist,
  a read-only monitoring token.
- `proxmox-ops/references/guest-patterns.md`: snapshot vs bind mounts, one
  write per step, start at boot, Tailscale inside an LXC container, an
  isolated guest without SSH, least-privilege access for another agent.
- `tailscale-ops`: "is Tailscale running on this client" step (with the
  macOS app's CLI path), homelab address unreachable from outside,
  Tailscale SSH check mode for agents, upgrades over Tailscale, Tailscale
  inside containers, `sshTests` in the anti-lockout rule.
- CI: `bash -n`, shellcheck and manifest checks on push and pull request;
  Dependabot for GitHub Actions.

### Fixed

- `diagnose.sh` judged `tailscale ping` on its last three lines, so a path
  that went direct after a few DERP replies was reported as relayed; peer
  relays were reported as direct; a relayed or failed ping was not counted
  and the script ended with "No network-level issues found". It now also
  finds the CLI inside the macOS app and reports a stopped client.
- `validate-policy.sh` reported real validation failures (HTTP 400 with
  `message` and `data`) as "Unexpected HTTP 400"; it now prints each failing
  test. It used a predictable temp file in `/tmp`.
- Paths to `setup.sh` were hard-coded to `~/.claude/skills/…`, which does not
  exist after a plugin install.
- Tokens were passed in curl's argument list (visible in `ps`); they now go
  through stdin. Every curl call has a timeout. `credentials.env` values are
  shell-quoted.
- `health-check.sh` queried storage twice per node, repeated shared storages
  per node and could divide by zero on an empty storage.
- Proxmox facts: `qm shutdown` has `--forceStop`; vzdump snapshot mode needs
  snapshot-capable storage for containers only; the running-task filter is
  `?source=active` (there is no `running` parameter); pmxcfs limits are
  128 MiB in total and no symbolic links; PVE 9.3 restore identity guard,
  token policy and pending-updates permission.
- Tailscale facts: API access tokens have no scopes; validation errors come
  back as a 4xx with `message` and `data`; subnet router forwarding also needs
  `net.ipv6.conf.all.forwarding`; serve and funnel reference re-pinned
  (serving files, directories or Unix sockets needs root).
- README comparison: the `0oAstro/tailscale-skill` repository no longer
  exists; the official `tailscale/tailscale-skill` is listed instead.
- SKILL.md frontmatter: `author` moved under `metadata`.
- Shellcheck cleanup in the Proxmox and Tailscale scripts (unused counter,
  `source` directive) and a pure-bash indent in `diagnose.sh` (both committed
  after the v0.1.0 tag).

## 0.1.0 — 2026-07-19

First public release: `tailscale-ops` (policy validation before apply,
anti-lockout, connectivity and subnet router runbooks, serve/funnel/Cloudflare
decision matrix, pinned upstream docs) and `proxmox-ops` (golden rule for
writes, UPID polling, VM, storage, backup and LXC runbooks, CLI cheatsheet),
with `install.sh`, the `/homelab` hub and a guided `setup.sh`.
