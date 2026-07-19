#!/usr/bin/env bash
# install.sh — install claude-homelab-skills into ~/.claude
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/Enzojol/claude-homelab-skills/main/install.sh | bash
#   or from a clone: bash install.sh
set -euo pipefail

REPO_RAW="https://raw.githubusercontent.com/Enzojol/claude-homelab-skills/main"
SKILLS_DIR="${HOME}/.claude/skills"
CMDS_DIR="${HOME}/.claude/commands"
CONF_DIR="${HOME}/.config/claude-homelab"

mkdir -p "$SKILLS_DIR" "$CMDS_DIR" "$CONF_DIR"

# Detect: running from a checkout (script's dir contains skills/) or via curl|bash
SRC=""
if [ -n "${BASH_SOURCE:-}" ] && [ -f "${BASH_SOURCE[0]:-}" ]; then
  CAND="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  [ -d "${CAND}/skills/tailscale-ops" ] && SRC="$CAND"
fi

if [ -n "$SRC" ]; then
  # Local install from checkout
  cp -R "${SRC}/skills/tailscale-ops" "$SKILLS_DIR/"
  cp -R "${SRC}/skills/proxmox-ops" "$SKILLS_DIR/"
  cp "${SRC}/.claude/commands/homelab.md" "$CMDS_DIR/"
  cp "${SRC}/scripts/setup.sh" "${CONF_DIR}/setup.sh"
else
  # Remote install: shallow-clone to temp (curl-per-file is fragile)
  command -v git >/dev/null 2>&1 || { echo "✗ git required for remote install."; exit 1; }
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' EXIT
  git clone --depth 1 --quiet "https://github.com/Enzojol/claude-homelab-skills.git" "$TMP"
  cp -R "${TMP}/skills/tailscale-ops" "$SKILLS_DIR/"
  cp -R "${TMP}/skills/proxmox-ops" "$SKILLS_DIR/"
  cp "${TMP}/.claude/commands/homelab.md" "$CMDS_DIR/"
  cp "${TMP}/scripts/setup.sh" "${CONF_DIR}/setup.sh"
fi

chmod +x "${SKILLS_DIR}/tailscale-ops/scripts/"*.sh \
         "${SKILLS_DIR}/proxmox-ops/scripts/"*.sh \
         "${CONF_DIR}/setup.sh"

echo "✓ Skills installed: tailscale-ops, proxmox-ops"
echo "✓ Command installed: /homelab"
echo "→ Next: open Claude Code and type /homelab"
