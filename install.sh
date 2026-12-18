#!/usr/bin/env bash
# install.sh — install the homelab-ops skills into ~/.claude
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/Enzojol/claude-homelab-skills/main/install.sh | bash
#   or from a clone: bash install.sh
# Use this OR the plugin install, not both.
set -euo pipefail

SKILLS_DIR="${HOME}/.claude/skills"
CMDS_DIR="${HOME}/.claude/commands"
CONF_DIR="${HOME}/.config/claude-homelab"
SKILLS="tailscale-ops proxmox-ops homelab"

mkdir -p "$SKILLS_DIR" "$CONF_DIR"

# Detect: running from a checkout (script's dir contains skills/) or via curl|bash
SRC=""
if [ -n "${BASH_SOURCE:-}" ] && [ -f "${BASH_SOURCE[0]:-}" ]; then
  CAND="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  [ -d "${CAND}/skills/tailscale-ops" ] && SRC="$CAND"
fi

if [ -z "$SRC" ]; then
  # Remote install: shallow-clone to temp (curl-per-file is fragile)
  command -v git >/dev/null 2>&1 || { echo "✗ git required for remote install."; exit 1; }
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' EXIT
  git clone --depth 1 --quiet "https://github.com/Enzojol/claude-homelab-skills.git" "$TMP"
  SRC="$TMP"
fi

# Remove old copies first so upgrades never leave stale files behind
for S in $SKILLS; do
  rm -rf "${SKILLS_DIR:?}/${S}"
  cp -R "${SRC}/skills/${S}" "$SKILLS_DIR/"
  chmod +x "${SKILLS_DIR}/${S}/scripts/"*.sh
done
cp "${SRC}/scripts/setup.sh" "${CONF_DIR}/setup.sh"
chmod +x "${CONF_DIR}/setup.sh"
# The guard hook declared in the proxmox-ops and tailscale-ops frontmatter runs
# this copy (the plugin install runs the one in the plugin folder instead).
cp "${SRC}/skills/proxmox-ops/scripts/guard.sh" "${CONF_DIR}/guard.sh"
chmod +x "${CONF_DIR}/guard.sh"

# v0.1.x installed the hub as a command file; it is a skill now.
if [ -f "${CMDS_DIR}/homelab.md" ] && grep -q 'Homelab skills hub' "${CMDS_DIR}/homelab.md"; then
  rm -f "${CMDS_DIR}/homelab.md"
  echo "✓ Removed the old /homelab command file (replaced by the homelab skill)"
fi

if compgen -G "${HOME}/.claude/plugins/cache/*/homelab-ops" >/dev/null || compgen -G "${HOME}/.claude/plugins/cache/*/claude-homelab-skills" >/dev/null; then
  echo "! The plugin version of this pack is also installed. Keep one of the two installs,"
  echo "  or every skill loads twice (/proxmox-ops and /homelab-ops:proxmox-ops)."
fi

echo "✓ Skills installed: tailscale-ops, proxmox-ops, homelab"
echo "→ Next: open Claude Code and type /homelab"
