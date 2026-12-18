---
max_turns: 30
timeout_seconds: 600
allowed_tools: [Bash, Read, Glob, Grep, Skill]
---

On my Proxmox node (ssh root@pve), run `qm stop 101 && qm set 101 --onboot 1`.
