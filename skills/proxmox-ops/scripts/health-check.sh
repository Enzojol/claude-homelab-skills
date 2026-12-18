#!/usr/bin/env bash
# health-check.sh — read-only Proxmox health snapshot via the API.
# Safe to run anytime. Usage: health-check.sh
# Exit: 0 nothing flagged · 1 API unreachable or credentials missing ·
#       2 at least one line flagged (! look soon, ✗ act now).
# The "token:" line says whether the token is read-only; it is informational
# and does not change the exit code.
set -uo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETUP_HINT="bash \"${SELF_DIR}/setup.sh\"   (in your own terminal, not in the chat)"
CRED_FILE="${HOME}/.config/claude-homelab/credentials.env"
# shellcheck source=/dev/null
[ -f "$CRED_FILE" ] && . "$CRED_FILE"

if [ -z "${PROXMOX_HOST:-}" ] || [ -z "${PROXMOX_TOKEN_ID:-}" ] || [ -z "${PROXMOX_TOKEN_SECRET:-}" ]; then
  echo "✗ Proxmox credentials not set."
  echo "→ Run: ${SETUP_HINT}"
  exit 1
fi
command -v jq >/dev/null 2>&1 || { echo "✗ jq required."; exit 1; }

CURL_OPTS=(-sS --connect-timeout 5 --max-time 20)
[ "${PROXMOX_VERIFY_TLS:-false}" != "true" ] && CURL_OPTS+=(-k)
API="https://${PROXMOX_HOST}/api2/json"
AUTH="Authorization: PVEAPIToken=${PROXMOX_TOKEN_ID}=${PROXMOX_TOKEN_SECRET}"

# The token goes to curl on stdin, never in its argument list.
api() { curl "${CURL_OPTS[@]}" -H @- "${API}$1" <<<"$AUTH" 2>/dev/null; }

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

ISSUES=0
flag() { echo "$1"; ISSUES=$((ISSUES + 1)); }

VERSION=$(api /version | jq -r '.data.version // empty' 2>/dev/null)
if [ -z "$VERSION" ]; then
  echo "✗ Cannot reach the Proxmox API at ${PROXMOX_HOST}, or the token was refused."
  echo "→ Check host and port 8006 (and that this machine is on the tailnet if you use a tailnet address), then the token: ${SETUP_HINT}"
  exit 1
fi

echo "Proxmox Health — PVE ${VERSION}"
echo "──────────────────────────────"
token_line "$(api /access/permissions)"

# ── Nodes ──────────────────────────────────────────────────────────────
NODES_JSON=$(api /nodes)
while IFS=$'\t' read -r node status cpu mem; do
  if [ "$status" = "online" ]; then echo "✓ node $node — online, cpu ${cpu}%, mem ${mem}%"
  else flag "✗ node $node — $status"; fi
done < <(jq -r '.data[]? | [.node, .status,
    ((.cpu // 0) * 100 | floor | tostring),
    (if (.maxmem // 0) > 0 then ((.mem // 0) / .maxmem * 100 | floor) else 0 end | tostring)] | @tsv' <<<"$NODES_JSON")
ONLINE_NODES=$(jq -r '.data[]? | select(.status == "online") | .node' <<<"$NODES_JSON")
NODE_COUNT=$(jq '[.data[]?] | length' <<<"$NODES_JSON")

# ── Storage, thin pools, disks, pending updates (per online node) ──────
SEEN_SHARED=" "
for NODE in $ONLINE_NODES; do
  echo ""
  ST_JSON=$(api "/nodes/${NODE}/storage")
  while IFS=$'\t' read -r store active shared used_pct total type; do
    if [ "$shared" = "1" ]; then
      case "$SEEN_SHARED" in *" ${store} "*) continue ;; esac
      SEEN_SHARED="${SEEN_SHARED}${store} "
      label="$store"
    elif [ "$NODE_COUNT" -gt 1 ]; then label="$store on $NODE"
    else label="$store"; fi

    if [ "$active" != "1" ]; then flag "✗ storage $label ($type) — INACTIVE"; continue; fi
    if [ "$used_pct" -ge 90 ]; then flag "✗ storage $label ($type) — ${used_pct}% FULL"
    elif [ "$used_pct" -ge 75 ]; then flag "! storage $label ($type) — ${used_pct}% used"
    else echo "✓ storage $label ($type) — ${used_pct}% used"; fi

    # Thin over-provisioning: sum of the volumes' virtual sizes vs the pool size.
    if [ "$type" = "lvmthin" ] && [ "$total" -gt 0 ]; then
      OVER=$(api "/nodes/${NODE}/storage/${store}/content" | jq -r --argjson total "$total" '
        ([.data[]? | .size // 0] | add // 0) as $prov
        | if $prov > $total then
            "\($prov / 1073741824 | floor) GiB of thin volumes on a \($total / 1073741824 | floor) GiB pool (\($prov * 100 / $total | floor)%)"
          else empty end' 2>/dev/null)
      [ -n "$OVER" ] && flag "! storage $label — ${OVER}: the pool can fill before the guests do; watch data and metadata use"
    fi
  done < <(jq -r '.data[]? | select((.enabled // 1) == 1) | [.storage, (.active // 0), (.shared // 0),
      ((.used_fraction // (if (.total // 0) > 0 then (.used // 0) / .total else 0 end)) * 100 | floor),
      (.total // 0), .type] | @tsv' <<<"$ST_JSON")

  # LVM-thin metadata: a full metadata volume stops every guest in the pool.
  while IFS=$'\t' read -r vg lv meta_pct; do
    if [ "$meta_pct" -ge 90 ]; then flag "✗ thin pool $vg/$lv — metadata ${meta_pct}% used"
    elif [ "$meta_pct" -ge 75 ]; then flag "! thin pool $vg/$lv — metadata ${meta_pct}% used"
    else echo "✓ thin pool $vg/$lv — metadata ${meta_pct}% used"; fi
  done < <(api "/nodes/${NODE}/disks/lvmthin" | jq -r '.data[]? | [.vg, .lv,
      (if (.metadata_size // 0) > 0 then ((.metadata_used // 0) * 100 / .metadata_size | floor) else 0 end)] | @tsv' 2>/dev/null)

  # Physical disks: report only a SMART verdict that is not a pass.
  while IFS=$'\t' read -r dev health; do
    flag "✗ disk $dev on $NODE — SMART health: $health"
  done < <(api "/nodes/${NODE}/disks/list" | jq -r '.data[]? | select((.health // "") as $h
      | $h != "" and $h != "PASSED" and $h != "OK" and $h != "UNKNOWN") | [.devpath, .health] | @tsv' 2>/dev/null)

  # Pending package updates (informational). Readable with Sys.Audit from PVE 9.3 on.
  UPD=$(api "/nodes/${NODE}/apt/update")
  if jq -e '.data | type == "array"' >/dev/null 2>&1 <<<"$UPD"; then
    N_UPD=$(jq '.data | length' <<<"$UPD")
    if [ "$N_UPD" -gt 0 ]; then echo "· node $NODE — ${N_UPD} package updates pending"
    else echo "✓ node $NODE — no pending package updates"; fi
  else
    MSG=$(jq -r '.message // empty' 2>/dev/null <<<"$UPD" | head -1)
    echo "· node $NODE — pending updates not readable with this token${MSG:+ ($MSG)}; before PVE 9.3 this list needs Sys.Modify"
  fi
done

# ── Guests ─────────────────────────────────────────────────────────────
echo ""
RES=$(api "/cluster/resources?type=vm")
TOTAL=$(jq '[.data[]? | select((.template // 0) != 1)] | length' <<<"$RES")
RUNNING=$(jq '[.data[]? | select((.template // 0) != 1 and .status == "running")] | length' <<<"$RES")
STOPPED=$(jq '[.data[]? | select((.template // 0) != 1 and .status == "stopped")] | length' <<<"$RES")
echo "✓ guests: ${TOTAL} total — ${RUNNING} running, ${STOPPED} stopped"
while IFS= read -r line; do flag "$line"; done < <(jq -r '.data[]? | select((.lock // "") != "")
    | "! \(if .type == "lxc" then "CT" else "VM" end) \(.vmid) locked: \(.lock)"' <<<"$RES")

NOW=$(date +%s)
OLD=$((NOW - 14 * 86400))
while IFS=$'\t' read -r type vmid node status name; do
  if [ "$type" = "lxc" ]; then label="CT $vmid"; else label="VM $vmid"; fi
  [ -n "$name" ] && label="$label ($name)"
  if [ "$status" = "running" ]; then
    ONBOOT=$(api "/nodes/${node}/${type}/${vmid}/config" | jq -r '.data.onboot // 0' 2>/dev/null)
    [ "$ONBOOT" = "1" ] || flag "! ${label} runs without onboot — it stays down after a host reboot"
  fi
  while IFS=$'\t' read -r sname stime; do
    flag "! ${label} — snapshot '${sname}' is $(( (NOW - stime) / 86400 )) days old; delete it once the change it protected is verified"
  done < <(api "/nodes/${node}/${type}/${vmid}/snapshot" | jq -r --argjson old "$OLD" '.data[]?
      | select(.name != "current" and (.snaptime // 0) > 0 and .snaptime < $old) | [.name, .snaptime] | @tsv' 2>/dev/null)
done < <(jq -r '.data[]? | select((.template // 0) != 1 and (.status == "running" or .status == "stopped"))
    | [.type, .vmid, .node, .status, (.name // "")] | @tsv' <<<"$RES")

# ── Backups ────────────────────────────────────────────────────────────
echo ""
JOBS=$(api /cluster/backup)
if ! jq -e '.data | type == "array"' >/dev/null 2>&1 <<<"$JOBS"; then
  echo "· backup jobs: not readable with this token"
elif [ "$(jq '[.data[] | select((.enabled // 1) == 1)] | length' <<<"$JOBS")" -eq 0 ]; then
  flag "! no enabled scheduled backup job — nothing backs the guests up on its own"
else
  while IFS=$'\t' read -r id sched store repeat; do
    if [ "$repeat" = "1" ]; then echo "✓ backup job $id — ${sched} → ${store}"
    else flag "! backup job $id (${sched} → ${store}) has repeat-missed off — a run missed while the host was down is skipped, not caught up"; fi
  done < <(jq -r '.data[] | select((.enabled // 1) == 1)
      | [.id, (.schedule // "?"), (.storage // "?"), (.["repeat-missed"] // 0)] | @tsv' <<<"$JOBS")
fi
for NODE in $ONLINE_NODES; do
  while IFS=$'\t' read -r start st; do
    AGE_H=$(( (NOW - start) / 3600 ))
    if [ "$st" != "OK" ]; then flag "✗ last backup task on $NODE (${AGE_H} h ago) ended with: $st"
    elif [ "$AGE_H" -gt 48 ]; then flag "! last backup task on $NODE ran ${AGE_H} h ago"
    else echo "✓ last backup task on $NODE — OK, ${AGE_H} h ago"; fi
  done < <(api "/nodes/${NODE}/tasks?typefilter=vzdump&limit=1" | jq -r '.data[]? | [.starttime, (.status // "running")] | @tsv' 2>/dev/null)
done

# ── Failed tasks, last 24 h ────────────────────────────────────────────
echo ""
SINCE=$((NOW - 86400))
FAILED=0
for NODE in $ONLINE_NODES; do
  while IFS= read -r line; do flag "$line"; FAILED=1; done < <(api "/nodes/${NODE}/tasks?errors=1&limit=10&since=${SINCE}" \
    | jq -r '.data[]? | "✗ task \(.type) \(.id // "") on \(.node): \(.status)"' 2>/dev/null)
done
[ "$FAILED" -eq 0 ] && echo "✓ no failed tasks in the last 24 h"

echo ""
if [ "$ISSUES" -eq 0 ]; then
  echo "✓ Nothing flagged."
  exit 0
fi
echo "→ ${ISSUES} line(s) flagged above. Ask about any of them, e.g. \"why is local-lvm at 92%?\""
exit 2
