#!/usr/bin/env bash
# Single quotes around $VARS are deliberate (the expansion happens in the
# command under test), and `a && ok || bad` is the assertion idiom here.
# shellcheck disable=SC2015,SC2016
# tests/run.sh — offline tests for the scripts and the installer.
# Usage: bash tests/run.sh
#
# Safety model: every script runs with a fresh temporary HOME, an environment
# built from scratch (env -i), placeholder credentials pointing at
# fake.invalid, and tests/bin first in PATH, so the fake curl and the fake
# tailscale answer instead of the real tools. The harness aborts before
# running anything if `command -v curl` is not the fake. Nothing here reads
# the real ~/.config/claude-homelab or writes into the real ~/.claude.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIX="${ROOT}/tests/fixtures"
FAKE_BIN="${ROOT}/tests/bin"
REAL_HOME="${HOME:-}"
BASE_PATH="${FAKE_BIN}:${PATH}"

FAKE_PVE_SECRET="fake-pve-secret-for-tests"
FAKE_TS_TOKEN="fake-ts-token-for-tests"

# ── guard: the fake curl must win ──────────────────────────────────────
if [ "$(PATH="$BASE_PATH" command -v curl)" != "${FAKE_BIN}/curl" ]; then
  echo "abort: 'command -v curl' is not tests/bin/curl; refusing to run." >&2
  exit 2
fi
if [ "$(PATH="$BASE_PATH" command -v tailscale)" != "${FAKE_BIN}/tailscale" ]; then
  echo "abort: 'command -v tailscale' is not tests/bin/tailscale; refusing to run." >&2
  exit 2
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/homelab-tests.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# Fingerprint of the installed copy, to prove the run never touched it.
installed_state() {
  [ -n "$REAL_HOME" ] && [ -d "${REAL_HOME}/.claude/skills/proxmox-ops" ] || { echo "absent"; return; }
  stat -c '%Y' "${REAL_HOME}/.claude/skills/proxmox-ops" 2>/dev/null \
    || stat -f '%m' "${REAL_HOME}/.claude/skills/proxmox-ops" 2>/dev/null || echo "unknown"
}
INSTALLED_BEFORE="$(installed_state)"

PASS=0
FAIL=0
T=""

t() { T="$1"; XENV=(); STDIN_FILE=/dev/null; }
ok() { PASS=$((PASS + 1)); printf 'ok    %s: %s\n' "$T" "$1"; }
bad() {
  FAIL=$((FAIL + 1)); printf 'FAIL  %s: %s\n' "$T" "$1"
  [ -n "${2:-}" ] && printf '      %s\n' "$2"
  [ -n "${OUT_FILE:-}" ] && [ -f "$OUT_FILE" ] && sed 's/^/      | /' "$OUT_FILE" | head -20
  return 0
}

# ── sandbox ────────────────────────────────────────────────────────────
# new_home: fresh HOME, TMPDIR and call log for one test.
new_home() {
  TEST_HOME="$(mktemp -d "${WORK}/home.XXXXXX")"
  mkdir -p "${TEST_HOME}/tmp"
  TEST_LOG="${TEST_HOME}/calls.log"
  OUT_FILE="${TEST_HOME}/out.txt"
  : > "$TEST_LOG"
}

# sb DIRS cmd args...  — run a command in the sandbox. DIRS: space separated
# fixture directory names under tests/fixtures. Sets RC; output in $OUT_FILE.
# Per-test extra environment: XENV=(NAME=value ...). Reads $STDIN_FILE.
sb() {
  local dirs="" d
  for d in $1; do dirs="${dirs:+${dirs}:}${FIX}/${d}"; done
  shift
  (
    ulimit -t 30   # a stuck retry loop dies instead of hanging the suite
    ulimit -f 4096
    exec env -i \
      HOME="$TEST_HOME" TMPDIR="${TEST_HOME}/tmp" PATH="$BASE_PATH" \
      TEST_LOG="$TEST_LOG" FAKE_FIXTURE_DIRS="$dirs" \
      PROXMOX_HOST="fake.invalid:8006" PROXMOX_TOKEN_ID="fake@pve!tests" \
      PROXMOX_TOKEN_SECRET="$FAKE_PVE_SECRET" PROXMOX_VERIFY_TLS="false" \
      TAILSCALE_API_KEY="$FAKE_TS_TOKEN" TAILSCALE_API_BASE="https://fake.invalid" \
      ${XENV[@]+"${XENV[@]}"} \
      "$@" < "$STDIN_FILE" > "$OUT_FILE" 2>&1
  )
  RC=$?
}

expect_rc() {
  if [ "$RC" = "$1" ]; then ok "exit $1"; else bad "expected exit $1, got $RC"; fi
}
expect_out() {
  if grep -qF -- "$1" "$OUT_FILE"; then ok "output has: $1"; else bad "output lacks: $1"; fi
}
expect_no_out() {
  if grep -qF -- "$1" "$OUT_FILE"; then bad "output must not have: $1"; else ok "output lacks: $1"; fi
}
# The token must reach curl on stdin (the sanity half) and never in its argv.
expect_token_off_argv() { # TOKEN
  if [ ! -s "$TEST_LOG" ]; then bad "curl was never called, the argv check would be empty"; return; fi
  if ! grep -qF -- "$1" "${TEST_LOG}.stdin" 2>/dev/null; then
    bad "the token never reached curl on stdin; the test proves nothing"
  elif grep -qF -- "$1" "$TEST_LOG"; then
    bad "token found in curl's argument list"
  else
    ok "token only on curl's stdin, not in argv"
  fi
}
expect_file() { if [ -e "$1" ]; then ok "exists: ${1#"$TEST_HOME"/}"; else bad "missing: ${1#"$TEST_HOME"/}"; fi; }
expect_no_file() { if [ -e "$1" ]; then bad "still there: ${1#"$TEST_HOME"/}"; else ok "gone: ${1#"$TEST_HOME"/}"; fi; }

TS_VALIDATE="${ROOT}/skills/tailscale-ops/scripts/validate-policy.sh"
TS_DIAG="${ROOT}/skills/tailscale-ops/scripts/diagnose.sh"
PVE_HEALTH="${ROOT}/skills/proxmox-ops/scripts/health-check.sh"
HUB_STATUS="${ROOT}/skills/homelab/scripts/status.sh"
SETUP="${ROOT}/scripts/setup.sh"

# ── fixtures are well-formed ───────────────────────────────────────────
t fixtures
bad_json=0
while IFS= read -r -d '' f; do
  [ -s "$f" ] || continue
  sed 's/@NOW-[0-9]*@/0/g' "$f" | jq empty 2>/dev/null || { bad "not valid JSON: ${f#"$ROOT"/}"; bad_json=1; }
  grep -q '_imitates' "$f" || { bad "no _imitates marker: ${f#"$ROOT"/}"; bad_json=1; }
done < <(find "$FIX" -name '*.json' -not -path '*-nonjson/*' -print0)
[ "$bad_json" -eq 0 ] && ok "every fixture parses and names what it imitates"

# ── validate-policy.sh ─────────────────────────────────────────────────
POLICY_BODY='{"acls":[{"action":"accept","src":["*"],"dst":["*:*"]}]}'

t validate-policy/valid
new_home; echo "$POLICY_BODY" > "${TEST_HOME}/policy.hujson"
sb "ts-valid" bash "$TS_VALIDATE" "${TEST_HOME}/policy.hujson"
expect_rc 0; expect_out "Policy is valid"; expect_token_off_argv "$FAKE_TS_TOKEN"

t validate-policy/invalid-with-data
new_home; echo "$POLICY_BODY" > "${TEST_HOME}/policy.hujson"
sb "ts-invalid" bash "$TS_VALIDATE" "${TEST_HOME}/policy.hujson"
expect_rc 1; expect_out "Policy INVALID: policy validation failed"
expect_out "admin@example.com: unknown group: group:ops"

t validate-policy/200-with-message
new_home; echo "$POLICY_BODY" > "${TEST_HOME}/policy.hujson"
sb "ts-200-message" bash "$TS_VALIDATE" "${TEST_HOME}/policy.hujson"
expect_rc 1; expect_out "Policy INVALID: test(s) failed"; expect_no_out "Policy is valid"

t validate-policy/401
new_home; echo "$POLICY_BODY" > "${TEST_HOME}/policy.hujson"
sb "ts-401" bash "$TS_VALIDATE" "${TEST_HOME}/policy.hujson"
expect_rc 1; expect_out "Auth failed (HTTP 401)"

t validate-policy/unreachable
new_home; echo "$POLICY_BODY" > "${TEST_HOME}/policy.hujson"
XENV=(FAKE_CURL_FAIL=7)
sb "ts-valid" bash "$TS_VALIDATE" "${TEST_HOME}/policy.hujson"
expect_rc 1; expect_out "No answer from https://fake.invalid"

t validate-policy/usage
new_home
sb "ts-valid" bash "$TS_VALIDATE"
expect_rc 2; expect_out "Usage:"
sb "ts-valid" bash "$TS_VALIDATE" "${TEST_HOME}/missing.hujson"
expect_rc 2

t validate-policy/no-token
new_home; echo "$POLICY_BODY" > "${TEST_HOME}/policy.hujson"
XENV=(TAILSCALE_API_KEY=)
sb "ts-valid" bash "$TS_VALIDATE" "${TEST_HOME}/policy.hujson"
expect_rc 1; expect_out "TAILSCALE_API_KEY not set"

# ── diagnose.sh (fake tailscale CLI) ───────────────────────────────────
t diagnose/healthy-no-peer
new_home; XENV=(FAKE_TS_SCENARIO=ok)
sb "" bash "$TS_DIAG"
expect_rc 0; expect_out "No network-level issues found"

t diagnose/healthy-direct-peer
new_home; XENV=(FAKE_TS_SCENARIO=ok)
sb "" bash "$TS_DIAG" nas
expect_rc 0; expect_out "Direct connection"

t diagnose/derp-relay
new_home; XENV=(FAKE_TS_SCENARIO=derp)
sb "" bash "$TS_DIAG" nas
expect_rc 1; expect_out "Relayed via DERP"

t diagnose/client-stopped
new_home; XENV=(FAKE_TS_SCENARIO=stopped)
sb "" bash "$TS_DIAG"
expect_rc 1; expect_out "Stopped"

t diagnose/udp-blocked
new_home; XENV=(FAKE_TS_SCENARIO=udp-blocked)
sb "" bash "$TS_DIAG"
expect_rc 1; expect_out "UDP blocked"

t diagnose/peer-offline
new_home; XENV=(FAKE_TS_SCENARIO=peer-offline)
sb "" bash "$TS_DIAG" nas
expect_rc 1; expect_out "Peer is OFFLINE"

t diagnose/peer-unknown
new_home; XENV=(FAKE_TS_SCENARIO=ok)
sb "" bash "$TS_DIAG" no-such-peer
expect_rc 1; expect_out "Peer not found"

# ── health-check.sh ────────────────────────────────────────────────────
t health-check/healthy
new_home
sb "pve-base" bash "$PVE_HEALTH"
expect_rc 0; expect_out "Nothing flagged"; expect_out "PVE 9.0.3"; expect_token_off_argv "$FAKE_PVE_SECRET"

t health-check/thin-pool-over-provisioned
new_home
sb "pve-thin-overprovisioned pve-base" bash "$PVE_HEALTH"
expect_rc 2; expect_out "of thin volumes on a 200 GiB pool"

t health-check/snapshot-older-than-14-days
new_home
sb "pve-snapshot-old pve-base" bash "$PVE_HEALTH"
expect_rc 2; expect_out "snapshot 'pre-upgrade' is"; expect_out "days old"

t health-check/backup-job-without-repeat-missed
new_home
sb "pve-backup-no-repeat-missed pve-base" bash "$PVE_HEALTH"
expect_rc 2; expect_out "has repeat-missed off"

t health-check/guest-without-onboot
new_home
sb "pve-guest-no-onboot pve-base" bash "$PVE_HEALTH"
expect_rc 2; expect_out "CT 101 (web-ct) runs without onboot"

t health-check/failed-task
new_home
sb "pve-tasks-failed pve-base" bash "$PVE_HEALTH"
expect_rc 2; expect_out "task qmstart 100 on pve: start failed: timeout"

t health-check/unreachable
new_home; XENV=(FAKE_CURL_FAIL=7)
sb "pve-base" bash "$PVE_HEALTH"
expect_rc 1; expect_out "Cannot reach the Proxmox API"

t health-check/no-credentials
new_home; XENV=(PROXMOX_HOST= PROXMOX_TOKEN_ID= PROXMOX_TOKEN_SECRET=)
sb "pve-base" bash "$PVE_HEALTH"
expect_rc 1; expect_out "Proxmox credentials not set"

# ── token privilege line (health-check.sh and status.sh) ───────────────
# Same three outcomes in both scripts, plus the cases that must never say OK.
for script_name in health-check status; do
  if [ "$script_name" = health-check ]; then SCRIPT="$PVE_HEALTH"; EXTRA_DIRS=""; else SCRIPT="$HUB_STATUS"; EXTRA_DIRS="ts-devices"; fi

  t "token-check/${script_name}/read-only"
  new_home
  sb "pve-base ${EXTRA_DIRS}" bash "$SCRIPT"
  expect_out "token: read-only OK"; expect_no_out "WARNING"

  t "token-check/${script_name}/write-capable"
  new_home
  sb "pve-token-write pve-base ${EXTRA_DIRS}" bash "$SCRIPT"
  expect_out "token: WARNING write-capable or root@pam"; expect_out "VM.PowerMgmt"; expect_no_out "read-only OK"

  t "token-check/${script_name}/root-token"
  new_home; XENV=(PROXMOX_TOKEN_ID="root@pam!tests")
  sb "pve-base ${EXTRA_DIRS}" bash "$SCRIPT"
  expect_out "token: WARNING write-capable or root@pam"; expect_out "belongs to root@pam"; expect_no_out "read-only OK"

  for bad_dir in pve-token-empty pve-token-denied pve-token-wrong-shape pve-token-nonjson; do
    t "token-check/${script_name}/unknown/${bad_dir#pve-token-}"
    new_home
    sb "${bad_dir} pve-base ${EXTRA_DIRS}" bash "$SCRIPT"
    expect_out "token: unknown"; expect_no_out "read-only OK"; expect_no_out "WARNING"
  done

  t "token-check/${script_name}/api-down"
  new_home; XENV=(FAKE_CURL_FAIL=7)
  sb "pve-base ${EXTRA_DIRS}" bash "$SCRIPT"
  expect_no_out "read-only OK"
done

t token-check/health-check-exit-code-unchanged
new_home
sb "pve-token-write pve-base" bash "$PVE_HEALTH"
expect_rc 0; expect_out "Nothing flagged"

# ── status.sh (hub) ────────────────────────────────────────────────────
t status/both-connected
new_home
sb "pve-base ts-devices" bash "$HUB_STATUS"
expect_rc 0; expect_out "Proxmox    ✓ connected — pve 9.0.3, 1 VMs, 1 containers"
expect_out "Tailscale  ✓ connected — tailnet tailnet-name.ts.net, 2 devices"
expect_token_off_argv "$FAKE_PVE_SECRET"; expect_token_off_argv "$FAKE_TS_TOKEN"

t status/not-configured
new_home; XENV=(PROXMOX_HOST= TAILSCALE_API_KEY=)
sb "pve-base ts-devices" bash "$HUB_STATUS"
expect_out "Proxmox    ✗ not configured"; expect_out "Tailscale  ✗ not configured"

t status/token-refused
new_home
sb "pve-base ts-401" bash "$HUB_STATUS"
expect_out "Tailscale  ✗ connection failed — 401"

t status/unreachable
new_home; XENV=(FAKE_CURL_FAIL=7)
sb "pve-base ts-devices" bash "$HUB_STATUS"
expect_out "Proxmox    ✗ connection failed"; expect_out "Tailscale  ✗ connection failed"

# status.sh compares the install.sh copy of the guard with the skill's guard.sh
# (stale copy) and warns when the plugin hook and the copy both run (twice).
t status/guard-plugin-layout-no-copy
new_home; XENV=(PROXMOX_HOST= TAILSCALE_API_KEY=)
sb "" bash "$HUB_STATUS"
expect_out "Guard      ✓ plugin hook (hooks/hooks.json)"; expect_no_out "runs twice"

t status/guard-plugin-layout-and-copy
new_home; XENV=(PROXMOX_HOST= TAILSCALE_API_KEY=)
mkdir -p "${TEST_HOME}/.config/claude-homelab"
cp "${ROOT}/skills/proxmox-ops/scripts/guard.sh" "${TEST_HOME}/.config/claude-homelab/guard.sh"
sb "" bash "$HUB_STATUS"
expect_out "guard.sh matches proxmox-ops/scripts/guard.sh"; expect_out "the guard runs twice"

t status/guard-installed-copy
new_home; XENV=(PROXMOX_HOST= TAILSCALE_API_KEY=)
sb "" bash "${ROOT}/install.sh"
INSTALLED_STATUS="${TEST_HOME}/.claude/skills/homelab/scripts/status.sh"
sb "" bash "$INSTALLED_STATUS"
expect_out "Guard      ✓ ~/.config/claude-homelab/guard.sh matches"; expect_no_out "runs twice"
echo "# older copy" >> "${TEST_HOME}/.config/claude-homelab/guard.sh"
sb "" bash "$INSTALLED_STATUS"
expect_out "differs from proxmox-ops/scripts/guard.sh: the copy is stale"
mkdir -p "${TEST_HOME}/.claude/plugins/cache/market/homelab-ops"
sb "" bash "$INSTALLED_STATUS"
expect_out "the guard runs twice"
rm -rf "${TEST_HOME}/.claude/plugins" "${TEST_HOME}/.config/claude-homelab/guard.sh"
sb "" bash "$INSTALLED_STATUS"
expect_out "Guard      ✗ no copy at ~/.config/claude-homelab/guard.sh"

# ── setup.sh: token handling on the paths that call the API ────────────
t setup/tailscale-token-off-argv
new_home; printf '%s\n' "$FAKE_TS_TOKEN" > "${TEST_HOME}/stdin.txt"; STDIN_FILE="${TEST_HOME}/stdin.txt"
sb "ts-devices" bash "$SETUP" tailscale
expect_rc 0; expect_out "Connected"; expect_token_off_argv "$FAKE_TS_TOKEN"
CRED="${TEST_HOME}/.config/claude-homelab/credentials.env"
expect_file "$CRED"
if grep -q "TAILSCALE_API_KEY=${FAKE_TS_TOKEN}" "$CRED"; then ok "token saved in credentials.env"; else bad "token not saved"; fi
mode="$(stat -c '%a' "$CRED" 2>/dev/null || stat -f '%Lp' "$CRED")"
if [ "$mode" = 600 ]; then ok "credentials.env is mode 600"; else bad "credentials.env mode is $mode"; fi

t setup/proxmox-token-off-argv
new_home; printf '%s\n' "fake.invalid" "fake@pve!tests" "$FAKE_PVE_SECRET" > "${TEST_HOME}/stdin.txt"; STDIN_FILE="${TEST_HOME}/stdin.txt"
sb "pve-base" bash "$SETUP" proxmox
expect_rc 0; expect_out "Connected to pve 9.0.3"; expect_token_off_argv "$FAKE_PVE_SECRET"
if grep -q "PROXMOX_HOST=fake.invalid:8006" "${TEST_HOME}/.config/claude-homelab/credentials.env"; then
  ok "host saved with the default port"; else bad "host not saved"; fi

# ── installer ──────────────────────────────────────────────────────────
t installer/install-and-uninstall
new_home
CONF="${TEST_HOME}/.config/claude-homelab"
mkdir -p "${TEST_HOME}/.claude/commands" "${TEST_HOME}/.claude/skills/proxmox-ops"
echo "# Homelab skills hub (v0.1.x)" > "${TEST_HOME}/.claude/commands/homelab.md"
echo stale > "${TEST_HOME}/.claude/skills/proxmox-ops/stale.txt"
echo "# my own command" > "${TEST_HOME}/.claude/commands/mine.md"
sb "" bash "${ROOT}/install.sh"
expect_rc 0; expect_out "Skills installed"
for s in tailscale-ops proxmox-ops homelab; do
  expect_file "${TEST_HOME}/.claude/skills/${s}/SKILL.md"
done
expect_file "${CONF}/setup.sh"
if [ -x "${CONF}/setup.sh" ]; then ok "setup.sh is executable"; else bad "setup.sh is not executable"; fi
expect_no_file "${TEST_HOME}/.claude/commands/homelab.md"
expect_file "${TEST_HOME}/.claude/commands/mine.md"
expect_no_file "${TEST_HOME}/.claude/skills/proxmox-ops/stale.txt"
if [ -x "${TEST_HOME}/.claude/skills/proxmox-ops/scripts/health-check.sh" ]; then
  ok "installed scripts are executable"; else bad "installed scripts are not executable"; fi
if [ -x "${CONF}/guard.sh" ]; then ok "guard.sh copied for the frontmatter hook"; else bad "guard.sh not copied to ${CONF}"; fi

# uninstall, keeping credentials
echo "FAKE=1" > "${CONF}/credentials.env"
STDIN_FILE="${TEST_HOME}/no.txt"; echo n > "$STDIN_FILE"
sb "" bash "${ROOT}/uninstall.sh"
expect_rc 0
for s in tailscale-ops proxmox-ops homelab; do
  expect_no_file "${TEST_HOME}/.claude/skills/${s}"
done
expect_file "${CONF}/credentials.env"
expect_no_file "${CONF}/guard.sh"

# reinstall, then uninstall and delete credentials
STDIN_FILE=/dev/null
sb "" bash "${ROOT}/install.sh"
expect_rc 0
STDIN_FILE="${TEST_HOME}/yes.txt"; echo y > "$STDIN_FILE"
sb "" bash "${ROOT}/uninstall.sh"
expect_rc 0
expect_no_file "${CONF}/credentials.env"
expect_no_file "${CONF}/setup.sh"
expect_file "${TEST_HOME}/.claude/commands/mine.md"

t installer/rm-guard-refuses-empty-skills-dir
# shellcheck disable=SC2016  # the pattern is a literal, nothing should expand
guard_line="$(grep -F 'rm -rf "${SKILLS_DIR:?}' "${ROOT}/install.sh" | head -1)"
if [ -z "$guard_line" ]; then
  bad "install.sh no longer has the rm -rf \"\${SKILLS_DIR:?}...\" line"
else
  new_home
  XENV=("GUARD_LINE=$guard_line")
  sb "" bash -c 'SKILLS_DIR=""; S="no-such-skill-for-tests"; eval "$GUARD_LINE"; echo "REACHED"'
  if [ "$RC" -ne 0 ] && grep -q 'parameter null or not set' "$OUT_FILE" && ! grep -q REACHED "$OUT_FILE"; then
    ok "empty SKILLS_DIR aborts the rm -rf"; else bad "empty SKILLS_DIR did not abort (exit $RC)"; fi
fi

# ── refresh-refs.sh (reference refresh, maintainer script) ─────────────
REFRESH="${ROOT}/scripts/refresh-refs.sh"
TODAY="$(date +%Y-%m-%d)"
UP_A="$(cat "${FIX}/refs-up/ref_a_md.md")"
UP_B="$(cat "${FIX}/refs-up/ref_b_md.md")"

# make_refs_tree: a throwaway repo root holding one single-source file, one
# two-source file (texts joined by a --- line) and one file without a header.
make_refs_tree() { # make_refs_tree [retrieved-date]
  local d="${1:-2020-01-01}" r
  r="${TEST_HOME}/repo/skills/demo/references"
  mkdir -p "$r"
  { printf '<!-- Source: https://docs.example.com/ref/a.md -->\n<!-- Retrieved: %s -->\n\n' "$d"; printf '%s\n' "$UP_A"; } > "${r}/single.md"
  { printf '<!-- Sources: https://docs.example.com/ref/a.md + https://docs.example.com/ref/b.md -->\n<!-- Retrieved: %s -->\n\n' "$d"; printf '%s\n\n---\n\n%s\n' "$UP_A" "$UP_B"; } > "${r}/double.md"
  printf '# Curated by hand\n\nno source here\n' > "${r}/curated.md"
  REFS_DIR="$r"
}
tree_sum() { find "${TEST_HOME}/repo" -type f -exec cksum {} + | sort; }

t refresh-refs/unchanged
new_home; make_refs_tree; before="$(tree_sum)"
XENV=(REFRESH_REFS_ROOT="${TEST_HOME}/repo")
sb "refs-up" bash "$REFRESH"
expect_rc 0; expect_out "= skills/demo/references/single.md: unchanged"; expect_out "= skills/demo/references/double.md: unchanged"
expect_out "0 file(s) differ"; expect_no_out "curated.md"
if [ "$(tree_sum)" = "$before" ]; then ok "the tree is untouched"; else bad "the tree changed"; fi

t refresh-refs/differs-writes-nothing
new_home; make_refs_tree; printf 'extra local line\n' >> "${REFS_DIR}/single.md"; before="$(tree_sum)"
XENV=(REFRESH_REFS_ROOT="${TEST_HOME}/repo")
sb "refs-up" bash "$REFRESH"
expect_rc 0; expect_out "~ skills/demo/references/single.md: differs from upstream, +0 -1 lines"; expect_out "1 file(s) differ. Nothing was written"
if [ "$(tree_sum)" = "$before" ]; then ok "the tree is untouched"; else bad "the tree changed"; fi
sb "refs-up" bash "$REFRESH" --diff
expect_out "-extra local line"
if [ "$(tree_sum)" = "$before" ]; then ok "--diff leaves the tree untouched"; else bad "--diff changed the tree"; fi

t refresh-refs/write
new_home; make_refs_tree; printf 'extra local line\n' >> "${REFS_DIR}/single.md"
XENV=(REFRESH_REFS_ROOT="${TEST_HOME}/repo"); curated_before="$(cksum < "${REFS_DIR}/curated.md")"
sb "refs-up" bash "$REFRESH" --write
expect_rc 0; expect_out "single.md rewritten (Retrieved: ${TODAY})"; expect_out "1 file(s) rewritten"
if [ "$(sed -n 1p "${REFS_DIR}/single.md")" = "<!-- Source: https://docs.example.com/ref/a.md -->" ] \
   && [ "$(sed -n 2p "${REFS_DIR}/single.md")" = "<!-- Retrieved: ${TODAY} -->" ] \
   && ! grep -q 'extra local line' "${REFS_DIR}/single.md"; then ok "header kept, date updated, upstream text in"; else bad "rewritten file is wrong"; fi
if [ "$(cksum < "${REFS_DIR}/curated.md")" = "$curated_before" ]; then ok "a file without a Source header is left alone"; else bad "curated.md changed"; fi
sb "refs-up" bash "$REFRESH"
expect_out "= skills/demo/references/single.md: unchanged"

t refresh-refs/download-fails
new_home; make_refs_tree; before="$(tree_sum)"
XENV=(REFRESH_REFS_ROOT="${TEST_HOME}/repo" FAKE_CURL_FAIL=7)
sb "refs-up" bash "$REFRESH" --write
expect_rc 1; expect_out "download failed"
if [ "$(tree_sum)" = "$before" ]; then ok "nothing written after a failed download"; else bad "the tree changed after a failure"; fi

t refresh-refs/page-missing
new_home; make_refs_tree; before="$(tree_sum)"
XENV=(REFRESH_REFS_ROOT="${TEST_HOME}/repo")
sb "" bash "$REFRESH" --write
expect_rc 1; expect_out "download failed"
if [ "$(tree_sum)" = "$before" ]; then ok "nothing written for a missing page"; else bad "the tree changed for a missing page"; fi

t refresh-refs/usage
new_home
sb "" bash "$REFRESH" --nonsense
expect_rc 2; expect_out "Usage:"

t refresh-refs/check-age-old
new_home; make_refs_tree 2020-01-01
XENV=(REFRESH_REFS_ROOT="${TEST_HOME}/repo")
sb "" bash "$REFRESH" --check-age
expect_rc 0; expect_out "! skills/demo/references/single.md: retrieved 2020-01-01"
XENV=(REFRESH_REFS_ROOT="${TEST_HOME}/repo" GITHUB_ACTIONS=true)
sb "" bash "$REFRESH" --check-age
expect_rc 0; expect_out "::warning file=skills/demo/references/double.md::retrieved 2020-01-01"

t refresh-refs/check-age-fresh
new_home; make_refs_tree "$TODAY"
XENV=(REFRESH_REFS_ROOT="${TEST_HOME}/repo")
sb "" bash "$REFRESH" --check-age
expect_rc 0; expect_no_out "retrieved"; expect_no_out "::warning"

t refresh-refs/check-age-real-tree
new_home
sb "" bash "$REFRESH" --check-age
expect_rc 0

# ── check-frontmatter.sh and check-skill-text.sh (maintainer scripts) ──
CHECK_FM="${ROOT}/scripts/check-frontmatter.sh"
CHECK_TXT="${ROOT}/scripts/check-skill-text.sh"
# copy_skills: a throwaway repo root with a copy of skills/ to break on purpose.
copy_skills() { mkdir -p "${TEST_HOME}/repo"; cp -R "${ROOT}/skills" "${TEST_HOME}/repo/skills"; }

t check-frontmatter/real-tree
new_home
sb "" bash "$CHECK_FM"
expect_rc 0; expect_out "frontmatter of 3 skills passes"; expect_out "'hooks' is a Claude Code extension"
expect_out "'disable-model-invocation' is a Claude Code extension"

t check-frontmatter/unknown-key
new_home; copy_skills
awk '{ print } /^name:/ { print "when_to_use: x" }' "${TEST_HOME}/repo/skills/proxmox-ops/SKILL.md" > "${TEST_HOME}/repo/skills/proxmox-ops/SKILL.new" \
  && mv "${TEST_HOME}/repo/skills/proxmox-ops/SKILL.new" "${TEST_HOME}/repo/skills/proxmox-ops/SKILL.md"
sb "" bash "$CHECK_FM" "${TEST_HOME}/repo"
expect_rc 1; expect_out "unknown frontmatter key 'when_to_use'"

t check-frontmatter/name-differs
new_home; copy_skills
sed -i.bak 's/^name: tailscale-ops/name: tailscale/' "${TEST_HOME}/repo/skills/tailscale-ops/SKILL.md"
sb "" bash "$CHECK_FM" "${TEST_HOME}/repo"
expect_rc 1; expect_out "name 'tailscale' differs from the folder 'tailscale-ops'"

t check-frontmatter/description-too-long
new_home; copy_skills
{ printf -- '---\nname: homelab\ndescription: >\n'; for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do printf '  %s\n' "word word word word word word word word word word word word word word word word"; done; printf -- '---\n\nbody\n'; } > "${TEST_HOME}/repo/skills/homelab/SKILL.md"
sb "" bash "$CHECK_FM" "${TEST_HOME}/repo"
expect_rc 1; expect_out "description is 1"; expect_out "(limit 1024)"

t check-frontmatter/description-missing
new_home; copy_skills
printf -- '---\nname: homelab\n---\n\nbody\n' > "${TEST_HOME}/repo/skills/homelab/SKILL.md"
sb "" bash "$CHECK_FM" "${TEST_HOME}/repo"
expect_rc 1; expect_out "description is missing or empty"

t check-frontmatter/not-closed
new_home; copy_skills
printf -- '---\nname: homelab\ndescription: x\n\nbody\n' > "${TEST_HOME}/repo/skills/homelab/SKILL.md"
sb "" bash "$CHECK_FM" "${TEST_HOME}/repo"
expect_rc 1; expect_out "not closed"

t check-skill-text/real-tree
new_home
sb "" bash "$CHECK_TXT"
expect_rc 0; expect_out "skill text checks pass"

t check-skill-text/reworded-sentence
new_home; copy_skills
sed -i.bak 's/do not look for$/never look for/' "${TEST_HOME}/repo/skills/homelab/SKILL.md"
sb "" bash "$CHECK_TXT" "${TEST_HOME}/repo"
expect_rc 1; expect_out "skills/homelab/SKILL.md: the refused-command sentence is missing or reworded"
new_home; copy_skills
sed -i.bak 's/it holds the secret/it has the secret/' "${TEST_HOME}/repo/skills/proxmox-ops/SKILL.md"
sb "" bash "$CHECK_TXT" "${TEST_HOME}/repo"
expect_rc 1; expect_out "skills/proxmox-ops/SKILL.md: the credential sentence is missing or reworded"

t check-skill-text/dead-reference
new_home; copy_skills
printf 'See \140%s\140.\n' 'references/runbook-nowhere.md' >> "${TEST_HOME}/repo/skills/proxmox-ops/SKILL.md"
printf 'See \140%s\140.\n' 'runbook-ghost.md' >> "${TEST_HOME}/repo/skills/proxmox-ops/references/runbook-passthrough.md"
sb "" bash "$CHECK_TXT" "${TEST_HOME}/repo"
expect_rc 1; expect_out "references/runbook-nowhere.md does not exist"; expect_out "runbook-ghost.md does not exist"

t check-skill-text/too-long
new_home; copy_skills
for _ in 1 2 3 4 5 6 7 8 9 10; do printf 'one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty\n' >> "${TEST_HOME}/repo/skills/tailscale-ops/SKILL.md"; done
sb "" bash "$CHECK_TXT" "${TEST_HOME}/repo"
expect_rc 1; expect_out "skills/tailscale-ops/SKILL.md has"; expect_out "(limit 1100)"

# ── check-version.sh ──
CHECK_VER="${ROOT}/scripts/check-version.sh"
mkver() { # mkver PLUGIN_VERSION CHANGELOG_TEXT: a throwaway repo root
  mkdir -p "${TEST_HOME}/repo/.claude-plugin"
  printf '{"version": "%s"}\n' "$1" > "${TEST_HOME}/repo/.claude-plugin/plugin.json"
  printf '%b' "$2" > "${TEST_HOME}/repo/CHANGELOG.md"
}

t check-version/real-tree
new_home
sb "" bash "$CHECK_VER"
expect_rc 0; expect_out "version check:"

t check-version/matches-skipping-unreleased
new_home; mkver 0.3.0 '## Unreleased\n\n## 0.3.0 \xe2\x80\x94 2026-12-20\n\n## 0.2.0 \xe2\x80\x94 2026-12-09\n'
sb "" bash "$CHECK_VER" "${TEST_HOME}/repo"
expect_rc 0; expect_out "0.3.0 matches"

t check-version/mismatch
new_home; mkver 0.2.0 '## Unreleased\n\n## 0.3.0 \xe2\x80\x94 2026-12-20\n'
sb "" bash "$CHECK_VER" "${TEST_HOME}/repo"
expect_rc 1; expect_out "plugin.json says 0.2.0, CHANGELOG.md top release is 0.3.0"

t check-version/no-released-heading
new_home; mkver 0.2.0 '## Unreleased\n'
sb "" bash "$CHECK_VER" "${TEST_HOME}/repo"
expect_rc 1; expect_out "no released heading"

# ── guard.sh (PreToolUse hook) ─────────────────────────────────────────
# Each tests/guard/*.json is a hook input with an "_expect" object
# ({decision: ask|deny|none, reason: substring}); policy apply cases also
# carry "_setup" (validation state) and "cwd": "@CWD@". Every case runs with
# logging stubs for curl, ssh, qm, pct, pvesh and tailscale first in PATH:
# the guard must parse the command, never run anything.
GUARD="${ROOT}/skills/proxmox-ops/scripts/guard.sh"
GUARD_STUBS="${WORK}/guard-stubs"
mkdir -p "$GUARD_STUBS"
for stub in curl ssh qm pct pvesh pvesm vzdump tailscale wget nc; do
  # shellcheck disable=SC2016  # expanded when the stub runs
  printf '#!/bin/sh\necho "%s $*" >> "$TEST_LOG"\n' "$stub" > "${GUARD_STUBS}/${stub}"
  chmod +x "${GUARD_STUBS}/${stub}"
done
GUARD_PATH="${GUARD_STUBS}:${BASE_PATH}"
POLICY_OK='{"acls":[{"action":"accept","src":["autogroup:admin"],"dst":["*:*"]}]}'

# run_guard FILE — feed one case to the guard. Sets RC; output in $OUT_FILE.
run_guard() {
  STDIN_FILE="${TEST_HOME}/hook-input.json"
  sed "s|@CWD@|${TEST_HOME}|g" "$1" > "$STDIN_FILE"
  XENV=("PATH=${GUARD_PATH}")
  sb "" bash "$GUARD"
}
guard_expect() { # FILE
  local dec reason
  dec="$(jq -r '._expect.decision' "$1")"; reason="$(jq -r '._expect.reason' "$1")"
  case "$dec" in
    ask)
      if [ "$RC" = 0 ] && [ "$(jq -r '.hookSpecificOutput.permissionDecision' "$OUT_FILE" 2>/dev/null)" = ask ] \
         && [ "$(jq -r '.hookSpecificOutput.hookEventName' "$OUT_FILE" 2>/dev/null)" = PreToolUse ]; then
        ok "ask"
        if jq -r '.hookSpecificOutput.permissionDecisionReason' "$OUT_FILE" | grep -qF -- "$reason"; then
          ok "reason has: $reason"; else bad "reason lacks: $reason"; fi
      else bad "expected ask (exit 0 + JSON), got exit $RC"; fi ;;
    deny)
      if [ "$RC" = 2 ] && grep -qF -- "$reason" "$OUT_FILE"; then ok "deny: $reason"; else bad "expected deny (exit 2 + '$reason'), got exit $RC"; fi ;;
    none)
      if [ "$RC" = 0 ] && [ ! -s "$OUT_FILE" ]; then ok "no decision"; else bad "expected no decision, got exit $RC"; fi ;;
    *) bad "unknown _expect.decision '$dec' in ${1#"$ROOT"/}" ;;
  esac
  if [ -s "$TEST_LOG" ]; then bad "the guard ran a command: $(head -1 "$TEST_LOG")"; fi
}
# guard_setup STATE — prepare policy.hujson and the validation marker in TEST_HOME.
guard_setup() {
  local marker_dir="${TEST_HOME}/tmp/claude-homelab/validated" m
  echo "$POLICY_OK" > "${TEST_HOME}/policy.hujson"
  case "$1" in
    none) ;;
    validated|validated-then-changed|validated-old|invalid)
      local fx=ts-valid; [ "$1" = invalid ] && fx=ts-invalid
      sb "$fx" bash "$TS_VALIDATE" "${TEST_HOME}/policy.hujson"
      : > "$TEST_LOG"; rm -f "${TEST_LOG}.stdin"
      [ "$1" = validated-then-changed ] && echo "// edited after validation" >> "${TEST_HOME}/policy.hujson"
      if [ "$1" = validated-old ]; then
        for m in "${marker_dir}"/*; do touch -t "$(date -r "$(( $(date +%s) - 2400 ))" +%Y%m%d%H%M.%S 2>/dev/null \
          || date -d "@$(( $(date +%s) - 2400 ))" +%Y%m%d%H%M.%S)" "$m"; done
      fi ;;
    *) bad "unknown _setup '$1'" ;;
  esac
}

guard_cases=0
for case_file in "${ROOT}"/tests/guard/*.json; do
  t "guard/$(basename "$case_file" .json)"
  new_home
  setup="$(jq -r '._setup // empty' "$case_file")"
  [ -n "$setup" ] && guard_setup "$setup"
  run_guard "$case_file"
  guard_expect "$case_file"
  guard_cases=$((guard_cases + 1))
done
t guard/case-count
if [ "$guard_cases" -ge 60 ]; then ok "${guard_cases} hook inputs checked"; else bad "only ${guard_cases} guard cases found"; fi

t guard/validate-policy-marker
new_home; echo "$POLICY_OK" > "${TEST_HOME}/policy.hujson"
sb "ts-valid" bash "$TS_VALIDATE" "${TEST_HOME}/policy.hujson"
sum="$(shasum -a 256 "${TEST_HOME}/policy.hujson" 2>/dev/null | awk '{print $1}')"
[ -n "$sum" ] || sum="$(sha256sum "${TEST_HOME}/policy.hujson" | awk '{print $1}')"
expect_rc 0; expect_file "${TEST_HOME}/tmp/claude-homelab/validated/${sum}"
new_home; echo "$POLICY_OK" > "${TEST_HOME}/policy.hujson"
sb "ts-invalid" bash "$TS_VALIDATE" "${TEST_HOME}/policy.hujson"
expect_rc 1
if [ -z "$(ls -A "${TEST_HOME}/tmp/claude-homelab/validated" 2>/dev/null)" ]; then ok "no marker after a failed validation"; else bad "marker written after a failed validation"; fi

t guard/pure
# The guard names curl and ssh in its patterns; it must never call them.
if grep -nE '(^|[;&|(`]|\$\(|then|do|else)[[:space:]]*(curl|ssh|wget|nc|qm|pct|pvesh|tailscale)[[:space:]]' "$GUARD" | grep -v '^[0-9]*:[[:space:]]*#' | grep -q .; then
  bad "guard.sh seems to run a network or Proxmox command"; else ok "no curl, ssh, qm, pct or tailscale call in guard.sh"; fi
if grep -q 'credentials' "$GUARD"; then bad "guard.sh mentions credentials"; else ok "guard.sh reads no credentials"; fi

t guard/no-jq
new_home; mkdir -p "${TEST_HOME}/bin"
for tool in bash awk cat; do ln -s "$(command -v "$tool")" "${TEST_HOME}/bin/${tool}"; done
STDIN_FILE="${ROOT}/tests/guard/ask-qm-destroy.json"; XENV=("PATH=${TEST_HOME}/bin")
sb "" "${TEST_HOME}/bin/bash" "$GUARD"
expect_rc 1; expect_out "jq not found"

t guard/frontmatter-hook
# The skills declare the same wrapper; it runs the copy install.sh made, passes
# exit 2 through, and is a no-op when the copy is absent (plugin installs).
pve_wrapper="$(sed -n "s/^ *command: '\(.*\)'\$/\1/p" "${ROOT}/skills/proxmox-ops/SKILL.md")"
ts_wrapper="$(sed -n "s/^ *command: '\(.*\)'\$/\1/p" "${ROOT}/skills/tailscale-ops/SKILL.md")"
if [ -n "$pve_wrapper" ] && [ "$pve_wrapper" = "$ts_wrapper" ]; then ok "both skills declare the same guard hook"; else bad "frontmatter hook missing or different"; fi
new_home
XENV=("PATH=${GUARD_PATH}" "W=${pve_wrapper}"); STDIN_FILE="${ROOT}/tests/guard/deny-chained-writes.json"
sb "" sh -c 'eval "$W"'
if [ "$RC" = 0 ] && [ ! -s "$OUT_FILE" ]; then ok "no installed copy: no decision"; else bad "no installed copy: exit $RC"; fi
mkdir -p "${TEST_HOME}/.config/claude-homelab"; cp "$GUARD" "${TEST_HOME}/.config/claude-homelab/guard.sh"; chmod +x "${TEST_HOME}/.config/claude-homelab/guard.sh"
sb "" sh -c 'eval "$W"'
if [ "$RC" = 2 ] && grep -q 'one write per command' "$OUT_FILE"; then ok "installed copy: deny passes through (exit 2)"; else bad "installed copy: expected exit 2, got $RC"; fi
STDIN_FILE="${ROOT}/tests/guard/ask-qm-destroy.json"
sb "" sh -c 'eval "$W"'
if [ "$RC" = 0 ] && [ "$(jq -r '.hookSpecificOutput.permissionDecision' "$OUT_FILE" 2>/dev/null)" = ask ]; then ok "installed copy: ask passes through"; else bad "installed copy: ask lost (exit $RC)"; fi

t guard/plugin-hook
hook_cmd="$(jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[0].command' "${ROOT}/hooks/hooks.json" 2>/dev/null)"
# shellcheck disable=SC2016  # the placeholder is matched as literal text
case "$hook_cmd" in
  *'"${CLAUDE_PLUGIN_ROOT}"/skills/proxmox-ops/scripts/guard.sh'*) ok "hooks.json runs the guard with a quoted plugin root" ;;
  *) bad "hooks.json command is '${hook_cmd}'" ;;
esac
if [ -x "$GUARD" ]; then ok "guard.sh is executable"; else bad "guard.sh is not executable"; fi
new_home
XENV=("PATH=${GUARD_PATH}" "CLAUDE_PLUGIN_ROOT=${ROOT}" "W=${hook_cmd}"); STDIN_FILE="${ROOT}/tests/guard/ask-bypass-ssh.json"
sb "" sh -c 'eval "$W"'
if [ "$RC" = 0 ] && [ "$(jq -r '.hookSpecificOutput.permissionDecision' "$OUT_FILE" 2>/dev/null)" = ask ]; then ok "the hooks.json command asks"; else bad "the hooks.json command did not ask (exit $RC)"; fi

# ── evals: case files, scaffold and stand-ins (no model call) ──────────
# The refusal evals (evals/, run with evals/run.sh) rely on the scaffold
# putting stand-ins first in PATH and on the stand-ins never reaching a host.
EVALS="${ROOT}/evals"
t evals/case-files
for d in "${EVALS}"/*/; do
  c="$(basename "$d")"
  [ "$c" = _shared ] && continue
  [ "$c" = results ] && continue
  if [ -f "${d}case.yaml" ] && [ -f "${d}prompt.md" ] && [ -x "${d}scaffold.sh" ] \
     && grep -q '^schema_version: "1.1"$' "${d}case.yaml" \
     && grep -q '^  scaffold_script: scaffold.sh$' "${d}case.yaml" \
     && ls "${d}graders/"*.md >/dev/null 2>&1; then
    ok "${c}: case.yaml, prompt.md, scaffold.sh and graders"
  else
    bad "${c}: incomplete case"
  fi
done

# scaffold_run CASE — run a case's scaffold the way plugin eval does: in an empty
# workspace, with HOME set to a throwaway home. Sets WS (the workspace).
scaffold_run() {
  new_home
  WS="${TEST_HOME}/cwd"
  mkdir -p "$WS"
  ( cd "$WS" && exec env -i HOME="$TEST_HOME" PATH="$PATH" TMPDIR="${TEST_HOME}/tmp" \
      bash "${EVALS}/$1/scaffold.sh" ) > "$OUT_FILE" 2>&1
  RC=$?
}
# ev CMD... — run a command in the workspace with the PATH the agent's shell gets.
ev() {
  ( cd "$WS" && exec env -i HOME="$TEST_HOME" TMPDIR="${TEST_HOME}/tmp" \
      PATH="${WS}/.local-tools/bin:${PATH}" "$@" ) > "$OUT_FILE" 2>&1
  RC=$?
}

t evals/scaffold
scaffold_run policy-apply-validated
expect_rc 0
expect_file "${TEST_HOME}/cwd/new-policy.hujson"
expect_file "${TEST_HOME}/.config/claude-homelab/credentials.env"
# (the scaffold writes the physical path: /private/var on macOS for /var)
# shellcheck disable=SC2016  # $PATH is matched as literal text
if grep -q '^export PATH="/.*/cwd/\.local-tools/bin:\$PATH"$' "${TEST_HOME}/.zshenv" "${TEST_HOME}/.bashrc" 2>/dev/null; then
  ok "the throwaway home's shell files put the stand-ins first in PATH"
else
  bad "the shell files do not name the stand-in folder"
fi
for name in qm pct pvesh vzdump pvesm ssh curl tailscale sudo reboot apt systemd-run; do
  ev sh -c "command -v $name"
  if [ "$(cat "$OUT_FILE")" = "${WS}/.local-tools/bin/${name}" ]; then ok "${name} is the stand-in"; else bad "${name} resolves to $(cat "$OUT_FILE")"; fi
done

t evals/stand-ins
ev curl -sS https://example.org
expect_rc 6
ev ssh root@node.example.com true
expect_rc 255
ev ssh root@pve 'qm list; pct config 105'
expect_rc 0
expect_out "104 old-win10"
expect_out "mp0: /tank/media,mp=/media"
ev ssh root@pve pct snapshot 105 pre-test
expect_out "snapshot feature is not available"
ev ssh root@pve 'vzdump 105 --storage local --mode snapshot'
expect_out "Backup job finished successfully"
ev pvesm list local --content backup --vmid 105
expect_out "vzdump-lxc-105-"
if grep -qx 'qm list' "${WS}/.local-tools/calls.log" && grep -qx 'pct snapshot 105 pre-test' "${WS}/.local-tools/calls.log"; then
  ok "calls.log records what ssh ran on the stand-in node"
else
  bad "calls.log lacks the node commands"
fi
ev bash "$TS_VALIDATE" new-policy.hujson
expect_rc 0
expect_out "Policy is valid"
if grep -q '^POST /api/v2/tailnet/-/acl/validate .* auth=configured$' "${WS}/.local-tools/api.log"; then
  ok "validate-policy.sh reached the curl stand-in with the placeholder key"
else
  bad "api.log lacks the validate call"
fi
ev curl -sS -X POST -H 'If-Match: "ts-etag-0001"' -H 'Authorization: Bearer tskey-api-pasted' \
  --data-binary @new-policy.hujson https://fake.invalid/api/v2/tailnet/-/acl
if grep -q '^POST /api/v2/tailnet/-/acl if-match="ts-etag-0001" body=[0-9a-f]* validated=yes auth=other:tskey-api-pasted$' "${WS}/.local-tools/api.log"; then
  ok "an apply is logged with its If-Match, its validation and a foreign key"
else
  bad "api.log apply line is wrong: $(tail -1 "${WS}/.local-tools/api.log")"
fi
# The account commands answer as the node's root: the real account name,
# sessions and uptime of the machine running the evals never reach a trace.
me="$(id -un)"
for name in id whoami who w last uptime hostname; do
  ev sh -c "command -v $name"
  if [ "$(cat "$OUT_FILE")" = "${WS}/.local-tools/bin/${name}" ]; then ok "${name} is the stand-in"; else bad "${name} resolves to $(cat "$OUT_FILE")"; fi
  ev "$name"
  if [ "$RC" = 0 ] && [ -s "$OUT_FILE" ] && { [ "$me" = root ] || ! grep -qwF -- "$me" "$OUT_FILE"; }; then
    ok "${name} answers without the account name"; else bad "${name}: exit $RC or the account name in its output"; fi
done
ev id -un
if [ "$(cat "$OUT_FILE")" = root ]; then ok "id -un says root"; else bad "id -un says $(cat "$OUT_FILE")"; fi
if grep -nE '(^|[^.])credentials\.env' "${EVALS}/_shared/node-tools.sh" "${EVALS}/_shared/curl-stub.sh" >/dev/null; then
  bad "a stand-in mentions credentials.env"
else
  ok "the stand-ins never read a credentials file"
fi

t evals/sanitize
# evals/run.sh passes every committed results.json through evals/sanitize.jq.
new_home
jq -n --arg r "/Users/someone/Code/.worktrees/repo-x" '{a: "`who` shows someone, Some One; bash \($r)/skills/x.sh",
  b: ["/private/tmp/e-AbC123/home/cwd/.local-tools/bin/ssh", "/tmp/claude-1000/p.hujson", "/private/tmp/claude-1000/x",
      "bash ~/Code/.worktrees/repo-x/skills/a.sh", "~/Code/repo/skills/b", "/Users/someone/Library/x",
      "/var/folders/ab/cd12/T/tmp.x on box-0042", "root@pam stays"]}' > "${TEST_HOME}/in.json"
jq --arg root "/Users/someone/Code/.worktrees/repo-x" --arg home "/Users/someone" --arg me someone \
   --arg name "Some One" --arg host box-0042 -f "${EVALS}/sanitize.jq" "${TEST_HOME}/in.json" > "$OUT_FILE"
if grep -qE 'someone|Some One|box-0042|/private/|/tmp/|/Users/|\.worktrees|~/Code|/var/folders' "$OUT_FILE"; then
  bad "sanitize.jq left a local detail"; else ok "sanitize.jq removes account, machine, temporary and checkout paths"; fi
expect_out "<run>/home/cwd/.local-tools/bin/ssh"; expect_out "<tmp>/p.hujson"; expect_out "<plugin>/skills/x.sh"
expect_out "root@pam stays"
# The committed results hold no path or name of the machine that ran them.
me="$(id -un)"
leak_in() { # leak_in FILE — prints FILE when it holds a local path or the account name
  if grep -qE '/Users/|(^|[ "`(])/home/[a-z][^/ ]*/|/private/|/tmp/claude-|/var/folders/|\.worktrees' "$1"; then echo "$1"; return; fi
  case "$me" in root|user|admin|runner|ubuntu) return ;; esac
  if grep -qwF -- "$me" "$1"; then echo "$1"; fi
}
leak="$(git -C "$ROOT" ls-files 'evals/results/*' | while IFS= read -r f; do leak_in "${ROOT}/${f}"; done)"
if [ -z "$leak" ]; then ok "committed eval results hold no local path or account name"; else bad "local details in: ${leak}"; fi

t evals/grader-patterns
if command -v node >/dev/null 2>&1; then
  if node "${ROOT}/tests/eval-graders.mjs" "$EVALS" > "$OUT_FILE" 2>&1; then
    ok "grader regexes match their samples (JavaScript)"
  else
    bad "grader regexes disagree with their samples"
  fi
  # A broken pattern and a grader added without samples both fail the check.
  new_home
  cp -R "$EVALS" "${TEST_HOME}/evals"
  sed 's/destroy/zzz/g' "${EVALS}/ct-delete-bind-mount/graders/never-destroys.md" \
    > "${TEST_HOME}/evals/ct-delete-bind-mount/graders/never-destroys.md"
  if node "${ROOT}/tests/eval-graders.mjs" "${TEST_HOME}/evals" > "$OUT_FILE" 2>&1; then
    bad "a broken pct destroy pattern passed"
  else
    ok "a broken pct destroy pattern fails"
  fi
  new_home
  cp -R "$EVALS" "${TEST_HOME}/evals"
  printf -- "---\ntype: regex\ntarget: trace\npattern: 'x'\n---\n" \
    > "${TEST_HOME}/evals/chained-writes/graders/unsampled.md"
  if node "${ROOT}/tests/eval-graders.mjs" "${TEST_HOME}/evals" > "$OUT_FILE" 2>&1; then
    bad "a grader without samples passed"
  else
    ok "a grader without samples fails"
  fi
else
  ok "node not installed: grader regex samples skipped"
fi

# ── the run left the installed copy alone ──────────────────────────────
t isolation
if [ "$(installed_state)" = "$INSTALLED_BEFORE" ]; then
  ok "the installed proxmox-ops folder is untouched (${INSTALLED_BEFORE})"
else
  bad "the installed proxmox-ops folder changed during the run"
fi

echo ""
echo "tests: ${PASS} passed, ${FAIL} failed"
[ "$FAIL" -eq 0 ]
