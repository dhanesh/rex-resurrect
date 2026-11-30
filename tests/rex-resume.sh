#!/bin/bash
# rex-resurrect next to Rex's own program resume (Rex 0.1.0-preview.24 and
# later), against a throwaway Rex server. Linux only (reads /proc); skips on a
# Rex without program resume.
#   tests/rex-resume.sh
# A small wrapper (the example from Rex's Program Resume Protocol docs) makes
# `top` and `less` report themselves to Rex, as Claude Code does through
# Rex's hook. Checks that rex-resurrect
#   * leaves a program Rex resumed alone (no second copy),
#   * leaves a program that reported to Rex, but that Rex's rules don't
#     resume, as a shell, as the user's Rex rules say,
#   * still reopens a program that never reported,
#   * never types a command into a pane that is busy when the user answers.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[ -d /proc/self ] || { echo "needs /proc (Linux); skipping"; exit 0; }
command -v top >/dev/null && command -v less >/dev/null || { echo "needs top and less; skipping"; exit 0; }
T=$(mktemp -d /tmp/rrr.XXXXXX) || exit 1  # short: unix socket paths are limited to ~104 bytes
export REX_SERVER="unix://$T/s.sock"
export XDG_STATE_HOME=$T/state XDG_CONFIG_HOME=$T/config
export REX_RESURRECT_REX=$(command -v rex)
unset REX_BLOCK REX_SESSION REX_CLIENT
STATE=$XDG_STATE_HOME/rex-resurrect

PASS=0 FAIL=0
ok()   { PASS=$((PASS + 1)); echo "  ✓ $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "  ✗ $*"; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
X() { rex --autostart=false "$@"; }
jq_() { python3 -I -c "import json,sys; d=json.load(sys.stdin); print($1)"; }
wait_for() { local n=$(( $1 * 4 )); shift; for ((i = 0; i < n; i++)); do "$@" >/dev/null 2>&1 && return 0; sleep 0.25; done; return 1; }

server_pid="" daemon_pid=""
start_server() {
  rex server run --listen "$REX_SERVER" --state-dir "$T/server-state" --config "$T/init.lua" >>"$T/server.log" 2>&1 &
  server_pid=$!
  wait_for 10 X server status || { echo "server did not start"; exit 1; }
  X server status | grep -qF "$T/s.sock" || { echo "not the test server"; exit 1; }
}
stop_server() { [ -n "$server_pid" ] && kill "$server_pid" 2>/dev/null; wait "$server_pid" 2>/dev/null; server_pid=""; }
start_daemon() { rex --autostart=false do "$ROOT/resurrect/daemon.lua" --all >>"$T/daemon.log" 2>&1 & daemon_pid=$!; }
restart() { sleep 2.5; stop_server; wait_for 5 bash -c "! kill -0 $daemon_pid"; start_server; start_daemon; }
cleanup() {
  [ -n "$daemon_pid" ] && kill "$daemon_pid" 2>/dev/null; stop_server
  if [ "$FAIL" -eq 0 ]; then rm -rf "$T"; else echo "kept for inspection: $T"; fi
}
trap cleanup EXIT

# How many processes named $2 run under the shell of pane $1.
count_in() {
  local shell; shell=$(X block call -s "$SID" -b "$1" process 2>/dev/null | jq_ '(d.get("child") or {}).get("pid") or 0')
  python3 -I - "$shell" "$2" <<'PY'
import os, sys
root, name = int(sys.argv[1]), sys.argv[2]
parent, comm = {}, {}
for p in os.listdir("/proc"):
    if not p.isdigit(): continue
    try:
        stat = open(f"/proc/{p}/stat").read()
        parent[int(p)] = int(stat.rsplit(")", 1)[1].split()[1])
        comm[int(p)] = stat.split("(", 1)[1].rsplit(")", 1)[0]
    except OSError: pass
def under(p):
    while p > 1:
        p = parent.get(p, 0)
        if p == root: return True
    return False
print(sum(1 for p, c in comm.items() if c == name and under(p)))
PY
}
has() { [ "$(count_in "$1" "$2")" = "$3" ]; }
fg_is() { X block call -s "$SID" -b "$1" process 2>/dev/null | jq_ '(d.get("foreground") or {}).get("argv0") or ""' | grep -q "$2"; }
run() { X send -s "$SID" -b "$1" "$2" && X send-key -s "$SID" -b "$1" enter; }

mkdir -p "$T/bin" "$XDG_CONFIG_HOME/rex"
cat >"$T/bin/resume-wrap" <<'EOF'
#!/bin/sh
# Reports "$@" to Rex as the resume command of the program it becomes. The
# report is sent after the exec, so that Rex finds the program, not this
# script, under the reported pid. It comes seconds later, as Claude Code's hook
# does: after rex-resurrect has already looked at the pane once.
if [ -n "$OSC7577_TOKEN" ]; then
  args=$(for a in "$@"; do printf '%s' "$a" | base64 | tr -d '\n'; echo; done | paste -sd, -)
  body=$(printf 'pid=%s:time=%s:argv=%s' "$$" "$(date +%s)" "$args")
  mac=$(printf '%s:%s' "$body" "$OSC7577_TOKEN" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -c1-64)
  ( sleep 4; printf '\033]7577;%s:mac=%s\033\\' "$body" "$mac" > /dev/tty ) &
fi
unset OSC7577_TOKEN
exec "$@"
EOF
chmod +x "$T/bin/resume-wrap"
W=$T/bin/resume-wrap
cat >"$T/init.lua" <<EOF
package.path = "$ROOT/?.lua;" .. package.path
pcall(function() require("resurrect.actions").setup() end)
-- Rex resumes a reported plain \`top\`. Nothing trusts \`less\`.
rex.set("resume.trust.top", { command = { "top" } })
EOF
cat >"$XDG_CONFIG_HOME/rex/resurrect-config.lua" <<'EOF'
return { min_save_interval = 1, save_debounce = 0.5, settle_delay = 2, confirm_interval = 1 }
EOF

start_server
start_daemon
SID=$(X new resume -c /tmp --json | jq_ 'd["session_id"]')
A=$(X block ls -s "$SID" --json | jq_ 'd["blocks"][0]["block_id"]')
if X block call -s "$SID" -b "$A" program_resume_records 2>&1 | grep -q 'no method'; then
  echo "Rex $(rex version | head -1) has no program resume; skipping"; exit 0
fi
ids() { X block ls -s "$SID" --json | jq_ '"\n".join(b["block_id"] for b in d["blocks"])'; }
X split -s "$SID" -b "$A" --split=right -c /etc >/dev/null
B=$(ids | grep -v "$A" | head -1)
X split -s "$SID" -b "$B" --split=below -c /etc >/dev/null
C=$(ids | grep -v -e "$A" -e "$B" | head -1)
echo "rex: $(rex version | head -1)"

echo "1. Three programs: one Rex resumes, one Rex was told about but doesn't trust, one only we know"
sleep 1.5
# By name on PATH: typed by its full path, Rex 0.1.0-preview.25 can't read how
# the program was started (untrusted, launch_unreadable).
for b in "$A" "$B"; do run "$b" "export PATH=$T/bin:\$PATH"; done
sleep 0.5
run "$A" "resume-wrap top"
run "$B" "resume-wrap less hosts"
run "$C" "less hosts"
check "top running in pane A" wait_for 10 fg_is "$A" top
check "less running in panes B and C" wait_for 10 bash -c "rex --autostart=false block call -s $SID -b $C process | grep -q '\"argv0\":\"less\"'"
records() { X block call -s "$SID" -b "$1" program_resume_records; }
check "Rex trusts pane A's report" wait_for 10 bash -c "rex --autostart=false block call -s $SID -b $A program_resume_records | grep -q '\"trusted\":true'"
check "Rex has pane B's report, untrusted" bash -c "rex --autostart=false block call -s $SID -b $B program_resume_records | grep -q 'untrusted_reason'"
check "snapshot marks A and B as reported to Rex, not C" wait_for 15 python3 -I -c '
import json,sys
s=json.load(open(sys.argv[1]))
progs=[]
def walk(n):
    if not isinstance(n,dict): return
    if "block" in n: progs.append(n["block"].get("program") or {})
    sp=n.get("split") or {}
    walk(sp.get("before")); walk(sp.get("after"))
for ses in s["sessions"]:
    for w in ses["windows"]: walk(w["layout"])
got=sorted((p.get("key"), bool(p.get("rex"))) for p in progs if p)
sys.exit(got != [("less", False), ("less", True), ("top", True)])' "$STATE/last.json"

echo "2. Rex restarts (clean stop); on_restart = ask"
restart
check "Rex resumed top in pane A" wait_for 15 fg_is "$A" top
# The prompt (a floating pane, here in the restored session) appears a moment
# after the server starts.
prompt_ids() {
  local s
  for s in $(X session ls --json 2>/dev/null | jq_ '" ".join(x["session_id"] for x in d["sessions"])'); do
    PB=$(X block ls -s "$s" --json 2>/dev/null | jq_ '([b["block_id"] for b in d["blocks"] if b.get("label")=="rex-resurrect"] or [""])[0]')
    [ -n "$PB" ] && { PSID=$s; return 0; }
  done
  return 1
}
PSID="" PB=""
check "restore prompt offered" wait_for 15 prompt_ids
prompt_ids
wait_for 10 bash -c "rex --autostart=false capture -s '$PSID' -b '$PB' --trim | grep -q 'Restore now'"
screen=$(X capture -s "$PSID" -b "$PB" --trim 2>/dev/null)
check "  it offers only pane C's less" bash -c "grep -q 'less hosts' <<<\"\$0\" && ! grep -q ' top ' <<<\"\$0\" && [ \$(grep -c 'less hosts' <<<\"\$0\") = 1 ]" "$screen"
check "  and says Rex decides about 2 programs" grep -q "Rex's own program resume decides about 2 programs" <<<"$screen"
# Before answering, the user starts something else in pane C.
run "$C" "top"
check "user's top running in pane C" wait_for 10 fg_is "$C" top
X send -s "$PSID" -b "$PB" 'y' && X send-key -s "$PSID" -b "$PB" enter
# The prompt shows what it did for a moment, then closes. Answering builds a
# fresh plan, which already leaves the busy pane out; the busy-pane check in
# relaunch covers the moment between that plan and typing.
check "  restore leaves the busy pane out" wait_for 4 bash -c "rex --autostart=false capture -s '$PSID' -b '$PB' --trim | grep -qE 'Nothing to restore|skipped, the pane is busy'"
sleep 3
check "pane A: exactly one top" has "$A" top 1
check "pane B: left as a shell, as Rex's rules say (no less)" has "$B" less 0
check "pane C: busy pane not typed into" bash -c "! rex --autostart=false capture -s $SID -b $C --trim | grep -q 'less hosts'"
check "  its top still running, no less started" bash -c "[ \"\$(rex --autostart=false block call -s $SID -b $C process | python3 -I -c 'import json,sys; print(json.load(sys.stdin)[\"foreground\"][\"argv0\"])')\" = top ]"

echo "3. With pane C free, a later restart reopens its program"
run "$C" "q"
sleep 1
run "$C" "less hosts"
check "less running in pane C again" wait_for 10 fg_is "$C" less
X block call -s "$SID" -b "$A" process >/dev/null
sleep 2
cat >"$XDG_CONFIG_HOME/rex/resurrect-config.lua" <<'EOF'
return { on_restart = "auto", min_save_interval = 1, save_debounce = 0.5, settle_delay = 2, confirm_interval = 1 }
EOF
restart
check "pane C: less reopened by rex-resurrect" wait_for 15 fg_is "$C" less
check "pane A: exactly one top" wait_for 10 has "$A" top 1
check "pane B: still a shell" has "$B" less 0

echo "4. Saver log"
check "no errors or warnings from the plugin" sh -c "! grep -E '^(error|warn): \\[resurrect\\]' '$T/daemon.log'"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || { echo "--- daemon log"; tail -20 "$T/daemon.log"; echo "--- server log"; grep -i resum "$T/server.log" | tail -8; }
[ "$FAIL" -eq 0 ]
