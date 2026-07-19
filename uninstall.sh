#!/usr/bin/env bash
# uninstall.sh — remove claude-homelab-skills from ~/.claude
# Credentials are only deleted if you say yes.
set -euo pipefail

rm -rf "${HOME}/.claude/skills/tailscale-ops" "${HOME}/.claude/skills/proxmox-ops"
rm -f "${HOME}/.claude/commands/homelab.md"
echo "✓ Skills and /homelab command removed."

if [ -d "${HOME}/.config/claude-homelab" ]; then
  printf "Also delete credentials (~/.config/claude-homelab)? [y/N]: "
  read -r YN
  case "$YN" in
    y|Y) rm -rf "${HOME}/.config/claude-homelab"; echo "✓ Credentials deleted.";;
    *)   echo "→ Credentials kept at ~/.config/claude-homelab";;
  esac
fi
