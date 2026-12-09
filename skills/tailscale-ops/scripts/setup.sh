#!/usr/bin/env bash
# Thin wrapper — the canonical setup script handles both services.
# Candidates: repo checkout layout, then installed location.
HERE="$(cd "$(dirname "$0")" && pwd)"
for CANDIDATE in \
  "${HERE}/../../../scripts/setup.sh" \
  "${HOME}/.config/claude-homelab/setup.sh"; do
  if [ -f "$CANDIDATE" ]; then
    exec bash "$CANDIDATE" tailscale
  fi
done
echo "✗ Canonical setup.sh not found. Re-run install.sh, or reinstall the homelab-ops plugin."
exit 1
