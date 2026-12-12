#!/bin/sh
# Guest-side wrapper for ONE timer_diag run (TimeFence-free; no daemon is started).
# usage: diag_remote.sh <idle|busy> <canary|full> <label> <limit_seconds> <outdir>
# Safety: refuses to run if a timer_diag or any TimeFence process or /dev/timefence exists; the probe has its own alarm()
# and monotonic deadline; a priority-55 watchdog kills ONLY the recorded PID after limit+10 s; the watchdog polls a stop file
# every 5 s (no leftover sleeping child); cleanup is verified with pidin.
MODE=$1; PROFILE=$2; LABEL=$3; LIMIT=$4; OUT=$5
BIN=/tmp/timefence-diag/timer_diag
[ -n "$OUT" ] || exit 2
mkdir -p "$OUT" || exit 3
P="$OUT/$LABEL"
{ echo "label=$LABEL"; date -u +start_utc=%Y-%m-%dT%H:%M:%SZ; uname -a; pidin info; echo "processor_lines=$(pidin info | grep -c '^Processor')"; id; } > "$P.identity.txt" 2>&1
pidin ar > "$P.procs_before.txt" 2>&1
if pidin ar | grep -q '[t]imer_diag'; then echo STALE_DIAG_PROCESS > "$P.status"; exit 4; fi
if pidin ar | grep -Eq '[t]imefenced|[t]f_hog|[t]f_periodic|[t]f_ipc'; then echo TIMEFENCE_PROCESS_PRESENT > "$P.status"; exit 5; fi
if [ -e /dev/timefence ]; then echo DEV_TIMEFENCE_PRESENT > "$P.status"; exit 5; fi
STOP="$P.wdstop"
rm -f "$STOP" "$P.watchdog_fired"
"$BIN" "$MODE" "$PROFILE" "$LABEL" "$LIMIT" > "$P.raw.txt" 2> "$P.stderr.txt" &
PID=$!
echo "probe_pid=$PID" > "$P.pids.txt"
on -p 55 sh -c "n=0; while [ \$n -lt $(( (LIMIT + 10) / 5 + 1 )) ]; do sleep 5; [ -e '$STOP' ] && exit 0; n=\$((n+1)); done; kill -9 $PID; echo fired > '$P.watchdog_fired'" > /dev/null 2>&1 &
WD=$!
echo "watchdog_pid=$WD" >> "$P.pids.txt"
wait $PID
RC=$?
touch "$STOP"
wait $WD 2>/dev/null
echo "exit_code=$RC" > "$P.status"
[ -e "$P.watchdog_fired" ] && echo WATCHDOG_FIRED >> "$P.status"
sleep 1
pidin ar > "$P.procs_after.txt" 2>&1
if pidin ar | grep -q '[t]imer_diag'; then echo CLEANUP_FAIL_timer_diag_alive >> "$P.status"; fi
if pidin ar | grep -Eq '[t]imefenced|[t]f_hog|[t]f_periodic|[t]f_ipc'; then echo TIMEFENCE_PROCESS_APPEARED >> "$P.status"; fi
date -u +end_utc=%Y-%m-%dT%H:%M:%SZ >> "$P.status"
rm -f "$STOP"
exit $RC
