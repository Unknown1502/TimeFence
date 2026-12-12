#!/usr/bin/env bash
# Mutation check for the CI-0 tooling.  HOST ONLY.  It proves the host tests can detect a wrong decision rule in the scripts and in iq_core.h;
# it proves nothing about QNX.  Each mutant is ONE literal replacement applied (with perl, no regex) to a scratch copy; repository files are never modified.
# Outcomes: KILLED (the tests fail)   SURVIVED (a test gap)   INVALID (does not parse/compile: never counted as killed)
#           NOT APPLIED (the pattern drifted: the mutant table is stale)   EQUIVALENT (documented: no observable effect on the host)   EQUIV-KILLED (stale documentation)
# The unmutated tree is run first (all shell groups, C core test, stub main test); if it is not green the run stops with exit 2.
# usage: bash mutation_check_ci0.sh [sh|c|all]       (default all)      MUT_ONLY=<substring of an id> runs a subset
# Exit status: 0 only if there are no SURVIVED, NOT APPLIED or EQUIV-KILLED.
set -u -o pipefail
here="$(cd "$(dirname "$0")" && pwd)"; ci0="$(cd "$here/.." && pwd)"
which_set="${1:-all}"; only="${MUT_ONLY:-}"
work="$(mktemp -d /tmp/ci0mut.XXXXXX)" || { echo "ERROR: mktemp failed"; exit 2; }
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM
listed=0; killed=0; survived=0; invalid=0; notapplied=0; equivalent=0; equivkilled=0
CFLAGS="-std=c11 -g -O0 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize-recover=all"

if [ -z "$only" ]; then
  echo "== baseline =="
  for sh in dash; do
    CI0_SCRIPTS_DIR="$ci0" bash "$here/test_ci0_scripts.sh" "$sh" > "$work/base_sh.log" 2>&1 || { echo "BASELINE FAILED (shell tests, $sh)"; tail -5 "$work/base_sh.log"; exit 2; }
  done
  CI0_SCRIPTS_DIR="$ci0" bash "$here/test_instr_query_stub.sh" > "$work/base_stub.log" 2>&1 || { echo "BASELINE FAILED (stub main test)"; tail -5 "$work/base_stub.log"; exit 2; }
  mkdir -p "$work/base_c" && cp "$ci0/iq_core.h" "$here/test_iq_core.c" "$work/base_c/" &&
    gcc $CFLAGS -I"$work/base_c" -o "$work/base_c/t" "$work/base_c/test_iq_core.c" && "$work/base_c/t" > "$work/base_c.log" 2>&1 || { echo "BASELINE FAILED (C core test)"; exit 2; }
  echo "BASELINE PASS: $(tail -1 "$work/base_sh.log" | tail -c 200) | $(grep CI0_STUB_TESTS "$work/base_stub.log") | $(tail -1 "$work/base_c.log")"
fi

replace_once() { # file old new -> exit 0 if exactly one line contained OLD and the file changed
  local f=$1 old=$2 new=$3 n
  n=$(perl -0 -e 'BEGIN { $o = shift } local $/; $s = <>; $c = () = $s =~ /\Q$o\E/g; print $c' -- "$old" "$f"); [ "$n" = 1 ] || return 1
  perl -0pi -e 'BEGIN { $o = shift; $r = shift } s/\Q$o\E/$r/' -- "$old" "$new" "$f"
}

report() { # id status desc
  printf '%-12s %-11s %s\n' "$2" "$1" "$3"
}

# mut ID FILE GROUPS DESC OLD NEW [EQUIVALENT-REASON]
mut() {
  [ "$which_set" = c ] && return
  local id=$1 f=$2 g=$3 desc=$4 old=$5 new=$6 eq=${7:-}
  [ -z "$only" ] || [[ "$id" == *"$only"* ]] || return
  listed=$((listed + 1))
  local d="$work/m_$id"; mkdir -p "$d"; cp "$ci0/trace_wrapper.sh" "$ci0/instrumentation_query.sh" "$ci0/ci0_host.sh" "$d/"
  if ! replace_once "$d/$f" "$old" "$new" || cmp -s "$ci0/$f" "$d/$f"; then report "$id" "NOT APPLIED" "$desc"; notapplied=$((notapplied + 1)); return; fi
  case "$f" in ci0_host.sh) bash -n "$d/$f" 2> /dev/null || { report "$id" INVALID "$desc"; invalid=$((invalid + 1)); return; } ;;
               *)          dash -n "$d/$f" 2> /dev/null || { report "$id" INVALID "$desc"; invalid=$((invalid + 1)); return; } ;; esac
  CI0_SCRIPTS_DIR="$d" TEST_GROUPS="$g" bash "$here/test_ci0_scripts.sh" dash > "$work/log_$id" 2>&1; local rc=$?
  if [ $rc -eq 99 ]; then report "$id" INVALID "$desc (harness setup failure)"; invalid=$((invalid + 1))
  elif [ $rc -ne 0 ]; then
    if [ -n "$eq" ]; then report "$id" EQUIV-KILLED "$desc"; equivkilled=$((equivkilled + 1)); else report "$id" KILLED "$desc"; killed=$((killed + 1)); fi
  else
    if [ -n "$eq" ]; then report "$id" EQUIVALENT "$desc -- $eq"; equivalent=$((equivalent + 1)); else report "$id" SURVIVED "$desc"; survived=$((survived + 1)); fi
  fi
}

# cmut ID DESC OLD NEW   (iq_core.h, tested by test_iq_core.c AND by the stub-main test)
cmut() {
  [ "$which_set" = sh ] && return
  local id=$1 desc=$2 old=$3 new=$4
  [ -z "$only" ] || [[ "$id" == *"$only"* ]] || return
  listed=$((listed + 1))
  local d="$work/c_$id"; mkdir -p "$d"; cp "$ci0/iq_core.h" "$ci0/instr_query.c" "$here/test_iq_core.c" "$here/fixtures/iq_host_stub.h" "$d/"
  if ! replace_once "$d/iq_core.h" "$old" "$new" || cmp -s "$ci0/iq_core.h" "$d/iq_core.h"; then report "$id" "NOT APPLIED" "$desc"; notapplied=$((notapplied + 1)); return; fi
  if ! gcc $CFLAGS -I"$d" -o "$d/t" "$d/test_iq_core.c" > "$d/build.log" 2>&1; then report "$id" INVALID "$desc"; invalid=$((invalid + 1)); return; fi
  local rc1=0 rc2=0
  "$d/t" > "$d/run.log" 2>&1 || rc1=$?
  CI0_SCRIPTS_DIR="$d" bash "$here/test_instr_query_stub.sh" > "$d/stub.log" 2>&1 || rc2=$?
  if [ $rc1 -ne 0 ] || [ $rc2 -ne 0 ]; then report "$id" KILLED "$desc (core:$rc1 stub:$rc2)"; killed=$((killed + 1)); else report "$id" SURVIVED "$desc"; survived=$((survived + 1)); fi
}

echo "== mutants =="
W=trace_wrapper.sh; Q=instrumentation_query.sh; H=ci0_host.sh
# ---------------------------------------------------------------- trace_wrapper.sh: argument validation
mut W01 $W usage_w "duration upper bound 120 -> 999"          'in_range "$DUR" 5 120' 'in_range "$DUR" 5 999'
mut W02 $W usage_w "duration lower bound 5 -> 0"               'in_range "$DUR" 5 120' 'in_range "$DUR" 0 120'
mut W03 $W usage_w "probe-limit upper bound 600 -> 9999"       'in_range "$PLIMIT" 20 600' 'in_range "$PLIMIT" 20 9999'
mut W04 $W usage_w "probe-limit lower bound 20 -> 1"           'in_range "$PLIMIT" 20 600' 'in_range "$PLIMIT" 1 600'
mut W05 $W usage_w "filter 5 (unused class) allowed"           '0|1|2|3|4|6|7) ;; *) die_usage "bad --filter' '0|1|2|3|4|5|6|7) ;; *) die_usage "bad --filter'
mut W06 $W usage_w "filter 8 allowed"                          '0|1|2|3|4|6|7) ;; *) die_usage "bad --filter' '0|1|2|3|4|6|7|8) ;; *) die_usage "bad --filter'
mut W07 $W usage_w "max filters 6 -> 7"                        '[ "$NFILT" -le 6 ]' '[ "$NFILT" -le 7 ]'
mut W08 $W usage_w "max attrs 8 -> 9"                          '[ "$NATTR" -le 8 ]' '[ "$NATTR" -le 9 ]'
mut W09 $W usage_w "attr TRACE_ names allowed"                 '  case "$1" in *TRACE_*) return 1 ;; esac' '  case "$1" in *TRACE_ZZ*) return 1 ;; esac'
mut W10 $W usage_w "label length 47 -> 48"                     '[ "${#1}" -le 47 ]; }' '[ "${#1}" -le 48 ]; }'
mut W11 $W usage_w "'..' in paths allowed"                     '  case "$1" in *..*) return 1 ;; esac' '  case "$1" in *...*) return 1 ;; esac'
mut W12 $W usage_w "invalid characters in probe arguments accepted" "*[!A-Za-z0-9_./=,-]*) return 1 ;; esac; return 0; }" "*[!A-Za-z0-9_./=,-]*) return 0 ;; esac; return 0; }"
mut W13 $W usage_w "relative path allowed (abs check dropped)" '  case "$1" in /*) ;; *) return 1 ;; esac' '  case "$1" in *) ;; esac'
mut W14 $W usage_w "duplicate --label allowed"                 '[ -z "$S_LABEL" ] || die_usage "--label given twice";' ''
mut W15 $W usage_w "dry-run+execute together allowed"          '[ -z "$MODE_SEEN" ] || die_usage "--dry-run/--execute given more than once"' 'true'
mut W16 $W usage_w "max-size 12G allowed"                      "case \"\$MAXSIZE\" in ''|*[!0-9KM]*|*[KM]*[0-9KM]*) die_usage" "case \"\$MAXSIZE\" in ''|*[!0-9KMG]*|*[KM]*[0-9KM]*) die_usage"
mut W17 $W usage_w "buffers upper bound 64 -> 640"             'in_range "$BUFFERS" 1 64' 'in_range "$BUFFERS" 1 640'
mut W18 $W usage_w "cleanup accepts a probe command"           '[ $# -eq 0 ] || die_usage "--cleanup takes no probe command"' 'true'
mut W19 $W usage_w "missing probe accepted"                    '[ $# -ge 1 ] || die_usage "a probe command is required after --"' 'true'
# ---------------------------------------------------------------- trace_wrapper.sh: dry run
mut W20 $W "dry_w usage_w ok_w" "default mode becomes execute" 'MODE=dry; MODE_SEEN=; ACTION=trace' 'MODE=exec; MODE_SEEN=; ACTION=trace'
mut W21 $W "dry_w ok_w"          "dry branch never taken"        'if [ "$MODE" = dry ]; then' 'if [ "$MODE" = dryx ]; then'
mut W22 $W dry_w "-M added to the tracelogger command"           'TL_ARGS="-f $KEV -s $DUR$FILTERS"' 'TL_ARGS="-M -f $KEV -s $DUR$FILTERS"'
mut W23 $W dry_w "duration not passed (-s 1)"                    'TL_ARGS="-f $KEV -s $DUR$FILTERS"' 'TL_ARGS="-f $KEV -s 1$FILTERS"'
mut W24 $W dry_w "label attribute renamed"                       'TL_ARGS="$TL_ARGS -A CI0_LABEL=$LABEL$ATTRS -v"' 'TL_ARGS="$TL_ARGS -A CI0=$LABEL$ATTRS -v"'
mut W25 $W dry_w "-v dropped"                                    'TL_ARGS="$TL_ARGS -A CI0_LABEL=$LABEL$ATTRS -v"' 'TL_ARGS="$TL_ARGS -A CI0_LABEL=$LABEL$ATTRS"'
mut W26 $W dry_w "buffers option letter -k -> -b"                'TL_ARGS="$TL_ARGS -k $BUFFERS"' 'TL_ARGS="$TL_ARGS -b $BUFFERS"'
mut W27 $W dry_w "ring option letter -r -> -R"                   'TL_ARGS="$TL_ARGS -r"' 'TL_ARGS="$TL_ARGS -R"'
mut W28 $W dry_w "wide option letter -w -> -W"                   'TL_ARGS="$TL_ARGS -w"' 'TL_ARGS="$TL_ARGS -W"'
mut W29 $W dry_w "probe watchdog bound printed wrongly"          'probe killed after $((PLIMIT + 10)) s' 'probe killed after $((PLIMIT + 1)) s'
mut W30 $W dry_w "dry-run does not state the root requirement"   'privileges:  root REQUIRED' 'privileges:  none'
# ---------------------------------------------------------------- trace_wrapper.sh: preconditions
mut W40 $W pre_w "root check dropped"               '|| refuse "must run as root (tracelogger requires root)"' '|| true'
mut W41 $W pre_w "TRACELOGGER_ARGS set-but-empty slips through" '[ -z "${TRACELOGGER_ARGS+x}" ]' '[ -z "${TRACELOGGER_ARGS:+x}" ]'
mut W42 $W pre_w "tracelogger exec bit not checked" '[ -f "$TL" ] && [ -x "$TL" ] ||' '[ -f "$TL" ] ||'
mut W43 $W pre_w "probe exec bit not checked"       '[ -f "$PROBE" ] && [ -x "$PROBE" ] ||' '[ -f "$PROBE" ] ||'
mut W44 $W pre_w "missing on not refused"           '|| refuse "\`on\` not found: refusing to run without the priority-55 watchdog"' '|| true'
mut W45 $W pre_w "missing pidin not refused"        '|| refuse "\`pidin\` not found: cannot verify process state"' '|| true'
mut W46 $W pre_w "failing pidin not refused"        '|| refuse "\`pidin ar\` failed: cannot verify process state"' '|| true'
mut W47 $W pre_w "timefenced not in the refusal list" 'for nm in tracelogger timefenced tf_hog tf_periodic tf_ipc; do' 'for nm in tracelogger tf_hog tf_periodic tf_ipc; do'
mut W48 $W pre_w "tracelogger not in the refusal list" 'for nm in tracelogger timefenced tf_hog tf_periodic tf_ipc; do' 'for nm in timefenced tf_hog tf_periodic tf_ipc; do'
mut W49 $W pre_w "tf_ipc not in the refusal list"   'for nm in tracelogger timefenced tf_hog tf_periodic tf_ipc; do' 'for nm in tracelogger timefenced tf_hog tf_periodic; do'
mut W50 $W pre_w "/dev/timefence check dropped"     '[ ! -e "$DEVTF" ] || refuse' 'true || refuse'
mut W51 $W pre_w "existing RAM file not refused"    '[ ! -e "$KEV" ] || refuse' 'true || refuse'
mut W52 $W pre_w "existing outdir not refused"      '[ ! -e "$OUTDIR" ] || { echo "REFUSED: $OUTDIR already exists' '[ ! -e "$OUTDIR.nope" ] || { echo "REFUSED: $OUTDIR already exists'
mut W53 $W pre_w "missing parent not refused"       '[ -d "$PARENT" ] || { echo "REFUSED: parent directory does not exist' 'true || { echo "REFUSED: parent directory does not exist'
# ---------------------------------------------------------------- trace_wrapper.sh: execution, exit codes, evidence
mut W60 $W "ok_w err_w" "probe is run even if tracelogger died early"  'if [ -s "$P.tl.rc" ] || [ -z "$TLPID" ]; then' 'if [ -z "$TLPID" ]; then'
mut W61 $W "ok_w err_w" "tracelogger exit status ignored"              '[ "$TLRC" != "0" ]' '[ "$TLRC" = "none" ]'
mut W62 $W err_w        "probe exit status ignored"                    '[ "$PRC" != "0" ]' '[ "$PRC" = "none" ]'
mut W63 $W err_w        "RAM copy removed without verification"        '  if [ -n "$A" ] && [ "$A" = "$B" ]; then' '  if true; then'
mut W64 $W err_w        "empty checksum accepted"                      '  if [ -n "$A" ] && [ "$A" = "$B" ]; then' '  if [ "$A" = "$B" ]; then' 'a failed cp with a failed cksum of both files would need a missing source; the cp-corruption test covers the unequal case only'
mut W65 $W "ok_w err_w" "kev never copied"                             '  cp "$KEV" "$P.kev" 2>/dev/null' '  true'
mut W66 $W err_w        "RAM copy kept after verified copy"            '    rm -f "$KEV"
' '    true
'
mut W67 $W err_w        "precedence: watchdog reported as 24"          'case "$FAILS" in *watchdog_*) EXITC=25 ;; esac' 'case "$FAILS" in *watchdog_*) EXITC=24 ;; esac'
mut W68 $W err_w        "precedence: tracelogger failure reported as 24" 'case "$FAILS" in *tracelogger_*) EXITC=23 ;; esac' 'case "$FAILS" in *tracelogger_*) EXITC=24 ;; esac'
mut W69 $W err_w        "probe failure reported as 23"                 'case "$FAILS" in *probe_exit_not_zero*) EXITC=24 ;; esac' 'case "$FAILS" in *probe_exit_not_zero*) EXITC=23 ;; esac'
mut W70 $W err_w        "cleanup/collect failure reported as 25"       'case "$FAILS" in *cleanup*|*collect*) EXITC=26 ;; esac' 'case "$FAILS" in *cleanup*|*collect*) EXITC=25 ;; esac'
mut W71 $W "ok_w err_w" "exit status always 0"                         'exit "$EXITC"' 'exit 0'
mut W72 $W "ok_w err_w" "status file records the wrong exit"           '  echo "wrapper_exit=$EXITC"' '  echo "wrapper_exit=0"'
mut W73 $W ok_w         "start_utc not recorded"                       '  echo "start_utc=$START"' '  true'
mut W74 $W ok_w         "tracelogger command not recorded"             '  echo "tracelogger_cmdline=$TL $TL_ARGS"' '  true'
mut W75 $W ok_w         "env check not recorded"                       '  echo "env_TRACELOGGER_ARGS=unset"' '  true'
mut W76 $W ok_w         "probe pid not recorded"                       '  echo "probe_pid=$PRPID"' '  true'
mut W77 $W "ok_w err_w" "probe stderr merged into stdout"              '> "$P.probe.stdout.txt" 2> "$P.probe.stderr.txt" &' '> "$P.probe.stdout.txt" 2>&1 &'
mut W78 $W ok_w         "tracelogger output not preserved"             '"$TL" $TL_ARGS > "$P.tracelogger.out" 2>&1 &' '"$TL" $TL_ARGS > /dev/null 2>&1 &'
mut W79 $W ok_w         "probe watchdog bound: ticks +8"               'WDN_P=$(( (PLIMIT + 10) / 5 + 1 ))' 'WDN_P=$(( (PLIMIT + 10) / 5 + 9 ))'
mut W80 $W ok_w         "tracelogger watchdog bound: ticks +8"         'WDN_T=$(( (DUR + 10) / 5 + 1 ))' 'WDN_T=$(( (DUR + 10) / 5 + 9 ))'
mut W81 $W err_w        "probe watchdog signal TERM instead of KILL"   'spawn_guard "$PRPID" "$WDN_P" "$PRSTOP" "$PRFIRED" KILL' 'spawn_guard "$PRPID" "$WDN_P" "$PRSTOP" "$PRFIRED" TERM'
mut W82 $W "ok_w err_w" "tracelogger watchdog first signal HUP instead of INT" 'spawn_guard "$TLPID" "$WDN_T" "$TLSTOP" "$TLFIRED" INT' 'spawn_guard "$TLPID" "$WDN_T" "$TLSTOP" "$TLFIRED" HUP'
mut W83 $W err_w        "tracelogger watchdog never told to stand down (regression: fired after a normal exit)" '  : > "$TLSTOP"   # tracelogger is gone' '  true   # tracelogger is gone'
mut W84 $W err_w        "watchdog marker for the probe not read"       '[ ! -e "$PRFIRED" ] || { WDP=yes; note_fail watchdog_probe; }' 'true'
mut W85 $W err_w        "watchdog marker for tracelogger not read"     '[ ! -e "$TLFIRED" ] || { WDT=yes; note_fail watchdog_tracelogger; }' 'true'
mut W86 $W err_w        "leftover probe not detected"                  'if [ "$PRRAN" = yes ] && proc_running "$PROBE_NAME"; then' 'if false; then'
mut W87 $W err_w "leftover tracelogger not detected" 'if proc_running tracelogger; then CLEAN="FAIL_tracelogger_alive"; note_fail cleanup; fi' 'true'
mut W88 $W err_w        "kev missing not reported"                     '  if [ "$TLRAN" = yes ] && [ "$TLRC" = "0" ]; then note_fail collect_kev_missing; fi' '  true'
mut W89 $W "ok_w err_w" "pids file lacks tracelogger name"             '  echo "tracelogger_name=tracelogger"' '  true'
mut W90 $W ok_w         "sleep settle removed (race against early exit)" 'done
sleep 1
if [ -s "$P.tl.rc" ]' 'done
if [ -s "$P.tl.rc" ]' 'timing-only: with the scaled fake sleep the early-exit fake still wins the race (settle matters on a real, slower tracelogger start)'
# ---------------------------------------------------------------- trace_wrapper.sh: cleanup
mut W100 $W cleanup_w "identity check dropped (kills any PID)"         '      if pid_has_name "$pid" "$nm"; then' '      if true; then'
mut W101 $W cleanup_w "RAM copy not removed"                            '    case "$KEV" in "$SHMEM"/ci0_*.kev) rm -f "$KEV" || RC=26 ;; *) RC=26 ;; esac' '    true'
mut W102 $W cleanup_w "leftover tracelogger not reported"              '  if proc_running tracelogger; then echo "cleanup: a tracelogger process is still running" >&2; RC=26; fi' '  true'
mut W103 $W cleanup_w "missing outdir reported as 21"                  '  [ -d "$OUTDIR" ] || { echo "REFUSED: $OUTDIR does not exist" >&2; exit 22; }' '  [ -d "$OUTDIR" ] || { echo "REFUSED: $OUTDIR does not exist" >&2; exit 21; }'
mut W104 $W cleanup_w "probe not cleaned"                              '    for key in tracelogger probe; do' '    for key in tracelogger; do'
mut W105 $W "dry_w" "dry-run of cleanup falls through to execution" 'these options work on any target."
  exit 0' 'these options work on any target."
  true'
# ---------------------------------------------------------------- instrumentation_query.sh
mut Q01 $Q iq "exit 0 mapped to NOT_INSTRUMENTED"     '  0)  EXPECT=INSTRUMENTED ;;' '  0)  EXPECT=NOT_INSTRUMENTED ;;'
mut Q02 $Q iq "exit 10 mapped to QUERY_FAILED"        '  10) EXPECT=NOT_INSTRUMENTED ;;' '  10) EXPECT=QUERY_FAILED ;;'
mut Q03 $Q iq "exit 11 mapped to NOT_INSTRUMENTED"    '  11) EXPECT=QUERY_FAILED ;;' '  11) EXPECT=NOT_INSTRUMENTED ;;'
mut Q04 $Q iq "exit 12 mapped to QUERY_FAILED"        '  12) EXPECT=UNEXPECTED_RETURN ;;' '  12) EXPECT=QUERY_FAILED ;;'
mut Q05 $Q iq "probe status not passed through"       'if [ -n "$EXPECT" ] && [ "$RESULT" = "$EXPECT" ]; then CONSISTENT=yes; FINAL=$RC; fi' 'if [ -n "$EXPECT" ] && [ "$RESULT" = "$EXPECT" ]; then CONSISTENT=yes; FINAL=0; fi'
mut Q06 $Q iq "abnormal status reported as 21"        'FINAL=23' 'FINAL=21'
mut Q07 $Q iq "IQ_RESULT/status disagreement accepted" 'if [ -n "$EXPECT" ] && [ "$RESULT" = "$EXPECT" ]; then' 'if [ -n "$EXPECT" ]; then'
mut Q08 $Q iq "empty result with unknown status accepted" 'if [ -n "$EXPECT" ] && [ "$RESULT" = "$EXPECT" ]; then' 'if [ "$RESULT" = "$EXPECT" ]; then'
mut Q09 $Q iq "binary exec bit not checked"           'if [ ! -f "$BIN" ] || [ ! -x "$BIN" ]; then' 'if [ ! -f "$BIN" ]; then'
mut Q10 $Q iq "existing outdir not refused"           'if [ -e "$OUTDIR" ]; then echo "REFUSED' 'if [ -e "$OUTDIR.nope" ]; then echo "REFUSED'
mut Q11 $Q iq "missing parent not refused"            'if [ ! -d "$PARENT" ]; then echo' 'if false; then echo'
mut Q12 $Q "iq" "default mode becomes execute"        'MODE=dry; MODE_SEEN=; LABEL=' 'MODE=exec; MODE_SEEN=; LABEL='
mut Q13 $Q iq "label length 47 -> 48"                 '[ "${#1}" -le 47 ]' '[ "${#1}" -le 48 ]'
mut Q14 $Q iq "'..' allowed"                          '  case "$1" in *..*) return 1 ;; esac' '  case "$1" in *...*) return 1 ;; esac'
mut Q15 $Q iq "probe stderr not echoed"               '"$P.stderr.txt" ]; then cat "$P.stderr.txt" >&2; fi' '"$P.stderr.txt" ]; then true; fi'
mut Q16 $Q iq "probe stderr merged into stdout file"  '"$BIN" > "$P.stdout.txt" 2> "$P.stderr.txt"' '"$BIN" > "$P.stdout.txt" 2>&1'
mut Q17 $Q iq "probe stdout not echoed"               'cat "$P.stdout.txt"
if' 'true
if'
mut Q18 $Q iq "binary run twice"                      '"$BIN" > "$P.stdout.txt" 2> "$P.stderr.txt"
RC=$?' '"$BIN" > "$P.stdout.txt" 2> "$P.stderr.txt"; "$BIN" > /dev/null 2>&1
RC=$?'
mut Q19 $Q iq "dry-run executes the binary"           '  echo "DRY RUN (nothing executed, nothing created, nothing checked on disk)"' '  "$BIN" > /dev/null 2>&1; echo "DRY RUN (nothing executed, nothing created, nothing checked on disk)"'
mut Q20 $Q iq "dry-run creates the outdir"            '  echo "DRY RUN (nothing executed, nothing created, nothing checked on disk)"' '  mkdir -p "$OUTDIR"; echo "DRY RUN (nothing executed, nothing created, nothing checked on disk)"'
mut Q21 $Q iq "binary checksum not recorded"          '  echo "binary_cksum=$(cksum < "$BIN" 2>&1)"' '  true'
mut Q22 $Q iq "end time not recorded"                 '  echo "end_utc=$END"' '  true'
# ---------------------------------------------------------------- ci0_host.sh
mut H01 $H host "deploy query approval packet CI-1 -> CI-2"  '  deploy:query) approval=CI-1 ;;' '  deploy:query) approval=CI-2 ;;'
mut H02 $H host "deploy trace approval packet CI-2 -> CI-1"  '  deploy:trace) approval=CI-2 ;;' '  deploy:trace) approval=CI-1 ;;'
mut H03 $H host "query approval packet CI-1 -> CI-2"         '  query:*)      approval=CI-1 ;;' '  query:*)      approval=CI-2 ;;'
mut H04 $H host "trace approval packet CI-2 -> CI-1"         '  trace:*)      approval=CI-2 ;;' '  trace:*)      approval=CI-1 ;;'
mut H05 $H host "approval check disabled"                    '  if [ "${CI0_APPROVED:-}" != "$approval" ]; then' '  if false; then'
mut H06 $H host "default mode becomes execute"               'mode=dry
if [ "${1:-}" = "--execute" ]' 'mode=exec
if [ "${1:-}" = "--execute" ]'
mut H07 $H host "existing dest not refused"                  '[ ! -e "$dest/$label" ] || die' 'true || die'
mut H08 $H host "ssh status 255 passed through for query"    'case "$sshrc" in 0|10|11|12) rc=$sshrc ;; *) rc=40;' 'case "$sshrc" in 0|10|11|12|255) rc=$sshrc ;; *) rc=40;'
mut H09 $H host "scp failure reported as 40"                 'if [ "$scprc" -ne 0 ]; then rc=41;' 'if [ "$scprc" -ne 0 ]; then rc=40;'
mut H10 $H host "trace anomaly reported as success"          'if [ "$sshrc" -ne 0 ]; then rc=1; verdict="ANOMALY(wrapper_exit=$sshrc)"; fi' 'if [ "$sshrc" -ne 0 ]; then rc=0; verdict="ANOMALY(wrapper_exit=$sshrc)"; fi'
mut H11 $H host "missing status file reported as success"    '[ -f "$dest/$label/$label.status" ] || { rc=1; verdict="ANOMALY(no status file)"; }' '[ -f "$dest/$label/$label.status" ] || { rc=0; verdict="ANOMALY(no status file)"; }'
mut H12 $H host "filter 8 allowed"                           '0|1|2|3|4|6|7) ;; *) die "bad --filter' '0|1|2|3|4|6|7|8) ;; *) die "bad --filter'
mut H13 $H host "TRACE_ attr allowed"                        'case "$2" in *[!A-Za-z0-9_.=-]*|*TRACE_*|*::*) die "bad --attr: $2" ;; esac' 'case "$2" in *[!A-Za-z0-9_.=-]*|*::*) die "bad --attr: $2" ;; esac'
mut H14 $H host "host timeout shortened"                     'tmo=$((plim + dur + 90))' 'tmo=$((plim + dur + 9))'
mut H15 $H host "relative tracelogger allowed"               '  valid_abs "$tl" || die "bad --tracelogger path"' '  true'
mut H16 $H host "cksum mismatch ignored"                     '|| { echo "CKSUM MISMATCH: $(basename "$f")"; ok=0; }' '|| { echo "CKSUM MISMATCH: $(basename "$f")"; ok=1; }'
mut H17 $H host "query deploy set also copies the trace wrapper" 'files=("$bdir/instr_query" "$here/instrumentation_query.sh")' 'files=("$bdir/instr_query" "$here/instrumentation_query.sh" "$here/trace_wrapper.sh")'
mut H18 $H host "dry-run still contacts the guest"           '    echo "  ssh $SSHO $GUEST '"'"'mkdir -p $GDIR/out'"'"'"' '    ssh -F "$SSHC" "$GUEST" true; echo "  ssh $SSHO $GUEST '"'"'mkdir -p $GDIR/out'"'"'"'
mut H19 $H host "query dry-run creates dest"                 '  echo "mkdir \"$dest/$label\"   # refused if it already exists"' '  mkdir -p "$dest/$label"; echo "mkdir \"$dest/$label\"   # refused if it already exists"'
mut H20 $H host "retry: ssh run twice"                       'timeout "$tmo" ssh -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "$GUEST" "$remote" > "$dest/$label/ssh_stdout.txt" 2> "$dest/$label/ssh_stderr.txt"
sshrc=$?' 'timeout "$tmo" ssh -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "$GUEST" "$remote" > "$dest/$label/ssh_stdout.txt" 2> "$dest/$label/ssh_stderr.txt"
sshrc=$?; timeout "$tmo" ssh -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "$GUEST" "$remote" > /dev/null 2>&1'

# ---------------------------------------------------------------- iq_core.h (C): the core test and the stub-main test
cmut C01 "rc == -1 -> rc == -2"                       '    if (rc == -1) {' '    if (rc == -2) {'
cmut C02 "negative values below -1 not rejected" '    if (rc < 0) {' '    if (rc < -100) {'
cmut C03 "noinstr comparison inverted"                '    if (u == noinstr_value) {' '    if (u != noinstr_value) {'
cmut C04 "support flag test inverted"                 '    if ((u & supp_flag) != 0u) {' '    if ((u & supp_flag) == 0u) {'
cmut C05 "extra bits not masked"                      '        r.extra_bits = u & ~supp_flag;' '        r.extra_bits = u;'
cmut C06 "NOT_INSTRUMENTED exit code 10 -> 11"        '#define IQ_EXIT_NOT_INSTRUMENTED 10' '#define IQ_EXIT_NOT_INSTRUMENTED 11'
cmut C07 "QUERY_FAILED exit code 11 -> 10"            '#define IQ_EXIT_QUERY_FAILED 11' '#define IQ_EXIT_QUERY_FAILED 10'
cmut C08 "UNEXPECTED exit code 12 -> 11"              '#define IQ_EXIT_UNEXPECTED 12' '#define IQ_EXIT_UNEXPECTED 11'
cmut C09 "usage exit code 2 -> 0"                     '#define IQ_EXIT_USAGE 2' '#define IQ_EXIT_USAGE 0'
cmut C10 "verdict name typo"                          '    case IQ_QUERY_FAILED: return "QUERY_FAILED";' '    case IQ_QUERY_FAILED: return "QUERYFAILED";'
cmut C11 "EPERM name wrong"                           '    case EPERM: return "EPERM";' '    case EPERM: return "EACCES";'
cmut C12 "double --dry-run accepted"                  '            if (*dry) {' '            if (0) {'
cmut C13 "unknown argument accepted"                  '            snprintf(err, errn, "unknown argument: %.40s", argv[i]);
            return 1;' '            snprintf(err, errn, "unknown argument: %.40s", argv[i]);
            return 0;'
cmut C14 "INSTRUMENTED exit code 0 -> 1"              '#define IQ_EXIT_INSTRUMENTED 0' '#define IQ_EXIT_INSTRUMENTED 1'

echo "== summary =="
echo "mutants listed: $listed  killed: $killed  survived: $survived  invalid: $invalid  not-applied: $notapplied  equivalent(documented): $equivalent  equiv-killed(stale): $equivkilled"
if [ -z "$only" ] && [ "$survived" -eq 0 ] && [ "$notapplied" -eq 0 ] && [ "$equivkilled" -eq 0 ]; then echo "MUTATION CHECK: PASS"; exit 0; fi
if [ -n "$only" ]; then echo "MUTATION CHECK: subset run (MUT_ONLY=$only)"; [ "$survived" -eq 0 ] && [ "$notapplied" -eq 0 ]; exit $?; fi
echo "MUTATION CHECK: FAIL"; exit 1
