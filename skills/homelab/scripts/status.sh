#!/usr/bin/env bash
# status.sh — one status line per service for the /homelab hub.
# Reads the credentials itself; never prints a secret value.
# Usage: status.sh
set -uo pipefail

CRED_FILE="${HOME}/.config/claude-homelab/credentials.env"
# shellcheck source=/dev/null
[ -f "$CRED_FILE" ] && . "$CRED_FILE"
command -v jq >/dev/null 2>&1 || { echo "✗ jq required (brew install jq / apt install jq)."; exit 1; }

# get URL AUTH_HEADER [extra curl args...] — body, then the HTTP code on the last line.
get() {
  local url=$1 auth=$2; shift 2
  curl -sS --connect-timeout 5 --max-time 10 -w '\n%{http_code}' "$@" -H @- "$url" <<<"$auth" 2>/dev/null
}

# token_line RESPONSE_BODY — one line on what the API token may do, from the
# answer of GET /access/permissions. Informational: it never changes an exit
# code. Anything unreadable or unparsable prints "unknown", never "OK".
# Privileges ending in ".Audit" are read-only (PVEAuditor); any other privilege
# makes the token write-capable.
token_line() {
  local n writes
  n=$(jq -r 'if (.data | type) == "object" then [.data[] | objects | keys[]] | length else "x" end' 2>/dev/null <<<"$1") || n=x
  case "$n" in
    ''|*[!0-9]*) echo "token: unknown — /access/permissions is not readable with this token"; return ;;
    0) echo "token: unknown — no privileges visible: does the token have a role?"; return ;;
  esac
  case "${PROXMOX_TOKEN_ID:-}" in
    root@pam!*) echo "token: WARNING write-capable or root@pam — the token belongs to root@pam"; return ;;
  esac
  writes=$(jq -r '[.data[] | objects | keys[] | select(endswith(".Audit") | not)] | unique | .[:6] | join(", ")' 2>/dev/null <<<"$1") \
    || { echo "token: unknown — /access/permissions has an unexpected shape"; return; }
  if [ -n "$writes" ]; then
    echo "token: WARNING write-capable or root@pam — holds more than read privileges (${writes})"
  else
    echo "token: read-only OK"
  fi
}

echo "Homelab Skills — Status"
echo "─────────────────────────"

# ── Proxmox ────────────────────────────────────────────────────────────
if [ -z "${PROXMOX_HOST:-}" ] || [ -z "${PROXMOX_TOKEN_ID:-}" ] || [ -z "${PROXMOX_TOKEN_SECRET:-}" ]; then
  echo "Proxmox    ✗ not configured"
else
  TLS=(); [ "${PROXMOX_VERIFY_TLS:-false}" != "true" ] && TLS=(-k)
  AUTH="Authorization: PVEAPIToken=${PROXMOX_TOKEN_ID}=${PROXMOX_TOKEN_SECRET}"
  RESP=$(get "https://${PROXMOX_HOST}/api2/json/version" "$AUTH" "${TLS[@]+"${TLS[@]}"}")
  CODE=$(tail -n1 <<<"$RESP")
  case "$CODE" in
    200)
      VER=$(sed '$d' <<<"$RESP" | jq -r '.data.version // "?"' 2>/dev/null)
      RES=$(get "https://${PROXMOX_HOST}/api2/json/cluster/resources?type=vm" "$AUTH" "${TLS[@]+"${TLS[@]}"}" | sed '$d')
      NVM=$(jq '[.data[]? | select(.type == "qemu" and (.template // 0) != 1)] | length' 2>/dev/null <<<"$RES" || echo "?")
      NCT=$(jq '[.data[]? | select(.type == "lxc" and (.template // 0) != 1)] | length' 2>/dev/null <<<"$RES" || echo "?")
      LINE="Proxmox    ✓ connected — pve ${VER}, ${NVM} VMs, ${NCT} containers"
      [ "${NVM}${NCT}" = "00" ] && LINE="${LINE} (none visible: does the token have a role?)"
      echo "$LINE"
      echo "           $(token_line "$(get "https://${PROXMOX_HOST}/api2/json/access/permissions" "$AUTH" "${TLS[@]+"${TLS[@]}"}" | sed '$d')")"
      ;;
    401) echo "Proxmox    ✗ connection failed — 401: token ID or secret wrong, or the token expired" ;;
    000|"") echo "Proxmox    ✗ connection failed — ${PROXMOX_HOST} unreachable (check IP and port 8006, or that this machine is on the tailnet)" ;;
    *) echo "Proxmox    ✗ connection failed — HTTP ${CODE}" ;;
  esac
fi

# ── Tailscale ──────────────────────────────────────────────────────────
if [ -z "${TAILSCALE_API_KEY:-}" ]; then
  echo "Tailscale  ✗ not configured"
else
  BASE="${TAILSCALE_API_BASE:-https://api.tailscale.com}"
  RESP=$(get "${BASE%/}/api/v2/tailnet/${TAILSCALE_TAILNET:--}/devices" "Authorization: Bearer ${TAILSCALE_API_KEY}")
  CODE=$(tail -n1 <<<"$RESP")
  case "$CODE" in
    200)
      BODY=$(sed '$d' <<<"$RESP")
      NDEV=$(jq '.devices | length' 2>/dev/null <<<"$BODY" || echo "?")
      NAME=$(jq -r '.devices[0].name // ""' 2>/dev/null <<<"$BODY" | cut -d. -f2-)
      echo "Tailscale  ✓ connected — tailnet ${NAME:-found}, ${NDEV} devices"
      ;;
    401|403) echo "Tailscale  ✗ connection failed — ${CODE}: token invalid or expired (90 days at most)" ;;
    000|"") echo "Tailscale  ✗ connection failed — ${BASE} unreachable" ;;
    *) echo "Tailscale  ✗ connection failed — HTTP ${CODE}" ;;
  esac
fi

# ── Guard hook ─────────────────────────────────────────────────────────
# install.sh copies proxmox-ops/scripts/guard.sh to ~/.config/claude-homelab/
# for the frontmatter hook; a copy left from an older install misses the newer
# rules. The plugin runs the guard from its own folder (hooks/hooks.json), so
# a plugin install plus an install.sh copy runs it twice. Local files only.
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi 2>/dev/null | awk '{print $1}'
}
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_GUARD="${HERE}/../../proxmox-ops/scripts/guard.sh"
COPY_GUARD="${HOME}/.config/claude-homelab/guard.sh"
PLUGIN=0
[ -f "${HERE}/../../../hooks/hooks.json" ] && PLUGIN=1
{ compgen -G "${HOME}/.claude/plugins/cache/*/homelab-ops" || compgen -G "${HOME}/.claude/plugins/cache/*/claude-homelab-skills"; } >/dev/null && PLUGIN=1
if [ ! -f "$COPY_GUARD" ]; then
  if [ "$PLUGIN" = 1 ]; then echo "Guard      ✓ plugin hook (hooks/hooks.json)"
  else echo "Guard      ✗ no copy at ~/.config/claude-homelab/guard.sh: run install.sh again"; fi
elif [ ! -f "$SKILL_GUARD" ]; then
  echo "Guard      ? proxmox-ops/scripts/guard.sh not found next to this skill: cannot compare the installed copy"
elif [ "$(sha256_of "$COPY_GUARD")" != "$(sha256_of "$SKILL_GUARD")" ]; then
  echo "Guard      ⚠ ~/.config/claude-homelab/guard.sh differs from proxmox-ops/scripts/guard.sh: the copy is stale, run install.sh again"
else
  echo "Guard      ✓ ~/.config/claude-homelab/guard.sh matches proxmox-ops/scripts/guard.sh"
fi
if [ "$PLUGIN" = 1 ] && [ -f "$COPY_GUARD" ]; then
  echo "           ⚠ the plugin hook and the install.sh copy are both present: the guard runs twice. Keep one install (uninstall.sh removes the copy)."
fi
