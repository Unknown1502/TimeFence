#!/bin/sh
# probe_remote.sh, version 2 (remediation sprint 1).  PREPARED, NOT EXECUTED ON ANY TARGET.
# Guest-side wrapper for ONE run of timer_probe2 or c4_matrix.  TimeFence-free: starts no daemon, never opens /dev/timefence.
# Replaces the pre-v2 wrapper (sha256 c8b7f6cf...35e9), whose
# stale-process test matched the wrapper's own command line ("sh .../probe_remote.sh timer_probe2 ...").
#
# usage: sh /tmp/tf-blocker/probe_remote.sh <timer_probe2|c4_matrix> <label> <limit_s 20..600> /tmp/tf-blocker/out/<label> [tool args]
#        (internal) sh /tmp/tf-blocker/probe_remote.sh --watchdog <prefix> <polls> <tool>
#
# Process identity (function pscan): reads `pidin ar` output (header "pid Arguments", then "<pid> <argv...>").
#   A process is a PROBE when the basename of its argv[0] is exactly timer_probe2 or c4_matrix, and a TIMEFENCE process
#   when that basename is exactly timefenced, tf_hog, tf_periodic or tf_ipc.  Later arguments are never searched, so the
#   wrapper ("sh .../probe_remote.sh timer_probe2 ...", argv[0] = sh) and unrelated text cannot match.
#   The listing is UNUSABLE (fail-closed: the run is refused, or the watchdog does not signal) when: pidin fails, the file
#   is missing, there is no header, no process line, a line without a leading pid, no pid 1, a pid without arguments,
#   or a duplicated pid.
#   Limitations: a probe started through an interpreter or under another file name is not recognised; argv[0] is what
#   the process reports, not a verified executable path.
#
# Safety, in order:
#   1. refuses an unknown tool, a label outside [A-Za-z0-9_-] or longer than 47, a limit outside 20..600, an output
#      directory other than /tmp/tf-blocker/out/<label>, an existing output directory, tool arguments outside [A-Za-z0-9_.-]
#   2. refuses to start if the process listing is unusable (exit 6), a probe process exists (exit 4), a TimeFence process
#      or /dev/timefence exists (exit 5)
#   3. starts the priority-55 watchdog FIRST and waits up to 5 s for its ready file; if it is not ready and alive, the
#      probe is never started (WATCHDOG_START_FAILED, exit 7)
#   4. the watchdog fires after ceil((limit+10)/5) polls of 5 s (>= limit+10 s); before signalling it re-reads pidin ar
#      and sends SIGKILL only if the recorded PID is still listed with the recorded tool as argv[0] basename; otherwise it
#      signals nothing and leaves a note
#   5. the tool has its own alarm(limit) and loop deadline; after the run the listing is checked again
# It never kills by name, never reboots, never touches the network, never changes a system setting.
BASE=/tmp/tf-blocker
DEVTF=/dev/timefence

pscan() {
  awk '
  function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
  {
    line = $0; sub(/\r$/, "", line)
    if (line ~ /^[ \t]*$/) next
    if (!hdr) {
      if (trim(line) ~ /^pid[ \t]+Arguments$/) { hdr = 1 } else { nohdr = 1 }
      next
    }
    if (line !~ /^[ \t]*[0-9]+([ \t]|$)/) { bad++; next }
    s = line; sub(/^[ \t]+/, "", s)
    pid = s; sub(/[ \t].*$/, "", pid)
    rest = s; sub(/^[0-9]+/, "", rest); rest = trim(rest)
    n++
    if (pid == "1") pid1 = 1
    if (seen[pid]++) dup++
    if (rest == "") { unk++; un = un (un == "" ? "" : ",") pid; next }
    a0 = rest; sub(/[ \t].*$/, "", a0)
    b = a0; sub(/^.*\//, "", b)
    if (b == "timer_probe2" || b == "c4_matrix") pr = pr (pr == "" ? "" : ",") pid ":" b
    else if (b == "timefenced" || b == "tf_hog" || b == "tf_periodic" || b == "tf_ipc") tf = tf (tf == "" ? "" : ",") pid ":" b
  }
  END {
    if (!hdr) st = (nohdr ? "MALFORMED_NOHEADER" : "EMPTY")
    else if (n == 0) st = "EMPTY"
    else if (bad > 0) st = "MALFORMED_LINES"
    else if (!pid1) st = "MALFORMED_NO_PID1"
    else if (dup > 0 || unk > 0) st = "AMBIGUOUS"
    else st = "OK"
    printf "STATUS=%s PROBES=%s TF=%s UNIDENT=%s\n", st, (pr == "" ? "-" : pr), (tf == "" ? "-" : tf), (un == "" ? "-" : un)
  }'
}

# field VALUE-OF-KEY from a pscan result line: field "<result>" PROBES
field() {
  printf '%s\n' "$1" | awk -v key="$2" '
    {
      for (i = 1; i <= NF; i++) {
        split($i, part, "=")
        if (part[1] == key) {
          print substr($i, length(key) + 2)
          exit
        }
      }
    }'
}

# listing FILE: runs pidin ar into FILE and prints the pscan line ("STATUS=PIDIN_FAILED_rc<N> ..." on failure)
listing() {
  pidin ar > "$1" 2>&1
  lrc=$?
  if [ $lrc -ne 0 ]; then echo "STATUS=PIDIN_FAILED_rc$lrc PROBES=- TF=- UNIDENT=-"; return; fi
  pscan < "$1"
}

# ---------------------------------------------------------------- watchdog mode
if [ "${1:-}" = "--watchdog" ]; then
  [ $# -eq 4 ] || exit 2
  WP=$2; WN=$3; WTOOL=$4
  case "$WP" in "$BASE"/out/*) ;; *) exit 2 ;; esac
  case "$WP" in *..*) exit 2 ;; esac
  case "$WN" in ''|*[!0-9]*) exit 2 ;; esac
  case "$WTOOL" in timer_probe2|c4_matrix) ;; *) exit 2 ;; esac
  # a watchdog whose sleep does not work would fire at once: prove sleep works before declaring readiness
  sleep 1 || exit 3
  echo "watchdog_pid=$$ polls=$WN tool=$WTOOL" > "$WP.wd_ready" || exit 3
  n=0
  while [ $n -lt "$WN" ]; do
    sleep 5 || { echo "WD_SLEEP_FAILED" > "$WP.watchdog_note"; exit 0; }
    [ -e "$WP.wdstop" ] && exit 0
    n=$((n + 1))
  done
  if [ ! -r "$WP.probe_pid" ]; then echo "WD_NO_TARGET" > "$WP.watchdog_note"; exit 0; fi
  read TPID TTOOL < "$WP.probe_pid"
  case "$TPID" in ''|*[!0-9]*) echo "WD_BAD_PID_FILE" > "$WP.watchdog_note"; exit 0 ;; esac
  [ "$TTOOL" = "$WTOOL" ] || { echo "WD_TOOL_MISMATCH" > "$WP.watchdog_note"; exit 0; }
  res=$(listing "$WP.wd_procs.txt")
  case "$res" in
    "STATUS=OK "*) ;;
    *) echo "WD_IDENTITY_UNVERIFIABLE $res" > "$WP.watchdog_note"; exit 0 ;;
  esac
  case ",$(field "$res" PROBES)," in
    *",$TPID:$TTOOL,"*)
      kill -9 "$TPID"
      echo "fired pid=$TPID tool=$TTOOL" > "$WP.watchdog_fired" ;;
    *) echo "WD_TARGET_GONE_OR_NOT_THE_PROBE pid=$TPID" > "$WP.watchdog_note" ;;
  esac
  exit 0
fi

# ---------------------------------------------------------------- main
[ $# -ge 4 ] || { echo "usage: probe_remote.sh <tool> <label> <limit> /tmp/tf-blocker/out/<label> [args]" >&2; exit 2; }
TOOL=$1; LABEL=$2; LIMIT=$3; OUT=$4
shift 4
case "$TOOL" in timer_probe2|c4_matrix) ;; *) echo "unknown tool" >&2; exit 2 ;; esac
case "$LABEL" in ''|*[!A-Za-z0-9_-]*) echo "bad label" >&2; exit 2 ;; esac
[ ${#LABEL} -le 47 ] || { echo "label longer than 47" >&2; exit 2; }
case "$LIMIT" in ''|*[!0-9]*) echo "bad limit" >&2; exit 2 ;; esac
{ [ "$LIMIT" -ge 20 ] && [ "$LIMIT" -le 600 ]; } || { echo "limit out of range" >&2; exit 2; }
[ "$OUT" = "$BASE/out/$LABEL" ] || { echo "output directory must be $BASE/out/$LABEL" >&2; exit 2; }
for a in "$@"; do case "$a" in ''|*[!A-Za-z0-9_.-]*) echo "bad tool argument" >&2; exit 2 ;; esac; done
BIN=$BASE/$TOOL
[ -x "$BIN" ] || { echo "missing binary $BIN" >&2; exit 2; }
[ -r "$0" ] || { echo "cannot re-read wrapper $0 for the watchdog" >&2; exit 2; }
[ ! -e "$OUT" ] || { echo "OUT_DIR_EXISTS $OUT (choose a new label)" >&2; exit 8; }
mkdir -p "$OUT" || exit 3
P="$OUT/$LABEL"
{ echo "wrapper=probe_remote.sh v2 (remediation_sprint_1)"; echo "label=$LABEL"; echo "tool=$TOOL"; echo "args=$*"; date -u +start_utc=%Y-%m-%dT%H:%M:%SZ; uname -a; pidin info; echo "processor_lines=$(pidin info | grep -c '^Processor')"; id; } > "$P.identity.txt" 2>&1

res=$(listing "$P.procs_before.txt")
echo "scan_before $res" > "$P.scan.txt"
case "$res" in
  "STATUS=OK "*) ;;
  *) echo "PROCESS_LISTING_UNUSABLE $res" > "$P.status"; exit 6 ;;
esac
pp=$(field "$res" PROBES); tp=$(field "$res" TF)
[ "$pp" = "-" ] || { echo "STALE_PROBE_PROCESS $pp" > "$P.status"; exit 4; }
[ "$tp" = "-" ] || { echo "TIMEFENCE_PROCESS_PRESENT $tp" > "$P.status"; exit 5; }
if [ -e "$DEVTF" ]; then echo DEV_TIMEFENCE_PRESENT > "$P.status"; exit 5; fi

STOP="$P.wdstop"
rm -f "$STOP" "$P.watchdog_fired" "$P.watchdog_note" "$P.wd_ready" "$P.probe_pid"
POLLS=$(( (LIMIT + 10 + 4) / 5 ))
on -p 55 sh "$0" --watchdog "$P" "$POLLS" "$TOOL" > "$P.watchdog_out.txt" 2>&1 &
WD=$!
i=0
while [ ! -e "$P.wd_ready" ] && [ $i -lt 5 ]; do sleep 1; i=$((i + 1)); done
if [ ! -e "$P.wd_ready" ] || ! kill -0 "$WD" 2>/dev/null; then
  touch "$STOP"
  { echo "WATCHDOG_START_FAILED wd_pid=$WD"; cat "$P.watchdog_out.txt" "$P.watchdog_note" 2>/dev/null; } > "$P.status"
  exit 7
fi
echo "watchdog_pid=$WD polls=$POLLS" > "$P.pids.txt"

if [ "$TOOL" = timer_probe2 ]; then
  "$BIN" --label "$LABEL" --limit "$LIMIT" "$@" > "$P.raw.txt" 2> "$P.stderr.txt" &
else
  "$BIN" --limit "$LIMIT" "$@" > "$P.raw.txt" 2> "$P.stderr.txt" &
fi
PID=$!
echo "$PID $TOOL" > "$P.probe_pid"
echo "probe_pid=$PID" >> "$P.pids.txt"
wait "$PID"
RC=$?
touch "$STOP"
wait "$WD" 2>/dev/null
echo "exit_code=$RC" > "$P.status"
[ -e "$P.watchdog_fired" ] && echo "WATCHDOG_FIRED $(cat "$P.watchdog_fired")" >> "$P.status"
[ -e "$P.watchdog_note" ] && echo "WATCHDOG_NOTE $(cat "$P.watchdog_note")" >> "$P.status"
sleep 1
res=$(listing "$P.procs_after.txt")
echo "scan_after $res" >> "$P.scan.txt"
case "$res" in
  "STATUS=OK "*)
    pp=$(field "$res" PROBES); tp=$(field "$res" TF)
    [ "$pp" = "-" ] || echo "CLEANUP_FAIL_probe_process_alive $pp" >> "$P.status"
    [ "$tp" = "-" ] || echo "TIMEFENCE_PROCESS_APPEARED $tp" >> "$P.status" ;;
  *) echo "CLEANUP_FAIL_process_listing_unusable $res" >> "$P.status" ;;
esac
date -u +end_utc=%Y-%m-%dT%H:%M:%SZ >> "$P.status"
rm -f "$STOP"
exit $RC
