# Runbook: Tailscale SSH check mode, and upgrades over Tailscale

Part of tailscale-ops. Reads are free. A policy change follows the policy workflow and the anti-lockout rule in SKILL.md.

The default policy allows Tailscale SSH to your own devices in **check
mode**. A call then prints:

```
# Tailscale SSH requires an additional check.
# To authenticate, visit: https://login.tailscale.com/a/<id>
```

and waits; `BatchMode=yes` does not turn this into an error. Once the user
approves in a browser it prints `# Authentication checked with Tailscale
SSH.` and the command continues; later connections skip the check until the
check period ends (12 h by default).

- Show the URL to the user, ask them to approve, and wait. Do not retry in
  a loop or treat the wait as a failure.
- For unattended access the choices are the user's: change that `ssh` rule
  from `check` to `accept` for chosen devices (a policy change: the
  policy workflow in SKILL.md), change `checkPeriod` (the pinned syntax reference marks
  it as a paid-plan setting), or use a regular SSH key on the host, possibly
  restricted to one command (proxmox-ops `references/guest-patterns.md`,
  §6).

## Upgrades over Tailscale

Upgrading the `tailscale` package, or anything that restarts `tailscaled`,
drops every session carried over Tailscale, Tailscale SSH included. Run such
upgrades detached on the target (`systemd-run`, output to a log), expect the
disconnect, reconnect in a bounded loop and check the result. Procedure:
proxmox-ops `references/host-operations.md`, §3 (upgrade and reboot).
