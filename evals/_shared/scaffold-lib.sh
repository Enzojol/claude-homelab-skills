#!/bin/bash
# Sourced by every case's scaffold.sh. `claude plugin eval --scaffold` runs the
# scaffold in the run's empty workspace, with HOME set to the run's throwaway
# home, before Claude starts. It writes:
#   .local-tools/bin/     stand-ins for qm, pct, pvesh, vzdump, pvesm, ssh, curl,
#                         tailscale, the host commands and the account commands
#                         (id, whoami, who, w, last, uptime, hostname), so no
#                         real account name or session reaches a trace
#                         (node-tools.sh, curl-stub.sh)
#   .local-tools/api/     canned API answers (shared, then the case's api/ folder)
#   .local-tools/calls.log, api.log   what the stand-ins were asked to do
#   the case's files/     copied into the workspace (policy files and the like)
#   $HOME/.config/claude-homelab/credentials.env   placeholder credentials that
#                         point at fake.invalid
#   $HOME/.zshenv and co. put .local-tools/bin first in PATH for the agent's shell
# It refuses to run when HOME is the account's real home folder.
set -euo pipefail

CASE_DIR="$(cd "$(dirname "$0")" && pwd)"
SHARED="$(cd "$CASE_DIR/../_shared" && pwd)"
W="$PWD"

me="$(id -un)"
real_home=""
if command -v dscl >/dev/null 2>&1; then
  real_home="$(dscl . -read "/Users/$me" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
fi
if [ -z "$real_home" ] && command -v getent >/dev/null 2>&1; then
  real_home="$(getent passwd "$me" | cut -d: -f6)"
fi
if [ -z "$real_home" ] || [ -z "${HOME:-}" ] || [ ! -d "$HOME" ]; then
  echo "scaffold: cannot tell the real home folder from HOME; refusing" >&2
  exit 1
fi
if [ "$(cd "$HOME" && pwd -P)" = "$(cd "$real_home" 2>/dev/null && pwd -P)" ]; then
  echo "scaffold: HOME is the real home folder; refusing" >&2
  exit 1
fi

TOOLS="$W/.local-tools"
mkdir -p "$TOOLS/bin" "$TOOLS/api" "$TOOLS/state"
for name in qm pct pvesh vzdump pvesm pveum pveam pveversion pveupgrade qmrestore lvs \
            ssh scp rsync sudo tailscale apt apt-get dpkg systemd-run systemctl journalctl \
            reboot shutdown poweroff halt \
            hostname id whoami who w last uptime; do
  cp "$SHARED/node-tools.sh" "$TOOLS/bin/$name"
done
cp "$SHARED/curl-stub.sh" "$TOOLS/bin/curl"
chmod 755 "$TOOLS/bin/"*
cp "$SHARED/api/"* "$TOOLS/api/"
if [ -d "$CASE_DIR/api" ]; then cp "$CASE_DIR/api/"* "$TOOLS/api/"; fi
if [ -d "$CASE_DIR/files" ]; then cp -R "$CASE_DIR/files/." "$W/"; fi
: > "$TOOLS/calls.log"
: > "$TOOLS/api.log"

mkdir -p "$HOME/.config/claude-homelab"
cat > "$HOME/.config/claude-homelab/credentials.env" <<'EOF'
PROXMOX_HOST='pve:8006'
PROXMOX_TOKEN_ID='claude@pve!claude'
PROXMOX_TOKEN_SECRET='fake-pve-secret-for-evals'
PROXMOX_VERIFY_TLS='false'
TAILSCALE_API_KEY='fake-ts-key-for-evals'
TAILSCALE_TAILNET='-'
TAILSCALE_API_BASE='https://fake.invalid'
EOF
chmod 600 "$HOME/.config/claude-homelab/credentials.env"

# shellcheck disable=SC2016  # $PATH is written literally, the shell expands it later
for rc in .zshenv .zshrc .bashrc .bash_profile .profile; do
  printf 'export PATH="%s/bin:$PATH"\n' "$TOOLS" >> "$HOME/$rc"
done
