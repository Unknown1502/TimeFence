#!/bin/sh
# PREPARED, NOT EXECUTED ON ANY TARGET.  Guest-side wrapper for ONE bounded kernel-trace capture around ONE TimeFence-free probe.
# POSIX sh only (no arrays, no [[ ]], no local, no fractional sleep): the QNX /bin/sh is ksh-compatible.  Host-tested under dash and bash --posix.
#
# It runs `tracelogger` (QNX utility, root only, needs an instrumented procnto) around a probe program, then copies the .kev file
# out of /dev/shmem into the evidence directory and removes the RAM copy.  It never parses a trace, never starts timefenced, never
# touches a kernel/timer setting, never retries, never kills by name (only the PIDs it recorded) and never reboots anything.
#
# usage:
#   trace_wrapper.sh [--dry-run | --execute] --label L --outdir DIR --duration S --probe-limit S --tracelogger PATH
#                    [--filter N]... [--buffers K] [--max-size SIZE] [--wide] [--ring] [--attr KEY=VALUE]...  -- PROBE [ARGS...]
#   trace_wrapper.sh [--dry-run | --execute] --cleanup --label L --outdir DIR
#
#   DEFAULT IS --dry-run: prints the exact commands, privileges, files and cleanup, and executes NOTHING (it creates nothing and
#   does not even look at the disk).  --execute is required to do anything.
#   --label       [A-Za-z0-9_-], 1..47               --outdir   absolute, safe characters, must NOT exist (evidence is never overwritten)
#   --duration    tracelogger -s seconds, 5..120     --probe-limit  the probe's own bound, 20..600; the wrapper's watchdog kills ONLY the
#                                                    recorded probe PID after probe-limit + 10 s
#   --tracelogger absolute path of the tracelogger binary (no default: it must be named explicitly)
#   --filter N    tracelogger -F N, repeatable (max 6), N in 0 1 2 3 4 6 7 (documented by BOTH the installed 8.0.0 binary and the online page).
#                 NOTE: -F N DISABLES event class N (installed usage text): 1 kernel calls, 2 interrupt, 3 process, 4 thread, 6 communication, 7 system; 0 = no filtering.
#   --buffers K   tracelogger -k K (kernel buffers per CPU), 1..64     --max-size SIZE  tracelogger -S SIZE, digits with optional K or M
#   --wide        tracelogger -w     --ring  tracelogger -r     --attr KEY=VALUE   tracelogger -A (max 8; no '=', '::' or 'TRACE_' in key/value)
#   PROBE         absolute path of an executable; its arguments use only A-Za-z0-9_./=,- (no spaces, no shell characters)
#
# Output file: $CI0_SHMEM_DIR (default /dev/shmem) /ci0_<label>.kev  (a regular file, -f; -M is NOT used: its meaning differs between the
# installed 8.0.0 binary ("direct mapping") and the online page ("shared memory object")).  -u is not used (absent from the installed binary).
#
# Exit status:  0 ok (dry run: always 0)         20 usage / invalid argument
#   21 precondition refused (not root, tracelogger/probe/on missing, TRACELOGGER_ARGS set, a tracelogger or TimeFence process or
#      /dev/timefence present, process state not verifiable, output file already exists)
#   22 output directory problem                    23 tracelogger failed (nonzero exit, early exit, never started)
#   24 probe exited nonzero (its status is in <label>.status as probe_exit=)    25 a watchdog fired (probe or tracelogger forced to stop)
#   26 collection or cleanup failure (kev missing/unverified, leftover process)
#   precedence when several apply: 25, 23, 24, 26.  Every individual result is in <label>.status.
# Files in --outdir (execute): <label>.meta.txt .procs_before.txt .procs_after.txt .pids.txt .tracelogger.out .probe.stdout.txt
#   .probe.stderr.txt .kev .status   (+ .tl.pid .tl.rc helper files)
# Cleanup (explicit): trace_wrapper.sh --execute --cleanup --label L --outdir DIR  kills only recorded PIDs whose process name still matches
#   and removes the recorded RAM copy under $CI0_SHMEM_DIR/ci0_*.kev; --outdir (evidence) is never deleted.
#
# Test-only environment (documented, unset in real use): CI0_SHMEM_DIR, CI0_DEVTF.

LC_ALL=C; export LC_ALL
SHMEM=${CI0_SHMEM_DIR:-/dev/shmem}
DEVTF=${CI0_DEVTF:-/dev/timefence}

ORIG_ARGS="$*"
MODE=dry; MODE_SEEN=; ACTION=trace
LABEL=; OUTDIR=; DUR=; PLIMIT=; TL=; BUFFERS=; MAXSIZE=; WIDE=; RING=
FILTERS=; NFILT=0; ATTRS=; NATTR=0; PROBE=; PROBE_ARGS=
S_LABEL=; S_OUT=; S_DUR=; S_PL=; S_TL=; S_BUF=; S_MAX=; S_CLEAN=

usage() {
  echo "usage: trace_wrapper.sh [--dry-run|--execute] --label L --outdir DIR --duration S --probe-limit S --tracelogger PATH [--filter N]... [--buffers K] [--max-size SIZE] [--wide] [--ring] [--attr K=V]... -- PROBE [ARGS...]" >&2
  echo "       trace_wrapper.sh [--dry-run|--execute] --cleanup --label L --outdir DIR" >&2
}
die_usage() { echo "trace_wrapper.sh: $1" >&2; usage; exit 20; }

is_uint() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; [ "${#1}" -le 6 ]; }
in_range() { is_uint "$1" && [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]; }
valid_label() { case "$1" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac; [ "${#1}" -le 47 ]; }
valid_abs_path() {
  case "$1" in /*) ;; *) return 1 ;; esac
  case "$1" in *[!A-Za-z0-9_./-]*) return 1 ;; esac
  case "$1" in *..*) return 1 ;; esac
  return 0
}
valid_attr_part() {
  case "$1" in ''|*[!A-Za-z0-9_.-]*) return 1 ;; esac
  case "$1" in *TRACE_*) return 1 ;; esac
  return 0
}
valid_probe_arg() { case "$1" in ''|*[!A-Za-z0-9_./=,-]*) return 1 ;; esac; return 0; }

# ---------------- argument parsing ----------------
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run|--execute)
      [ -z "$MODE_SEEN" ] || die_usage "--dry-run/--execute given more than once"
      MODE_SEEN=1; if [ "$1" = "--execute" ]; then MODE=exec; else MODE=dry; fi; shift ;;
    --cleanup) [ -z "$S_CLEAN" ] || die_usage "--cleanup given twice"; S_CLEAN=1; ACTION=cleanup; shift ;;
    --label)       [ -z "$S_LABEL" ] || die_usage "--label given twice";       [ $# -ge 2 ] || die_usage "--label needs a value";       S_LABEL=1; LABEL=$2; shift 2 ;;
    --outdir)      [ -z "$S_OUT" ] || die_usage "--outdir given twice";        [ $# -ge 2 ] || die_usage "--outdir needs a value";      S_OUT=1; OUTDIR=$2; shift 2 ;;
    --duration)    [ -z "$S_DUR" ] || die_usage "--duration given twice";      [ $# -ge 2 ] || die_usage "--duration needs a value";    S_DUR=1; DUR=$2; shift 2 ;;
    --probe-limit) [ -z "$S_PL" ] || die_usage "--probe-limit given twice";    [ $# -ge 2 ] || die_usage "--probe-limit needs a value"; S_PL=1; PLIMIT=$2; shift 2 ;;
    --tracelogger) [ -z "$S_TL" ] || die_usage "--tracelogger given twice";    [ $# -ge 2 ] || die_usage "--tracelogger needs a value"; S_TL=1; TL=$2; shift 2 ;;
    --buffers)     [ -z "$S_BUF" ] || die_usage "--buffers given twice";       [ $# -ge 2 ] || die_usage "--buffers needs a value";     S_BUF=1; BUFFERS=$2; shift 2 ;;
    --max-size)    [ -z "$S_MAX" ] || die_usage "--max-size given twice";      [ $# -ge 2 ] || die_usage "--max-size needs a value";    S_MAX=1; MAXSIZE=$2; shift 2 ;;
    --wide) [ -z "$WIDE" ] || die_usage "--wide given twice"; WIDE=1; shift ;;
    --ring) [ -z "$RING" ] || die_usage "--ring given twice"; RING=1; shift ;;
    --filter)
      [ $# -ge 2 ] || die_usage "--filter needs a value"
      case "$2" in 0|1|2|3|4|6|7) ;; *) die_usage "bad --filter value: $2 (allowed: 0 1 2 3 4 6 7)" ;; esac
      NFILT=$((NFILT + 1)); [ "$NFILT" -le 6 ] || die_usage "too many --filter options (max 6)"
      FILTERS="$FILTERS -F $2"; shift 2 ;;
    --attr)
      [ $# -ge 2 ] || die_usage "--attr needs a value"
      case "$2" in *=*) ;; *) die_usage "--attr must be KEY=VALUE" ;; esac
      AK=${2%%=*}; AV=${2#*=}
      valid_attr_part "$AK" || die_usage "bad --attr key: $AK (A-Za-z0-9_.- only, no TRACE_)"
      valid_attr_part "$AV" || die_usage "bad --attr value: $AV (A-Za-z0-9_.- only, no TRACE_, no '=')"
      NATTR=$((NATTR + 1)); [ "$NATTR" -le 8 ] || die_usage "too many --attr options (max 8)"
      ATTRS="$ATTRS -A $2"; shift 2 ;;
    --) shift; break ;;
    *) die_usage "unknown argument: $1" ;;
  esac
done

[ -n "$LABEL" ]  || die_usage "--label is required"
[ -n "$OUTDIR" ] || die_usage "--outdir is required"
valid_label "$LABEL"     || die_usage "bad --label (allowed: A-Z a-z 0-9 _ -, 1..47 characters)"
valid_abs_path "$OUTDIR" || die_usage "bad --outdir (absolute path, characters A-Za-z0-9_./- only, no '..')"

KEV="$SHMEM/ci0_$LABEL.kev"
P="$OUTDIR/$LABEL"

if [ "$ACTION" = cleanup ]; then
  [ $# -eq 0 ] || die_usage "--cleanup takes no probe command"
  [ -z "$S_DUR$S_PL$S_TL$S_BUF$S_MAX$WIDE$RING$FILTERS$ATTRS" ] || die_usage "--cleanup accepts only --label and --outdir"
else
  [ -n "$S_DUR" ] || die_usage "--duration is required"
  [ -n "$S_PL" ]  || die_usage "--probe-limit is required"
  [ -n "$TL" ]    || die_usage "--tracelogger is required (no default)"
  in_range "$DUR" 5 120      || die_usage "bad --duration (integer 5..120)"
  in_range "$PLIMIT" 20 600  || die_usage "bad --probe-limit (integer 20..600)"
  valid_abs_path "$TL"       || die_usage "bad --tracelogger path"
  if [ -n "$S_BUF" ]; then in_range "$BUFFERS" 1 64 || die_usage "bad --buffers (integer 1..64)"; fi
  if [ -n "$S_MAX" ]; then
    case "$MAXSIZE" in ''|*[!0-9KM]*|*[KM]*[0-9KM]*) die_usage "bad --max-size (digits, optional trailing K or M)" ;; esac
    case "$MAXSIZE" in [0-9]*) ;; *) die_usage "bad --max-size (digits, optional trailing K or M)" ;; esac
    [ "${#MAXSIZE}" -le 8 ] || die_usage "bad --max-size (too long)"
  fi
  [ $# -ge 1 ] || die_usage "a probe command is required after --"
  PROBE=$1; shift
  valid_abs_path "$PROBE" || die_usage "bad probe path (absolute, characters A-Za-z0-9_./- only)"
  for a in "$@"; do valid_probe_arg "$a" || die_usage "bad probe argument: $a (allowed characters: A-Za-z0-9_./=,-)"; done
  PROBE_ARGS="$*"
  TL_ARGS="-f $KEV -s $DUR$FILTERS"
  [ -z "$S_BUF" ] || TL_ARGS="$TL_ARGS -k $BUFFERS"
  [ -z "$S_MAX" ] || TL_ARGS="$TL_ARGS -S $MAXSIZE"
  [ -z "$RING" ]  || TL_ARGS="$TL_ARGS -r"
  [ -z "$WIDE" ]  || TL_ARGS="$TL_ARGS -w"
  TL_ARGS="$TL_ARGS -A CI0_LABEL=$LABEL$ATTRS -v"
  WDN_P=$(( (PLIMIT + 10) / 5 + 1 ))
  WDN_T=$(( (DUR + 10) / 5 + 1 ))
fi

# ---------------- dry run ----------------
if [ "$MODE" = dry ]; then
  echo "DRY RUN (nothing executed, nothing created, nothing checked on disk)"
  if [ "$ACTION" = cleanup ]; then
    echo "action:      explicit cleanup for label $LABEL"
    echo "would read:  $P.pids.txt (recorded PIDs)"
    echo "would do:    for each recorded PID that is still alive AND whose process name (pidin ar, argv0 basename) still equals the recorded name: kill -9 that PID only"
    echo "             remove the recorded RAM copy $KEV (only if it is a file named $SHMEM/ci0_*.kev)"
    echo "             verify with pidin ar that no tracelogger process remains"
    echo "never:       kill by name, delete $OUTDIR or anything in it, touch any other file"
    echo "privileges:  root (kill of a root-owned tracelogger; documented: tracelogger must be run as root)"
    echo "exit:        0 clean | 22 outdir missing | 26 a process or the RAM copy could not be cleaned"
  else
    echo "tool:        trace_wrapper.sh (guest side); tracelogger and the probe run on the guest, nothing runs on the host"
    echo "privileges:  root REQUIRED (QNX documents tracelogger as root-only; enforcement not verified on any guest); \`on\` with priority 55 for the watchdog"
    echo "preconditions checked at --execute (exit 21 if any fails): id -u = 0; TRACELOGGER_ARGS unset; $TL and $PROBE executable; \`on\` and \`pidin\` present;"
    echo "             no tracelogger / timefenced / tf_hog / tf_periodic / tf_ipc process; $DEVTF absent; $KEV absent; $OUTDIR absent (exit 22)"
    echo "step 1 (tracelogger, background, output a regular file in RAM):"
    echo "  $TL $TL_ARGS"
    [ "$NFILT" -eq 0 ] || echo "  (note: -F N DISABLES event class N per the installed usage text: 1 kernel calls, 2 interrupt, 3 process, 4 thread, 6 communication, 7 system)"
    echo "step 2 (probe, background, own stdout/stderr files):"
    echo "  $PROBE $PROBE_ARGS"
    echo "step 3 watchdogs (priority 55, record-PID-only): probe killed after $((PLIMIT + 10)) s; tracelogger sent SIGINT then SIGKILL after $((DUR + 10)) s (+5 s)"
    echo "step 4 wait for both; copy $KEV to $P.kev and verify by cksum; remove $KEV only after verification"
    echo "step 5 verify with pidin ar that no tracelogger or probe process remains"
    echo "files that would be created under $OUTDIR:"
    echo "  $P.meta.txt $P.procs_before.txt $P.procs_after.txt $P.pids.txt $P.tracelogger.out $P.probe.stdout.txt"
    echo "  $P.probe.stderr.txt $P.kev $P.status (+ helper files $P.tl.pid $P.tl.rc, stop/fired markers)"
    echo "temporary file that would exist during the run: $KEV (RAM)"
    echo "cleanup:     step 4/5 above; on any failure run:  trace_wrapper.sh --execute --cleanup --label $LABEL --outdir $OUTDIR"
    echo "exit map:    0 ok | 20 usage | 21 refused | 22 outdir | 23 tracelogger failed | 24 probe nonzero | 25 watchdog fired | 26 collect/cleanup failure"
  fi
  echo "NOTE: a dry run shows the commands only; it does not prove that tracelogger, the probe or these options work on any target."
  exit 0
fi

# ---------------- execute mode: helpers ----------------
proc_running() { # $1 = process name (basename of argv0); true if any pidin ar line has it
  pidin ar 2>/dev/null | awk -v n="$1" '$1 ~ /^[0-9]+$/ { c = split($2, a, "/"); if (a[c] == n) f = 1 } END { exit !f }'
}
pid_has_name() { # $1 pid, $2 name
  pidin ar 2>/dev/null | awk -v p="$1" -v n="$2" '$1 == p { c = split($2, a, "/"); if (a[c] == n) f = 1 } END { exit !f }'
}
spawn_guard() { # $1 pid  $2 ticks  $3 stop file  $4 fired file  $5 first signal  -> sets GUARD_PID
  on -p 55 sh -c "n=0; while [ \$n -lt $2 ]; do sleep 5; [ -e '$3' ] && exit 0; n=\$((n+1)); done; echo fired > '$4'; kill -$5 $1 2>/dev/null; sleep 5; [ -e '$3' ] || kill -9 $1 2>/dev/null; exit 0" > /dev/null 2>&1 &
  GUARD_PID=$!
}

if [ "$ACTION" = cleanup ]; then
  [ -d "$OUTDIR" ] || { echo "REFUSED: $OUTDIR does not exist" >&2; exit 22; }
  RC=0
  if [ -f "$P.pids.txt" ]; then
    for key in tracelogger probe; do
      pid=$(sed -n "s/^${key}_pid=//p" "$P.pids.txt" | head -1)
      nm=$(sed -n "s/^${key}_name=//p" "$P.pids.txt" | head -1)
      case "$pid" in ''|*[!0-9]*) continue ;; esac
      [ -n "$nm" ] || continue
      if pid_has_name "$pid" "$nm"; then
        echo "cleanup: killing recorded $key pid $pid ($nm)"
        kill -9 "$pid" 2>/dev/null || RC=26
      fi
    done
  fi
  if [ -e "$KEV" ]; then
    case "$KEV" in "$SHMEM"/ci0_*.kev) rm -f "$KEV" || RC=26 ;; *) RC=26 ;; esac
    [ ! -e "$KEV" ] || RC=26
  fi
  if proc_running tracelogger; then echo "cleanup: a tracelogger process is still running" >&2; RC=26; fi
  echo "cleanup: done rc=$RC"
  exit "$RC"
fi

# ---------------- execute mode: preconditions (exit 21) ----------------
refuse() { echo "REFUSED: $1" >&2; exit 21; }
[ "$(id -u 2>/dev/null)" = "0" ] || refuse "must run as root (tracelogger requires root)"
[ -z "${TRACELOGGER_ARGS+x}" ] || refuse "TRACELOGGER_ARGS is set in the environment (tracelogger reads it and it would inject options); unset it"
[ -f "$TL" ] && [ -x "$TL" ] || refuse "tracelogger missing or not executable: $TL"
[ -f "$PROBE" ] && [ -x "$PROBE" ] || refuse "probe missing or not executable: $PROBE"
command -v on > /dev/null 2>&1 || refuse "\`on\` not found: refusing to run without the priority-55 watchdog"
command -v pidin > /dev/null 2>&1 || refuse "\`pidin\` not found: cannot verify process state"
pidin ar > /dev/null 2>&1 || refuse "\`pidin ar\` failed: cannot verify process state"
for nm in tracelogger timefenced tf_hog tf_periodic tf_ipc; do
  ! proc_running "$nm" || refuse "a $nm process is already running"
done
[ ! -e "$DEVTF" ] || refuse "$DEVTF exists (a TimeFence resource manager is present)"
[ ! -e "$KEV" ] || refuse "$KEV already exists (tracelogger would unlink it)"

# ---------------- execute mode: output directory (exit 22) ----------------
PARENT=${OUTDIR%/*}; [ -n "$PARENT" ] || PARENT=/
[ -d "$PARENT" ] || { echo "REFUSED: parent directory does not exist: $PARENT" >&2; exit 22; }
[ ! -e "$OUTDIR" ] || { echo "REFUSED: $OUTDIR already exists (evidence is never overwritten)" >&2; exit 22; }
mkdir "$OUTDIR" || { echo "REFUSED: cannot create $OUTDIR" >&2; exit 22; }

START=$(date -u +%Y-%m-%dT%H:%M:%SZ)
PROBE_NAME=${PROBE##*/}
{
  echo "tool=trace_wrapper.sh"
  echo "label=$LABEL"
  echo "start_utc=$START"
  echo "wrapper_args=$ORIG_ARGS"
  echo "tracelogger=$TL"
  echo "tracelogger_cksum=$(cksum < "$TL" 2>&1)"
  echo "tracelogger_cmdline=$TL $TL_ARGS"
  echo "probe=$PROBE"
  echo "probe_cksum=$(cksum < "$PROBE" 2>&1)"
  echo "probe_cmdline=$PROBE $PROBE_ARGS"
  echo "duration_s=$DUR"
  echo "probe_limit_s=$PLIMIT"
  echo "env_TRACELOGGER_ARGS=unset"
  echo "uname=$(uname -a 2>&1)"
  echo "id=$(id 2>&1)"
} > "$P.meta.txt"
pidin ar > "$P.procs_before.txt" 2>&1
{
  echo "shmem_file=$KEV"
  echo "tracelogger_name=tracelogger"
  echo "probe_name=$PROBE_NAME"
} > "$P.pids.txt"

TLSTOP="$P.tl.stop"; TLFIRED="$P.tl.fired"; PRSTOP="$P.probe.stop"; PRFIRED="$P.probe.fired"
rm -f "$TLSTOP" "$TLFIRED" "$PRSTOP" "$PRFIRED" "$P.tl.pid" "$P.tl.rc"
FAILS=
note_fail() { FAILS="$FAILS $1"; }
TLRC=; PRC=; TLSEEN=no; WDT=no; WDP=no; KEVBYTES=0; KEVCK=; CLEAN=ok; TLRAN=no; PRRAN=no

# 1. tracelogger: a subshell records tracelogger's own PID and its exit status (no zombie polling)
(
  "$TL" $TL_ARGS > "$P.tracelogger.out" 2>&1 &
  echo $! > "$P.tl.pid"
  wait $!
  echo $? > "$P.tl.rc"
  : > "$TLSTOP"   # tracelogger is gone: tell its watchdog to stand down (it must never signal a PID that no longer belongs to tracelogger)
) &
TLSUB=$!
TLRAN=yes
# wait (bounded: 5 polls of 1 s) for the pid file, then for the output file or an early exit, then settle 1 s so a
# tracelogger that dies right after opening its file is noticed BEFORE the probe is started
n=0
while [ ! -s "$P.tl.pid" ] && [ "$n" -lt 5 ]; do sleep 1; n=$((n + 1)); done
TLPID=$(cat "$P.tl.pid" 2>/dev/null)
case "$TLPID" in ''|*[!0-9]*) TLPID= ;; esac
if [ -n "$TLPID" ]; then echo "tracelogger_pid=$TLPID" >> "$P.pids.txt"; fi
n=0
while [ "$n" -lt 5 ]; do
  if [ -e "$KEV" ]; then TLSEEN=yes; break; fi
  if [ -s "$P.tl.rc" ]; then break; fi
  sleep 1; n=$((n + 1))
done
sleep 1
if [ -s "$P.tl.rc" ] || [ -z "$TLPID" ]; then
  # tracelogger ended (or never started) before the probe was started: do not run the probe
  wait "$TLSUB" 2>/dev/null
  TLRC=$(cat "$P.tl.rc" 2>/dev/null); [ -n "$TLRC" ] || TLRC=never_started
  note_fail tracelogger_failed_early
else
  spawn_guard "$TLPID" "$WDN_T" "$TLSTOP" "$TLFIRED" INT; TLGUARD=$GUARD_PID
  echo "tl_guard_pid=$TLGUARD" >> "$P.pids.txt"
  # 2. probe
  "$PROBE" $PROBE_ARGS > "$P.probe.stdout.txt" 2> "$P.probe.stderr.txt" &
  PRPID=$!; PRRAN=yes
  echo "probe_pid=$PRPID" >> "$P.pids.txt"
  spawn_guard "$PRPID" "$WDN_P" "$PRSTOP" "$PRFIRED" KILL; PRGUARD=$GUARD_PID
  echo "probe_guard_pid=$PRGUARD" >> "$P.pids.txt"
  wait "$PRPID"; PRC=$?
  touch "$PRSTOP"; kill "$PRGUARD" 2>/dev/null; wait "$PRGUARD" 2>/dev/null
  # 3. let tracelogger finish its own -s window (bounded by its guard), then collect its status
  wait "$TLSUB" 2>/dev/null
  touch "$TLSTOP"; kill "$TLGUARD" 2>/dev/null; wait "$TLGUARD" 2>/dev/null
  TLRC=$(cat "$P.tl.rc" 2>/dev/null); [ -n "$TLRC" ] || TLRC=unknown
fi
[ ! -e "$PRFIRED" ] || { WDP=yes; note_fail watchdog_probe; }
[ ! -e "$TLFIRED" ] || { WDT=yes; note_fail watchdog_tracelogger; }
if [ "$TLRC" != "0" ]; then note_fail tracelogger_exit_not_zero; fi
if [ "$PRRAN" = yes ] && [ "$PRC" != "0" ]; then note_fail probe_exit_not_zero; fi

# 4. collect the RAM copy, verify, remove it
KEVSTATE=absent
if [ -f "$KEV" ]; then
  cp "$KEV" "$P.kev" 2>/dev/null
  A=$(cksum < "$KEV" 2>/dev/null); B=$(cksum < "$P.kev" 2>/dev/null)
  if [ -n "$A" ] && [ "$A" = "$B" ]; then
    KEVSTATE=copied_verified; KEVCK=$A; KEVBYTES=$(wc -c < "$P.kev" 2>/dev/null | tr -d ' ')
    rm -f "$KEV"
    if [ -e "$KEV" ]; then CLEAN="FAIL_ram_copy_not_removed"; note_fail cleanup; fi
  else
    KEVSTATE=copy_unverified; CLEAN="FAIL_kev_copy_unverified"; note_fail collect
  fi
else
  KEVSTATE=missing
  if [ "$TLRAN" = yes ] && [ "$TLRC" = "0" ]; then note_fail collect_kev_missing; fi
fi

# 5. leftover check
sleep 1
pidin ar > "$P.procs_after.txt" 2>&1
if proc_running tracelogger; then CLEAN="FAIL_tracelogger_alive"; note_fail cleanup; fi
if [ "$PRRAN" = yes ] && proc_running "$PROBE_NAME"; then CLEAN="FAIL_probe_alive"; note_fail cleanup; fi
for nm in timefenced tf_hog tf_periodic tf_ipc; do
  if proc_running "$nm"; then CLEAN="FAIL_timefence_process_appeared"; note_fail cleanup; fi
done
rm -f "$TLSTOP" "$PRSTOP"

# exit code: precedence 25, 23, 24, 26
EXITC=0
case "$FAILS" in *cleanup*|*collect*) EXITC=26 ;; esac
case "$FAILS" in *probe_exit_not_zero*) EXITC=24 ;; esac
case "$FAILS" in *tracelogger_*) EXITC=23 ;; esac
case "$FAILS" in *watchdog_*) EXITC=25 ;; esac
END=$(date -u +%Y-%m-%dT%H:%M:%SZ)
{
  echo "tracelogger_exit=$TLRC"
  echo "probe_exit=${PRC:-not_run}"
  echo "tracelogger_file_seen_at_start=$TLSEEN"
  echo "watchdog_probe_fired=$WDP"
  echo "watchdog_tracelogger_fired=$WDT"
  echo "kev_state=$KEVSTATE"
  echo "kev_bytes=$KEVBYTES"
  echo "kev_cksum=$KEVCK"
  echo "cleanup=$CLEAN"
  echo "failures=${FAILS# }"
  echo "wrapper_exit=$EXITC"
  echo "end_utc=$END"
} > "$P.status"
cat "$P.status"
exit "$EXITC"
