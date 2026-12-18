#!/usr/bin/env bash
# uninstall.sh — remove the homelab-ops skills installed by install.sh.
# Credentials are only deleted if you say yes.
# Plugin installs are removed from Claude Code instead: /plugin uninstall homelab-ops@enzojol-homelab
set -euo pipefail

rm -rf "${HOME}/.claude/skills/tailscale-ops" "${HOME}/.claude/skills/proxmox-ops" "${HOME}/.claude/skills/homelab"
# v0.1.x command file
if [ -f "${HOME}/.claude/commands/homelab.md" ] && grep -q 'Homelab skills hub' "${HOME}/.claude/commands/homelab.md"; then
  rm -f "${HOME}/.claude/commands/homelab.md"
fi
# The guard hook copy belongs to the skills, not to the credentials.
rm -f "${HOME}/.config/claude-homelab/guard.sh"
echo "✓ Skills tailscale-ops, proxmox-ops and homelab removed."

if [ -d "${HOME}/.config/claude-homelab" ]; then
  printf "Also delete credentials (~/.config/claude-homelab)? [y/N]: "
  read -r YN
  case "$YN" in
    y|Y) rm -rf "${HOME}/.config/claude-homelab"; echo "✓ Credentials deleted." ;;
    *)   echo "→ Credentials kept at ~/.config/claude-homelab" ;;
  esac
fi
