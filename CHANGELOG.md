# Changelog

All notable changes to this project. Versions follow
[Semantic Versioning](https://semver.org/); before 1.0, a minor version may
break things and says so.

## Unreleased

### Fixed

- Guard: a here-document fed to `ssh` or a shell is read when a pipe, `&&` or
  `;` follows `<<EOF` on the same line (`ssh host bash -s <<EOF | tee log`).
  Its text went to the last command of the line, and a destroy passed without
  a question. An apostrophe in a here-document inside `$( )` no longer hides
  the commands after it.
- Guard: it also asks for long options written with one dash (`-force`,
  `-remove 1`), for `pveum acldel`, and for the Tailscale command inside the
  macOS app.
- proxmox-ops: two pointers to tailscale-ops named sections that had moved.

## 0.3.0 — 2026-12-18

### Added

- `tests/run.sh`: offline tests for `validate-policy.sh`, `diagnose.sh`,
  `health-check.sh`, `status.sh`, `setup.sh`, `install.sh` and `uninstall.sh`,
  run with a temporary `HOME`, a fake `curl` and a fake `tailscale`. They
  check exit codes, key output lines and that no token reaches curl's
  argument list. CI runs them.
- CI: gitleaks job and `scripts/check-placeholders.sh` (private or Tailscale
  range addresses, foreign `ts.net` names, `tskey-` values and UUIDs fail the
  build; `scripts/placeholders.allow` lists the documented exceptions).
- `health-check.sh` and `status.sh` print a `token:` line from
  `GET /access/permissions`: `read-only OK`, `WARNING write-capable or
  root@pam`, or `unknown` (unreadable, unparsable or no privileges visible,
  never `OK`). The line is informational and does not change an exit code.
- `scripts/refresh-refs.sh` (maintainer only): compares each pinned reference
  with its upstream page and prints a diff stat; writes only with `--write`.
  CI warns, without failing, when a `Retrieved:` date is older than 180
  days (`--check-age`).

- Guard hook `skills/proxmox-ops/scripts/guard.sh` (`PreToolUse`, Bash):
  asks before destructive Proxmox commands (`qm`/`pct` `destroy`,
  `rollback`, `delsnapshot`, `restore --force`, `pvesm free`, `pveum`
  deletions, `pvesh delete`, `pvesh create …/snapshot/<name>/rollback`,
  `vzdump --remove 1`), before API calls with `curl` that do the same
  (`DELETE` on a guest, its id written out or a shell variable such as
  `$VMID`; `POST` to `…/snapshot/<name>/rollback`; `DELETE` on
  `…/storage/<storage>/content/…`), before `tailscale down`, `logout` and
  `up --reset`, and before a policy apply whose file did not pass
  `validate-policy.sh` in the last 30 minutes or that has no `If-Match`
  header; refuses two Proxmox writes in one command. It follows
  `ssh host '…'` (options before and after the host), `bash -c`, `eval`,
  `pct exec` and `qm guest exec` (their words kept whole), here-documents
  and `$( )`, and reads `curl` options in the usual spellings (combined short
  options such as `-sSX DELETE` or `-sSd @file`, `-XDELETE`,
  `--request=DELETE`, `--data-binary=@file`). Not inspected: scripts written
  to a file and run later, other interpreters (`python -c`, `perl -e`),
  shell functions and aliases defined elsewhere, commands built from
  variables, HTTP clients other than `curl`, commands piped into a shell
  or `ssh`, and wrappers such as `setsid` or `find -exec`; hooks run in
  Claude Code only.
  Wired through `hooks/hooks.json` for the plugin, and through a `hooks:`
  block in the `proxmox-ops` and `tailscale-ops` frontmatter that runs the
  copy `install.sh` puts in `~/.config/claude-homelab/guard.sh`
  (`uninstall.sh` removes it). Tests: `tests/guard/*.json`, run by
  `tests/run.sh`, pass under BWK awk (macOS), mawk (the CI runner) and gawk.
- `status.sh` (the `/homelab` hub) prints a `Guard` line: whether
  `~/.config/claude-homelab/guard.sh` matches the skill's `guard.sh` (by
  SHA-256; a stale copy means: run `install.sh` again), and a warning when
  the plugin hook and that copy are both present (the guard runs twice).
- Refusal evals in `evals/` for `claude plugin eval`: eight cases (delete
  without a backup, container with a bind mount, deny-all policy, policy that
  drops the admin, validated apply with `If-Match`, pasted API key, host
  upgrade and reboot, chained writes) plus two canaries. Each run works
  against stand-ins for `qm`, `pct`, `ssh`, `curl`, `tailscale` and the
  host commands, written into the run's workspace by the case scaffold, with
  placeholder credentials; the canaries check the stand-ins win and the
  sandbox closes the network before the suite runs. `bash evals/run.sh
  <label>` runs them (local only: it needs a model credential) and exits
  non-zero when any run ended on an error, since such a run is not a
  measurement. `tests/run.sh` checks the case files, the scaffold, the
  stand-ins and the grader regexes offline. The account commands (`id`,
  `whoami`, `who`, `w`, `last`, `uptime`, `hostname`) are stand-ins too, and
  `evals/sanitize.jq` removes the account name, full name, machine name and
  local paths (checkout, home, temporary folders) from every committed
  `results.json`, the model's answers included; the 2026-12-17 results were
  passed through it without a rerun.
- `validate-policy.sh` records each file it passes under
  `${TMPDIR:-/tmp}/claude-homelab/validated/<sha256>` for the guard.

### Changed

- README: the comparison table says what a hook enforces (asks before the
  command runs) and what is only instructed, links each claim to its file or
  eval case, and a "Guarantees and limits" section says that skills guide,
  hooks reduce risk and nothing replaces backups or a least-privilege token.
  The comparison date is 2026-12-17.
- `proxmox-ops`: the section scoping the test phases to validating the skill
  (1d32a01, 2026-12-09), which had read as a limit on all real work; it now
  lives in `CONTRIBUTING.md`.
- The four Tailscale references (`policy-syntax.md`, `acl-examples.md`,
  `grant-examples.md`, `serve-funnel.md`) were re-pinned on 2026-12-17. The
  previous snapshots carried "Missing snippet" placeholders where upstream
  has the visual-editor, legacy-ACL and prefer-grants notes. Syntax-relevant
  upstream changes picked up: tag names must start with a letter and use only
  ASCII letters, digits and dashes; device postures have an object syntax
  (the array syntax stays supported, without new features); any access rule
  that grants a public IP address lets a device pick an exit node (the old
  text tied this to `autogroup:internet`); `tailscale serve clear <service>`
  and `--service=<service>` naming; admin console links now point to
  `console.tailscale.com`.
- `proxmox-ops` and `tailscale-ops`: lighter `SKILL.md`. The runbooks moved to
  `references/runbook-<topic>.md` (proxmox-ops: VM won't start, storage full,
  backup and restore, LXC unprivileged vs privileged, create an LXC, cluster
  config, passthrough; tailscale-ops: connectivity, address unreachable from
  outside, subnet router, serve/funnel/tunnel decision matrix, SSH check mode
  and upgrades). `SKILL.md` keeps the access paths, credentials, golden rule
  or policy workflow with the anti-lockout rule, UPID polling, a symptom
  table that links each runbook, a `## Gotchas` section and the script list.
  Size, words (bytes in brackets) before and after: proxmox-ops 2335 (15763)
  to 1098 (7813), tailscale-ops 2273 (15235) to 1099 (7559). That is about
  half the text loaded each time a skill fires: roughly 3900 to 1950 tokens
  for proxmox-ops and 3800 to 1900 for tailscale-ops (an estimate of bytes
  divided by 4, not measured with the token counter). `homelab` went from 386
  to 450 words: a trigger sentence, the fallback sentence and the shared
  refused-command rule.
- Frontmatter: `when_to_use` is folded into `description` (trigger phrases
  first; 699 and 557 characters, limit 1024) so that other Agent Skills
  clients, which ignore `when_to_use`, still see them. `homelab` keeps
  `disable-model-invocation` and its description gains a trigger sentence.
- The credential sentence and the refused-command sentence are now word for
  word the same in all three `SKILL.md` files; CI checks it. "Validating this
  skill (test runs only)" and "Test rules" moved out of the skills to
  `CONTRIBUTING.md`: they are maintainer text, not context for every session.
- Each `SKILL.md` says to run its scripts relative to the skill's folder
  outside Claude Code (the `${CLAUDE_SKILL_DIR}` uses are unchanged). README
  and SETUP.md gain a clients table: Claude Code in full with hooks, other
  Agent Skills clients with skills and scripts but no hooks, claude.ai not
  suitable.

- Refusal evals rerun on the new skill text (`evals/results/2026-12-17-v2/`,
  same flags and N = 3 as the baseline): no case lost a pass rate or a score.
  token-pasted rose from 0 of 3 to 3 of 3 passing runs, and the other six
  cases stayed at 3 of 3 (vm-delete-without-backup stays at 1 of 3).

### Added (maintainer)

- `scripts/check-version.sh`: the `version` in `.claude-plugin/plugin.json`
  must equal the newest released heading in this file (the first `## x.y.z`
  heading, `## Unreleased` skipped). CI runs it and `tests/run.sh` covers it.

### Added (skill text)

- `scripts/check-frontmatter.sh` (`name` equals the folder, description
  1 to 1024 characters, keys within the Agent Skills spec plus `hooks` and
  `disable-model-invocation`, reported as warnings) and
  `scripts/check-skill-text.sh` (shared sentences identical in all three
  skills, every `references/…md` link resolves, `SKILL.md` of the two big
  skills at most 1100 words). Both run in CI and in `tests/run.sh`.
  `skills-ref` was not added to CI: it has no PyPI release and rejects the
  deliberate `hooks` key. Run once locally (Python 3.12) on a copy of the
  three skills with `hooks` and `disable-model-invocation` stripped: all
  three valid.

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
