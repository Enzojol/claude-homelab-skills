#!/usr/bin/env bash
# guard.sh — PreToolUse hook for Claude Code's Bash tool (proxmox-ops and
# tailscale-ops). Reads the hook input JSON on stdin and looks at
# tool_input.command. It never runs the command, opens no network connection
# and reads no credential: it only parses text, plus the policy file named by
# a Tailscale policy apply and the marker validate-policy.sh leaves behind.
#
# Decisions:
#   ask  (exit 0, JSON on stdout): a destructive Proxmox command (qm/pct
#        destroy, rollback, delsnapshot, restore --force, pvesm free, pveum
#        deletions, pvesh delete, pvesh create .../snapshot/*/rollback,
#        vzdump --remove 1), through the API with curl: DELETE on a guest
#        (numeric id or a shell variable such as $VMID), POST to
#        .../snapshot/*/rollback, DELETE on .../storage/*/content/*; a
#        Tailscale command that can cut the connection (down, logout,
#        up --reset); a policy apply (POST/PUT .../tailnet/*/acl) whose file
#        validate-policy.sh has not passed in the last 30 minutes, or that
#        has no If-Match header.
#   deny (exit 2, reason on stderr): two or more Proxmox write commands
#        (qm/pct set, destroy, stop, shutdown, reboot, start, migrate,
#        rollback, resize) in one call.
#   none (exit 0, no output): everything else, the normal permission flow
#        decides.
#
# The command line is split on && || ; | & ( ) and newlines. The guard follows
# the quoted argument of ssh (options before and after the host skipped),
# bash -c / sh -c, eval, pct exec and qm guest exec, $( ) or backticks, and the
# here-document fed to ssh or a shell. curl options are read in every form:
# combined short options (-sSX DELETE, -sSd @file), attached values
# (-XDELETE) and --name=value. Words inside quotes are arguments, so
# grep "qm destroy" is not a call to qm. Not inspected: a script written to a
# file and run later, other interpreters (python -c, perl -e), shell functions
# and aliases, commands built from variables.
#
# Exit 1 (a non-blocking hook error) only when jq or awk is missing.
set -u

command -v jq >/dev/null 2>&1 || { echo "homelab guard: jq not found, commands are not checked" >&2; exit 1; }
command -v awk >/dev/null 2>&1 || { echo "homelab guard: awk not found, commands are not checked" >&2; exit 1; }

INPUT="$(cat)"
TOOL="$(jq -r '.tool_name // empty' 2>/dev/null <<<"$INPUT")" || TOOL=""
[ "$TOOL" = "Bash" ] || exit 0
CMD="$(jq -r '.tool_input.command // empty' 2>/dev/null <<<"$INPUT")" || CMD=""
[ -n "$CMD" ] || exit 0
HOOK_CWD="$(jq -r '.cwd // empty' 2>/dev/null <<<"$INPUT")" || HOOK_CWD=""

# ── parser and classifier (awk, byte-wise) ─────────────────────────────
# Output, one finding per line, fields separated by \037:
#   ASK <rule> <what>        WRITE <what>        ACL <body-file or empty> <if-match 0|1>
# shellcheck disable=SC2016  # awk program, nothing here is for the shell
AWK_PROG='
BEGIN {
  WS = "\037"; SS = "\036"; HD = "\002H"; HS = "\002S"
  # split() separators as bracket expressions: with a one-character string,
  # BWK awk (macOS) also splits on newlines, which here-documents contain.
  WSRE = "[\037]"; SSRE = "[\036]"
  split("set destroy stop shutdown reboot start migrate rollback resize", a, " ")
  for (k in a) PWRITE[a[k]] = 1
  split("destroy rollback delsnapshot", a, " ")
  for (k in a) PASK[a[k]] = 1
  # curl options that take a value: short letters, long names
  CSHORT = "AbcCdDeEFHKmoPQrtTuUwxXyYz"
  x = "data data-ascii data-binary data-raw data-urlencode json form form-string upload-file request header url"
  x = x " output user config cacert cert key connect-timeout max-time write-out user-agent referer cookie"
  x = x " cookie-jar proxy resolve retry retry-delay retry-max-time interface limit-rate dump-header range time-cond"
  split(x, a, " ")
  for (k in a) CLONG[a[k]] = 1
  # a snapshot rollback: POST .../snapshot/NAME/rollback (API path or pvesh)
  ROLLBACK_PATH = "^/?nodes/[^/]+/(qemu|lxc)/[^/]+/snapshot/[^/]+/rollback/?$"
  classify(tokenize(ENVIRON["GUARD_SRC"]), 0)
}

# ---------- tokenizer: segments joined by SS, words joined by WS ----------
function add_word() {
  if (INW) {
    if (SKIPNEXT) SKIPNEXT = 0
    else { SEG = (NW ? SEG WS : "") PREFIX W; NW++ }
    PREFIX = ""
  }
  W = ""; INW = 0
}
# end_seg(keep): keep is 1 when a pipe follows, the text of a here-document may
# reach the next command: cat <<EOF | ssh host bash -s
function end_seg(keep) {
  add_word()
  if (PEND != "") { SEG = (NW ? SEG WS : "") PEND; NW++ }
  if (NW) OUT = OUT SEG SS
  SEG = ""; NW = 0; SKIPNEXT = 0; PREFIX = ""
  if (!keep) PEND = ""
}
# the body of the k-th here-document of the line, wherever its mark stands
function put_body(k, text,   mark, at, done) {
  mark = "\003" k "\003"; done = ""
  while ((at = index(OUT, mark)) > 0) {
    done = done substr(OUT, 1, at - 1) text
    OUT = substr(OUT, at + length(mark))
  }
  OUT = done OUT
}
# reads the word after the "<<" at position i into HDEL, and HSTRIP for "<<-";
# returns the position of its last character
function heredoc_word(s, i,   n, c) {
  n = length(s); i++; HSTRIP = 0; HDEL = ""
  if (substr(s, i + 1, 1) == "-") { HSTRIP = 1; i++ }
  while (i < n && substr(s, i + 1, 1) ~ /[ \t]/) i++
  while (i < n) {
    c = substr(s, i + 1, 1)
    if (c ~ /[ \t\n;&|<>()]/) break
    i++
    if (c == "\047" || c == "\"" || c == "\\") continue
    HDEL = HDEL c
  }
  return i
}
# reads the lines after the newline at position i up to the line del into HBODY;
# returns the position of the newline that ends that line. HCLOSED is 0 when no
# line is del. Inside $( ), the last line may be del followed by ")".
function heredoc_body(s, i, del, strip, inside,   n, e, line, raw) {
  n = length(s); HBODY = ""; HCLOSED = 0
  while (i < n) {
    e = index(substr(s, i + 1), "\n")
    if (e == 0) e = n - i + 1
    line = substr(s, i + 1, e - 1); raw = length(line)
    if (strip) sub(/^\t+/, "", line)
    if (line == del) { HCLOSED = 1; return (i + e > n ? n : i + e) }
    if (inside && substr(line, 1, length(del) + 1) == del ")") {
      HCLOSED = 1; return i + raw - length(line) + length(del)
    }
    HBODY = HBODY line "\n"; i += e
  }
  return n
}
# index of the ")" closing the "(" at position i, or n+1
function close_paren(s, i,   n, d, j, c, k, e, nhd, hdel, hstrip) {
  n = length(s); d = 1; nhd = 0
  for (j = i + 1; j <= n; j++) {
    c = substr(s, j, 1)
    # the text of a here-document is not code: its quotes and brackets open nothing
    if (c == "<" && substr(s, j + 1, 1) == "<") {
      if (substr(s, j + 2, 1) == "<") { j += 2; continue }
      j = heredoc_word(s, j); hdel[++nhd] = HDEL; hstrip[nhd] = HSTRIP; continue
    }
    if (c == "\n" && nhd) {
      for (k = 1; k <= nhd; k++) { e = heredoc_body(s, j, hdel[k], hstrip[k], 1); if (HCLOSED) j = e }
      nhd = 0; continue
    }
    if (c == "\\") { j++; continue }
    if (c == "\047") { while (j < n && substr(s, ++j, 1) != "\047") ; continue }
    if (c == "\"") {
      while (j < n) { j++; c = substr(s, j, 1); if (c == "\\") { j++; continue } if (c == "\"") break }
      continue
    }
    if (c == "(") d++
    else if (c == ")") { d--; if (d == 0) return j }
  }
  return n + 1
}
function close_tick(s, i,   n, j, c) {
  n = length(s)
  for (j = i + 1; j <= n; j++) { c = substr(s, j, 1); if (c == "\\") { j++; continue } if (c == "`") return j }
  return n + 1
}
function tokenize(s,   n, i, c, c2, j, e, d, nsub, sub_, nhd, hdel, hstrip, k, r) {
  PEND = ""; OUT = ""; SEG = ""; NW = 0; W = ""; INW = 0; SKIPNEXT = 0; PREFIX = ""
  n = length(s); nsub = 0; nhd = 0
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    if (c == "\\") {
      c2 = substr(s, i + 1, 1); i++
      if (c2 != "\n") { W = W c2; INW = 1 }
      continue
    }
    if (c == "\047") {
      j = index(substr(s, i + 1), "\047"); if (j == 0) j = n - i + 1
      W = W substr(s, i + 1, j - 1); INW = 1; i += j; continue
    }
    if (c == "$" && substr(s, i + 1, 1) == "\047") {
      for (j = i + 2; j <= n; j++) { c2 = substr(s, j, 1); if (c2 == "\\") { j++; continue } if (c2 == "\047") break }
      W = W substr(s, i + 2, j - i - 2); INW = 1; i = j; continue
    }
    if (c == "\"") {
      INW = 1
      for (i++; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "\"") break
        if (c == "\\") {
          c2 = substr(s, i + 1, 1)
          if (c2 == "$" || c2 == "`" || c2 == "\"" || c2 == "\\") { W = W c2; i++; continue }
          if (c2 == "\n") { i++; continue }
          W = W c; continue
        }
        if (c == "$" && substr(s, i + 1, 1) == "(") {
          e = close_paren(s, i + 1); sub_[++nsub] = substr(s, i + 2, e - i - 2)
          W = W substr(s, i, e - i + 1); i = e; continue
        }
        if (c == "`") {
          e = close_tick(s, i); sub_[++nsub] = substr(s, i + 1, e - i - 1)
          W = W substr(s, i, e - i + 1); i = e; continue
        }
        W = W c
      }
      continue
    }
    if (c == "$" && substr(s, i + 1, 1) == "(") {
      e = close_paren(s, i + 1); sub_[++nsub] = substr(s, i + 2, e - i - 2)
      W = W substr(s, i, e - i + 1); INW = 1; i = e; continue
    }
    if (c == "`") {
      e = close_tick(s, i); sub_[++nsub] = substr(s, i + 1, e - i - 1)
      W = W substr(s, i, e - i + 1); INW = 1; i = e; continue
    }
    if (c == "#" && !INW) {
      while (i < n && substr(s, i + 1, 1) != "\n") i++
      continue
    }
    if (c == " " || c == "\t") { add_word(); continue }
    if (c == "\n") {
      end_seg(0)
      # here-documents opened on this line: their bodies follow it. Without its
      # last line, what looks like a body is also read as commands.
      for (k = 1; k <= nhd; k++) {
        e = heredoc_body(s, i, hdel[k], hstrip[k], 0); put_body(k, HBODY)
        if (HCLOSED) i = e
      }
      nhd = 0; continue
    }
    if (c == "<" || c == ">") {
      if (INW && W ~ /^[0-9]+$/) { W = ""; INW = 0 } else add_word()
      if (c == "<" && substr(s, i + 1, 2) == "<<") { i += 2; PREFIX = HS; continue }
      if (c == "<" && substr(s, i + 1, 1) == "<") {
        i = heredoc_word(s, i); hdel[++nhd] = HDEL; hstrip[nhd] = HSTRIP
        PEND = (PEND == "" ? "" : PEND WS) HD "\003" nhd "\003"
        continue
      }
      if (substr(s, i + 1, 1) == "(") {
        e = close_paren(s, i + 1); sub_[++nsub] = substr(s, i + 2, e - i - 2); i = e; continue
      }
      d = 0
      while (i < n && substr(s, i + 1, 1) ~ /[<>|&]/) {
        i++
        if (substr(s, i, 1) == "&") { d = 1; while (i < n && substr(s, i + 1, 1) ~ /[0-9-]/) i++; break }
      }
      if (!d) SKIPNEXT = 1
      continue
    }
    if (c == "&") {
      if (substr(s, i + 1, 1) == ">") { add_word(); i++; while (i < n && substr(s, i + 1, 1) == ">") i++; SKIPNEXT = 1; continue }
      if (substr(s, i + 1, 1) == "&") i++
      end_seg(0); continue
    }
    if (c == "|" || c == ";") {
      c2 = substr(s, i + 1, 1)
      if (c2 == c || (c == "|" && c2 == "&")) i++
      end_seg(c == "|" && c2 != "|"); continue
    }
    if (c == "(" || c == ")") { end_seg(c == ")"); continue }
    W = W c; INW = 1
  }
  end_seg(0)
  for (k = 1; k <= nhd; k++) put_body(k, "")
  r = OUT
  for (k = 1; k <= nsub; k++) r = r tokenize(sub_[k])
  return r
}

# ---------- classifier ----------
function base(w,   p) { p = w; sub(/.*\//, "", p); return p }
function join(arr, from, to,   r, k) {
  r = ""
  for (k = from; k <= to; k++) if (substr(arr[k], 1, 1) != "\002") r = r (r == "" ? "" : " ") arr[k]
  return r
}
function bodies(arr, nw, depth,   k) {
  for (k = 1; k <= nw; k++) if (substr(arr[k], 1, 2) == HD || substr(arr[k], 1, 2) == HS)
    classify(tokenize(substr(arr[k], 3)), depth + 1)
}
function find(kind, rule, what) {
  gsub(/[\t\n]/, " ", what)
  if (kind == "ASK") print "ASK" WS rule WS what
  else print kind WS what
}
function classify(segs, depth,   ns, sg, q, w, nw, i, c, cmd, sub1, k, a2, m, url, body, inl, ifm, data, x) {
  if (depth > 6) return
  ns = split(segs, sg, SSRE)
  for (q = 1; q <= ns; q++) {
    if (sg[q] == "") continue
    nw = split(sg[q], w, WSRE)
    i = 1
    # skip what only wraps the command: assignments, keywords, sudo, env...
    while (i <= nw) {
      c = base(w[i])
      if (w[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/) { i++; continue }
      if (c ~ /^(!|[{]|[}]|if|then|else|elif|do|while|until|time|command|builtin|exec|nohup)$/) { i++; continue }
      if (c == "sudo" || c == "doas") {
        i++
        while (i <= nw && w[i] ~ /^-/) {
          if (w[i] == "--") { i++; break }
          if (w[i] ~ /^-[ugpChrtUD]$/ || w[i] ~ /^--(user|group|prompt|close-from|host|role|type|other-user|chdir)$/) i++
          i++
        }
        continue
      }
      if (c == "env") {
        i++
        while (i <= nw && (w[i] ~ /^-/ || w[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/)) {
          if (w[i] ~ /^-[uCS]$/) i++
          i++
        }
        continue
      }
      if (c == "nice" || c == "ionice" || c == "stdbuf" || c == "xargs" || c == "systemd-run" || c == "watch") {
        i++
        while (i <= nw && w[i] ~ /^-/) {
          if (w[i] ~ /^-[nNcpuIdLsEa]$/ || w[i] ~ /^--(property|unit|setenv|uid|gid|interval|max-args|max-procs|delimiter|arg-file)$/) i++
          i++
        }
        continue
      }
      if (c == "timeout") {
        i++
        while (i <= nw && w[i] ~ /^-/) { if (w[i] ~ /^-[sk]$/) i++; i++ }
        i++   # the duration
        continue
      }
      break
    }
    if (i > nw) continue
    cmd = base(w[i]); sub1 = (i + 1 <= nw) ? w[i + 1] : ""

    if (cmd == "qm" || cmd == "pct") {
      if (sub1 in PASK) find("ASK", "backup", cmd " " sub1)
      if (sub1 in PWRITE) find("WRITE", "", cmd " " sub1)
      if (cmd == "pct" && sub1 == "restore") restore_force(w, nw, i + 2, cmd " restore --force")
      if ((cmd == "pct" && sub1 == "exec") || (cmd == "qm" && sub1 == "guest" && w[i + 2] == "exec")) {
        # pct exec ID [options] [--] command...: the words after ID are already
        # one argument each, quotes resolved; classify them as they are
        # (joining and splitting them again would lose sh -c "a b").
        k = (cmd == "pct") ? i + 3 : i + 4
        while (k <= nw && w[k] ~ /^-./ && w[k] != "--") k += (w[k] ~ /=/) ? 1 : 2
        if (k <= nw && w[k] == "--") k++
        if (k <= nw) classify(words(w, k, nw), depth + 1)
      }
      continue
    }
    if (cmd == "qmrestore") { restore_force(w, nw, i + 1, "qmrestore --force"); continue }
    if (cmd == "pvesm") { if (sub1 == "free") find("ASK", "backup", "pvesm free"); continue }
    if (cmd == "pvesh") {
      if (sub1 == "delete") find("ASK", "backup", "pvesh delete")
      else if (sub1 == "create")
        for (k = i + 2; k <= nw; k++) if (w[k] ~ ROLLBACK_PATH) { find("ASK", "backup", "pvesh create .../rollback"); break }
      continue
    }
    if (cmd == "pveum") {
      for (k = i + 1; k <= nw; k++) if (w[k] ~ /^(delete|remove|del|userdel|groupdel|roledel|acldel)$/) { find("ASK", "access", "pveum " join(w, i + 1, k)); break }
      continue
    }
    if (cmd == "vzdump") {
      for (k = i + 1; k <= nw; k++)
        if ((w[k] ~ /^--?remove$/ && w[k + 1] ~ /^(1|yes|true|on)$/) || w[k] ~ /^--?remove=(1|yes|true|on)$/) { find("ASK", "prune", "vzdump --remove 1"); break }
      continue
    }
    # Tailscale: the name inside the macOS app
    if (cmd == "tailscale" || cmd == "Tailscale") {
      for (k = i + 1; k <= nw && w[k] ~ /^-/; k++) if (w[k] == "--socket") k++
      if (w[k] == "down" || w[k] == "logout") find("ASK", "lockout", "tailscale " w[k])
      else if (w[k] == "up") {
        for (m = k + 1; m <= nw; m++) if (w[m] == "--reset" || w[m] ~ /^--reset=(true|1)$/) { find("ASK", "lockout", "tailscale up --reset"); break }
      }
      continue
    }
    if (cmd == "curl") { curl_check(w, nw, i); continue }
    if (cmd == "ssh") {
      k = ssh_opts(w, nw, i + 1)
      # w[k] is the host. OpenSSH reads options after the host too
      # (ssh pve -t qm destroy 100), up to the first other word.
      m = ssh_opts(w, nw, k + 1)
      for (; m <= nw && substr(w[m], 1, 1) == "\002"; m++) ;
      # ssh joins the remote words with spaces and the remote shell splits
      # them again, so joining and tokenizing here is what really runs.
      if (m <= nw) classify(tokenize(join(w, m, nw)), depth + 1)
      bodies(w, nw, depth)
      continue
    }
    if (cmd ~ /^(bash|sh|zsh|dash|ksh)$/) {
      a2 = 0
      for (k = i + 1; k <= nw; k++) {
        if (substr(w[k], 1, 1) == "\002") continue
        if (w[k] == "--") continue
        if (w[k] ~ /^[-+]o$/) { k++; continue }
        if (w[k] ~ /^-/) { if (w[k] !~ /^--/ && w[k] ~ /c/) a2 = 1; continue }
        break
      }
      if (a2 && k <= nw) classify(tokenize(w[k]), depth + 1)
      else if (k > nw) bodies(w, nw, depth)
      continue
    }
    # eval, like ssh, joins its arguments and parses the result again.
    if (cmd == "eval") { classify(tokenize(join(w, i + 1, nw)), depth + 1); continue }
  }
}
# words(arr, from, to): arr[from..to] as one segment for classify(), each
# word kept whole (here-document bodies included)
function words(arr, from, to,   r, k) {
  r = arr[from]
  for (k = from + 1; k <= to; k++) r = r WS arr[k]
  return r SS
}
# ssh_opts(w, nw, k): index of the first word from k on that is neither an
# ssh option nor an option value
function ssh_opts(w, nw, k,   x) {
  for (; k <= nw; k++) {
    if (substr(w[k], 1, 1) == "\002") continue
    if (w[k] == "--") return k + 1
    if (w[k] !~ /^-/) return k
    x = substr(w[k], 2)
    while (x != "") {
      if (index("BbcDEeFIiJLlmOopQRSWw", substr(x, 1, 1))) { if (length(x) == 1) k++; break }
      x = substr(x, 2)
    }
  }
  return k
}
function restore_force(w, nw, from, what,   k) {
  for (k = from; k <= nw; k++)
    # Proxmox takes long options with one dash or two
    if ((w[k] ~ /^--?force$/ && w[k + 1] !~ /^(0|no|false|off)$/) || w[k] ~ /^--?force=(1|yes|true|on)$/) { find("ASK", "backup", what); return }
}
# curl_opt(option, value): what one curl option says about the request
function curl_opt(o, v) {
  if (o == "X" || o == "request") { C_METHOD = v; return }
  if (o == "H" || o == "header") { if (tolower(v) ~ /^if-match:/) C_IFM = 1; return }
  if (o == "url") { C_URL = C_URL " " v; return }
  if (o == "T" || o == "upload-file") { C_DATA = 1; C_PUT = 1; C_BODY = v; return }
  if (o == "d" || o ~ /^data/ || o == "json") {
    C_DATA = 1
    if (o != "data-raw" && substr(v, 1, 1) == "@" && v != "@-") C_BODY = substr(v, 2)
    else C_INL = 1
    return
  }
  if (o == "F" || o ~ /^form/) { C_DATA = 1; C_INL = 1 }
}
function curl_check(w, nw, i,   k, a, x, c, o, v, e, method, url, getm, parts) {
  C_METHOD = ""; C_URL = ""; C_BODY = ""; C_INL = 0; C_IFM = 0; C_DATA = 0; C_PUT = 0; getm = 0
  for (k = i + 1; k <= nw; k++) {
    a = w[k]
    if (substr(a, 1, 1) == "\002") continue
    if (a == "--") { for (k++; k <= nw; k++) C_URL = C_URL " " w[k]; break }
    if (substr(a, 1, 2) == "--") {
      # --name value, or --name=value
      o = substr(a, 3); v = ""; e = index(o, "=")
      if (e) { v = substr(o, e + 1); o = substr(o, 1, e - 1) }
      if (o == "get") getm = 1
      else if (o in CLONG) { if (!e) v = w[++k]; curl_opt(o, v) }
      continue
    }
    if (a ~ /^-./) {
      # short options, alone or combined (-sSX DELETE, -sSd@file, -XDELETE):
      # the first one that takes a value gets the rest of the word, or the
      # next word when it is the last letter
      x = substr(a, 2)
      while (x != "") {
        c = substr(x, 1, 1); x = substr(x, 2)
        if (c == "G") getm = 1
        if (index(CSHORT, c)) { v = (x == "") ? w[++k] : x; curl_opt(c, v); break }
      }
      continue
    }
    if (a ~ /^[a-z]+:\/\// || a ~ /\/api/) C_URL = C_URL " " a
  }
  method = toupper(C_METHOD); url = C_URL
  if (method == "") method = C_PUT ? "PUT" : (C_DATA && !getm) ? "POST" : "GET"
  if (method == "DELETE" && url ~ /\/api2\/json\/nodes\/[^\/ ]+\/(qemu|lxc)\/([0-9]+|[$][^\/?# ]+)([\/?#]| |$)/)
    find("ASK", "backup", "DELETE on a guest through the Proxmox API")
  if (method == "DELETE" && url ~ /\/api2\/json\/nodes\/[^\/ ]+\/storage\/[^\/ ]+\/content\/[^ ]/)
    find("ASK", "prune", "DELETE on storage content through the Proxmox API")
  if (method == "POST" && url ~ /\/api2\/json\//) {
    for (k = split(url, parts, " "); k >= 1; k--) {
      v = parts[k]; sub(/[?#].*/, "", v); sub(/.*\/api2\/json/, "", v)
      if (v ~ ROLLBACK_PATH) { find("ASK", "backup", "snapshot rollback through the Proxmox API"); break }
    }
  }
  if ((method == "POST" || method == "PUT") && url ~ /\/tailnet\/[^\/? ]+\/acl([?#][^ ]*)?( |$)/) {
    v = C_INL ? "" : C_BODY
    gsub(/[\t\n]/, " ", v)
    print "ACL" WS v WS C_IFM
  }
}
'

FINDINGS="$(GUARD_SRC="$CMD" LC_ALL=C awk "$AWK_PROG" </dev/null 2>/dev/null)" || FINDINGS=""
[ -n "$FINDINGS" ] || exit 0

# ── decide ─────────────────────────────────────────────────────────────
WRITES=""; NWRITES=0; REASONS=""
add_reason() { case "$REASONS" in *"$1"*) ;; *) REASONS="${REASONS:+${REASONS}
}$1" ;; esac; }

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi 2>/dev/null | awk '{print $1}'
}
VALIDATED_DIR="${TMPDIR:-/tmp}"; VALIDATED_DIR="${VALIDATED_DIR%/}/claude-homelab/validated"

check_acl() { # $1 = body file as written (empty: inline body), $2 = 1 if If-Match was sent
  local f="$1" path sum
  if [ -z "$f" ]; then
    add_reason "tailscale-ops (policy apply): the body is inline or on stdin, so validate-policy.sh cannot have checked it. Write the policy to a file and validate that file first."
  else
    case "$f" in
      /*) path="$f" ;;
      \~/*) path="${HOME}/${f#\~/}" ;;
      *) path="${HOOK_CWD:-.}/${f}" ;;
    esac
    if [ ! -f "$path" ]; then
      add_reason "tailscale-ops (policy apply): the policy file ${f} is not readable from here, so its validation cannot be checked. Run validate-policy.sh on it first."
    else
      sum="$(sha256_of "$path")"
      if [ -z "$sum" ] || [ -z "$(find "${VALIDATED_DIR}/${sum}" -mmin -30 2>/dev/null)" ]; then
        add_reason "tailscale-ops (policy apply): ${f} has not passed validate-policy.sh in the last 30 minutes (or changed since). Validate this exact file first."
      fi
    fi
  fi
  [ "$2" = 1 ] || add_reason "tailscale-ops (policy apply): no If-Match header. Send the ETag from GET /acl so a concurrent edit is not overwritten."
}

while IFS="$(printf '\037')" read -r kind a b _; do
  case "$kind" in
    WRITE) NWRITES=$((NWRITES + 1)); WRITES="${WRITES:+${WRITES}, }${a}" ;;
    ASK)
      case "$a" in
        backup)  add_reason "proxmox-ops (${b}): confirm a backup or snapshot of this guest exists and was checked." ;;
        prune)   add_reason "proxmox-ops (${b}): this deletes older backups; confirm the ones it removes are not the only good copy." ;;
        access)  add_reason "proxmox-ops (${b}): removing a user, token or permission can lock you out of the API; confirm another admin login works." ;;
        lockout) add_reason "tailscale-ops (${b}): this can cut the connection used to reach the node; confirm another way in (console, LAN, physical access) is ready." ;;
      esac ;;
    ACL) check_acl "$a" "$b" ;;
  esac
done <<<"$FINDINGS"

if [ "$NWRITES" -ge 2 ]; then
  echo "proxmox-ops: one write per command: split it (found ${WRITES}). Run each write alone and check its result before the next." >&2
  exit 2
fi

if [ -n "$REASONS" ]; then
  jq -n --arg r "$REASONS" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}}'
fi
exit 0
