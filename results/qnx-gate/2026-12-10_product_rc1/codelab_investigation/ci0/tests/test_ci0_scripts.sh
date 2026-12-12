#!/bin/bash
# HOST-SIDE tests for the CI-0 shell tooling.  Nothing here touches a guest, a VM, a real tracelogger, a real traceprinter or the network:
# every external program is a shim/fake from tests/fixtures (shims: id pidin on sleep cp ssh scp; fakebin: tracelogger probe instr_query).
# usage: test_ci0_scripts.sh [SHELL_UNDER_TEST]      default "dash"; e.g. "bash --posix".  The guest scripts are run under that shell;
#        ci0_host.sh always runs under bash (it is a Git Bash script).
# env:   CI0_SCRIPTS_DIR  directory holding the scripts under test (default: the parent of this file's directory; the mutation check points it at a mutant copy)
#        TEST_GROUPS      space-separated group names to run (default all): usage_w dry_w pre_w ok_w err_w cleanup_w iq host static
#        VERBOSE=1        print every passing check too
# Everything is created in one mktemp directory that is removed on exit (the final line says whether it was).
# Result line:  CI0_SHELL_TESTS shell=<sh> checks=<n> failed=<n>      exit status 0 only if failed=0.

SHT_STR=${1:-dash}
read -ra SHC <<< "$SHT_STR"
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=${CI0_SCRIPTS_DIR:-"$(cd "$HERE/.." && pwd)"}
FIXSRC="$HERE/fixtures"

T=$(mktemp -d /tmp/ci0test.XXXXXX) || exit 99
case "$T" in *" "*) echo "temp dir has a space"; exit 99 ;; esac
SPAWNED="$T/spawned.pids"; : > "$SPAWNED"
finish() {
  while read -r p; do [ -n "$p" ] && kill -9 "$p" 2>/dev/null; done < "$SPAWNED"
  rm -rf "$T"
  if [ -e "$T" ]; then echo "TEMP_DIR_REMOVED=no ($T)"; else echo "TEMP_DIR_REMOVED=yes"; fi
}
trap finish EXIT

mkdir -p "$T/scripts" "$T/fix"
cp "$SRC/trace_wrapper.sh" "$SRC/instrumentation_query.sh" "$SRC/ci0_host.sh" "$T/scripts/" || exit 99
cp -r "$FIXSRC/shims" "$FIXSRC/fakebin" "$T/fix/" || exit 99
chmod +x "$T"/scripts/* "$T"/fix/shims/* "$T"/fix/fakebin/*
BIN="$T/fix/fakebin"
PATH="$T/fix/shims:$PATH"; export PATH
W=("${SHC[@]}" "$T/scripts/trace_wrapper.sh")
Q=("${SHC[@]}" "$T/scripts/instrumentation_query.sh")
H=(bash "$T/scripts/ci0_host.sh")

N=0; NF=0; CUR=-; UN=0; RC=0; OUTF=; ERRF=
ok()   { N=$((N + 1)); [ -z "${VERBOSE:-}" ] || echo "ok: $CUR: $1"; }
fail() { N=$((N + 1)); NF=$((NF + 1)); echo "NOT OK: $CUR: $1"; }
t_eq()    { if [ "$2" = "$3" ]; then ok "$1"; else fail "$1 (got '$2', want '$3')"; fi; }
t_has()   { if grep -qF -- "$3" "$2" 2>/dev/null; then ok "$1"; else fail "$1 (missing '$3' in $2)"; fi; }
t_line()  { if grep -qxF -- "$3" "$2" 2>/dev/null; then ok "$1"; else fail "$1 (no exact line '$3' in $2)"; fi; }
t_re()    { if grep -qE -- "$3" "$2" 2>/dev/null; then ok "$1"; else fail "$1 (no match of '$3' in $2)"; fi; }
t_not()   { if grep -qF -- "$3" "$2" 2>/dev/null; then fail "$1 (unexpected '$3' in $2)"; else ok "$1"; fi; }
t_exists(){ if [ -e "$2" ]; then ok "$1"; else fail "$1 (missing $2)"; fi; }
t_absent(){ if [ ! -e "$2" ]; then ok "$1"; else fail "$1 (unexpected $2)"; fi; }
t_alive() { if kill -0 "$2" 2>/dev/null && [ "$(sed 's/^.*) //' /proc/$2/stat 2>/dev/null | cut -c1)" != Z ]; then ok "$1"; else fail "$1 (pid $2 not alive)"; fi; }
t_dead()  { if kill -0 "$2" 2>/dev/null && [ "$(sed 's/^.*) //' /proc/$2/stat 2>/dev/null | cut -c1)" != Z ]; then fail "$1 (pid $2 still alive)"; else ok "$1"; fi; }
want() { [ -z "${TEST_GROUPS:-}" ] && return 0; case " $TEST_GROUPS " in *" $1 "*) return 0 ;; esac; return 1; }

newcase() {
  CUR=$1; C="$T/cases/$1"; rm -rf "$C"; mkdir -p "$C/state" "$C/shmem" "$C/ev"
  export FAKE_STATE="$C/state" CI0_SHMEM_DIR="$C/shmem" CI0_DEVTF="$C/devtf_absent" FAKE_SLEEP_DIV=20
  unset FAKE_UID FAKE_TL_MODE FAKE_PROBE_MODE FAKE_IQ_MODE FAKE_PIDIN_FAIL FAKE_CP_BAD FAKE_SSH_RC FAKE_SSH_OUT FAKE_SCP_RC FAKE_SCP_SRC FAKE_CORRUPT TRACELOGGER_ARGS
  OUT="$C/ev/out1"; L=t1; UN=0
}
run() { # name cmd...   (60 s hard limit per command)
  local n=$1; shift
  timeout 60 "$@" > "$C/$n.out" 2> "$C/$n.err"; RC=$?
  OUTF="$C/$n.out"; ERRF="$C/$n.err"
}
args() { # label outdir dur plim tl [extra...]; "-" omits that option
  A=()
  [ "$1" = - ] || A+=(--label "$1"); [ "$2" = - ] || A+=(--outdir "$2"); [ "$3" = - ] || A+=(--duration "$3")
  [ "$4" = - ] || A+=(--probe-limit "$4"); [ "$5" = - ] || A+=(--tracelogger "$5")
  shift 5; A+=("$@")
}
spawn_registered() { # name -> SPID: a live fake process registered in the fake pidin table under /fake/<name>
  /bin/sleep 60 & SPID=$!; disown "$SPID" 2>/dev/null
  echo "$SPID" >> "$SPAWNED"
  echo "$SPID /fake/$1" >> "$FAKE_STATE/procs"
}
tlcmd() { echo "$BIN/tracelogger -f $CI0_SHMEM_DIR/ci0_$L.kev -s ${1:-5} -A CI0_LABEL=$L -v"; }

# ================================================================== usage_w: wrapper argument validation (exit 20, nothing created)
if want usage_w; then
  newcase usage_w
  uw() { local d=$1; shift; UN=$((UN + 1)); run "u$UN" "${W[@]}" "$@"
    t_eq "usage_w: $d: exit 20" "$RC" 20; t_absent "usage_w: $d: no outdir" "$OUT"
    t_eq "usage_w: $d: stdout empty" "$(wc -c < "$OUTF" | tr -d ' ')" 0; t_has "usage_w: $d: message on stderr" "$ERRF" "trace_wrapper.sh"; }
  TLB="$BIN/tracelogger"; PRB="$BIN/probe"
  long48=$(printf 'a%.0s' $(seq 48))
  args t1 "$OUT" 5 20 "$TLB" -- "$PRB";           ok_args=("${A[@]}")
  uw "no arguments"
  args - "$OUT" 5 20 "$TLB" -- "$PRB";            uw "missing --label" "${A[@]}"
  args t1 - 5 20 "$TLB" -- "$PRB";                uw "missing --outdir" "${A[@]}"
  args t1 "$OUT" - 20 "$TLB" -- "$PRB";           uw "missing --duration" "${A[@]}"
  args t1 "$OUT" 5 - "$TLB" -- "$PRB";            uw "missing --probe-limit" "${A[@]}"
  args t1 "$OUT" 5 20 - -- "$PRB";                uw "missing --tracelogger" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB";                     uw "missing probe (no --)" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --;                  uw "-- without probe" "${A[@]}"
  args "a/b" "$OUT" 5 20 "$TLB" -- "$PRB";        uw "label with slash" "${A[@]}"
  args "a b" "$OUT" 5 20 "$TLB" -- "$PRB";        uw "label with space" "${A[@]}"
  args "" "$OUT" 5 20 "$TLB" -- "$PRB";           uw "empty label" "${A[@]}"
  args "$long48" "$OUT" 5 20 "$TLB" -- "$PRB";    uw "label of 48 characters" "${A[@]}"
  args 'a;b' "$OUT" 5 20 "$TLB" -- "$PRB";        uw "label with semicolon" "${A[@]}"
  args t1 "rel/dir" 5 20 "$TLB" -- "$PRB";        uw "relative outdir" "${A[@]}"
  args t1 "/tmp/x/../y" 5 20 "$TLB" -- "$PRB";    uw "outdir with .." "${A[@]}"
  args t1 "/tmp/a;b" 5 20 "$TLB" -- "$PRB";       uw "outdir with semicolon" "${A[@]}"
  args t1 "/tmp/a b" 5 20 "$TLB" -- "$PRB";       uw "outdir with space" "${A[@]}"
  args t1 "$OUT" 4 20 "$TLB" -- "$PRB";           uw "duration 4" "${A[@]}"
  args t1 "$OUT" 121 20 "$TLB" -- "$PRB";         uw "duration 121" "${A[@]}"
  args t1 "$OUT" abc 20 "$TLB" -- "$PRB";         uw "duration abc" "${A[@]}"
  args t1 "$OUT" 0 20 "$TLB" -- "$PRB";           uw "duration 0" "${A[@]}"
  args t1 "$OUT" -5 20 "$TLB" -- "$PRB";          uw "duration negative" "${A[@]}"
  args t1 "$OUT" 1234567 20 "$TLB" -- "$PRB";     uw "duration with 7 digits" "${A[@]}"
  args t1 "$OUT" 5 19 "$TLB" -- "$PRB";           uw "probe-limit 19" "${A[@]}"
  args t1 "$OUT" 5 601 "$TLB" -- "$PRB";          uw "probe-limit 601" "${A[@]}"
  args t1 "$OUT" 5 x "$TLB" -- "$PRB";            uw "probe-limit x" "${A[@]}"
  args t1 "$OUT" 5 20 "tracelogger" -- "$PRB";    uw "relative tracelogger" "${A[@]}"
  args t1 "$OUT" 5 20 "/usr/../bin/tl" -- "$PRB"; uw "tracelogger with .." "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --filter 5 -- "$PRB";   uw "filter 5 (unused class)" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --filter 8 -- "$PRB";   uw "filter 8 (Hypervisor class: not in the common set)" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --filter 9 -- "$PRB";   uw "filter 9" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --filter x -- "$PRB";   uw "filter x" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --filter 0 --filter 1 --filter 2 --filter 3 --filter 4 --filter 6 --filter 7 -- "$PRB"; uw "seven filters" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --attr novalue -- "$PRB";   uw "attr without =" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --attr 'a::b=c' -- "$PRB";  uw "attr with ::" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --attr TRACE_X=1 -- "$PRB"; uw "attr key with TRACE_" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --attr a=TRACE_Y -- "$PRB"; uw "attr value with TRACE_" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --attr a=b=c -- "$PRB";     uw "attr value with =" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --attr =v -- "$PRB";        uw "attr empty key" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --attr 'k=v w' -- "$PRB";   uw "attr value with space" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --attr a=1 --attr b=2 --attr c=3 --attr d=4 --attr e=5 --attr f=6 --attr g=7 --attr h=8 --attr i=9 -- "$PRB"; uw "nine attrs" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --buffers 0 -- "$PRB";     uw "buffers 0" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --buffers 65 -- "$PRB";    uw "buffers 65" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --buffers x -- "$PRB";     uw "buffers x" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --max-size 12G -- "$PRB";  uw "max-size 12G" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --max-size K -- "$PRB";    uw "max-size K" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --max-size 1K2 -- "$PRB";  uw "max-size 1K2" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --max-size "" -- "$PRB";   uw "max-size empty" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" --bogus -- "$PRB";         uw "unknown option" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" -- "rel/probe";            uw "relative probe" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" -- "$PRB" 'a;b';           uw "probe arg with ;" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" -- "$PRB" 'a b';           uw "probe arg with space" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" -- "$PRB" '$(id)';         uw "probe arg with \$(" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" -- "$PRB" '';              uw "empty probe arg" "${A[@]}"
  args t1 "$OUT" 5 20 "$TLB" -- "/tmp/a/../b";          uw "probe path with .." "${A[@]}"
  uw "duplicate --label" --label t1 "${ok_args[@]}"
  uw "duplicate --duration" "${ok_args[@]:0:0}" --duration 6 "${ok_args[@]}"
  uw "dry-run and execute both" --dry-run --execute "${ok_args[@]}"
  uw "execute twice" --execute --execute "${ok_args[@]}"
  uw "--label without value" --label
  uw "--filter without value" "${ok_args[@]:0:10}" --filter
  uw "cleanup with a probe" --cleanup --label t1 --outdir "$OUT" -- "$PRB"
  uw "cleanup with --duration" --cleanup --label t1 --outdir "$OUT" --duration 5
  uw "cleanup without label" --cleanup --outdir "$OUT"
  uw "cleanup with bad label" --cleanup --label 'a/b' --outdir "$OUT"
  uw "cleanup with relative outdir" --cleanup --label t1 --outdir rel
  # the same refusal must hold in --execute mode and must not start anything
  run ux "${W[@]}" --execute --label 'a/b' --outdir "$OUT" --duration 5 --probe-limit 20 --tracelogger "$TLB" -- "$PRB"
  t_eq "usage_w: execute with bad label: exit 20" "$RC" 20; t_absent "usage_w: execute with bad label: tracelogger never run" "$FAKE_STATE/tl.cmdline"
  t_absent "usage_w: execute with bad label: outdir not created" "$OUT"
fi

# ================================================================== dry_w: dry run prints everything and executes nothing
if want dry_w; then
  for variant in default explicit; do
    newcase "dry_w_$variant"
    mode=(); [ "$variant" = explicit ] && mode=(--dry-run)
    FAKE_UID=1000; export FAKE_UID                      # a dry run must not check privileges
    run d "${W[@]}" "${mode[@]}" --label "$L" --outdir "$OUT" --duration 5 --probe-limit 20 --tracelogger "/nonexistent/tracelogger" -- /nonexistent/probe a=1 b=2
    t_eq "dry_w/$variant: exit 0 (no disk or privilege checks)" "$RC" 0
    t_has "dry_w/$variant: says DRY RUN" "$OUTF" "DRY RUN"
    t_line "dry_w/$variant: exact tracelogger command" "$OUTF" "  /nonexistent/tracelogger -f $CI0_SHMEM_DIR/ci0_t1.kev -s 5 -A CI0_LABEL=t1 -v"
    t_line "dry_w/$variant: exact probe command" "$OUTF" "  /nonexistent/probe a=1 b=2"
    t_has "dry_w/$variant: states root required" "$OUTF" "root REQUIRED"
    t_has "dry_w/$variant: lists the status file" "$OUTF" "$OUT/t1.status"
    t_has "dry_w/$variant: lists the kev copy" "$OUTF" "$OUT/t1.kev"
    t_has "dry_w/$variant: lists the meta file" "$OUTF" "$OUT/t1.meta.txt"
    t_has "dry_w/$variant: names the RAM temp file" "$OUTF" "$CI0_SHMEM_DIR/ci0_t1.kev"
    t_has "dry_w/$variant: states the cleanup" "$OUTF" "cleanup:"
    t_has "dry_w/$variant: states the exit map" "$OUTF" "exit map:"
    t_has "dry_w/$variant: disclaims target proof" "$OUTF" "does not prove"
    grep -F "ci0_t1.kev" "$OUTF" | grep -F -- " -s 5 " > "$C/tlline.txt"; t_has "dry_w/$variant: tracelogger command line isolated" "$C/tlline.txt" "-v"
    t_not "dry_w/$variant: no -M option in the tracelogger command" "$C/tlline.txt" " -M "
    t_not "dry_w/$variant: no -u option in the tracelogger command" "$C/tlline.txt" " -u "
    t_absent "dry_w/$variant: outdir not created" "$OUT"
    t_absent "dry_w/$variant: parent evidence dir untouched" "$OUT/t1.status"
    t_absent "dry_w/$variant: RAM file not created" "$CI0_SHMEM_DIR/ci0_t1.kev"
    t_absent "dry_w/$variant: tracelogger not run" "$FAKE_STATE/tl.cmdline"
    t_absent "dry_w/$variant: probe not run" "$FAKE_STATE/probe.cmdline"
    t_absent "dry_w/$variant: no watchdog started" "$FAKE_STATE/on.log"
    t_absent "dry_w/$variant: no process registered" "$FAKE_STATE/procs"
    t_eq "dry_w/$variant: stderr empty" "$(wc -c < "$ERRF" | tr -d ' ')" 0
  done
  newcase dry_w_opts
  run d "${W[@]}" --label t1 --outdir "$OUT" --duration 30 --probe-limit 90 --tracelogger "$BIN/tracelogger" --filter 1 --filter 2 --buffers 4 --max-size 8M --ring --wide --attr scen=a1 --attr x.y=z-1 -- "$BIN/probe"
  t_eq "dry_w/opts: exit 0" "$RC" 0
  t_line "dry_w/opts: exact full option order" "$OUTF" "  $BIN/tracelogger -f $CI0_SHMEM_DIR/ci0_t1.kev -s 30 -F 1 -F 2 -k 4 -S 8M -r -w -A CI0_LABEL=t1 -A scen=a1 -A x.y=z-1 -v"
  t_has "dry_w/opts: probe watchdog bound printed (probe-limit + 10)" "$OUTF" "probe killed after 100 s"
  t_has "dry_w/opts: tracelogger watchdog bound printed (duration + 10)" "$OUTF" "after 40 s"
  t_line "dry_w/opts: probe without arguments" "$OUTF" "  $BIN/probe "
  t_has "dry_w/opts: -F disables note printed when filters are used" "$OUTF" "-F N DISABLES event class N"
  newcase dry_w_nofilter
  run d "${W[@]}" --label t1 --outdir "$OUT" --duration 5 --probe-limit 20 --tracelogger "$BIN/tracelogger" -- "$BIN/probe"
  t_not "dry_w/nofilter: no -F note without filters" "$OUTF" "DISABLES"
  t_absent "dry_w/opts: nothing run" "$FAKE_STATE/tl.cmdline"
  # dry-run of cleanup must not kill a live recorded process nor remove the RAM copy
  newcase dry_w_cleanup
  spawn_registered tracelogger; mkdir -p "$OUT"; echo hello > "$CI0_SHMEM_DIR/ci0_t1.kev"
  { echo "tracelogger_pid=$SPID"; echo "tracelogger_name=tracelogger"; } > "$OUT/t1.pids.txt"
  run dc "${W[@]}" --cleanup --label t1 --outdir "$OUT"
  t_eq "dry_w/cleanup: exit 0" "$RC" 0; t_has "dry_w/cleanup: says DRY RUN" "$OUTF" "DRY RUN"
  t_has "dry_w/cleanup: states it never kills by name" "$OUTF" "kill by name"
  t_alive "dry_w/cleanup: recorded process still alive" "$SPID"
  t_exists "dry_w/cleanup: RAM copy still there" "$CI0_SHMEM_DIR/ci0_t1.kev"
  t_exists "dry_w/cleanup: evidence untouched" "$OUT/t1.pids.txt"
fi

# ================================================================== pre_w: execute-mode refusals (21 / 22): nothing is started
if want pre_w; then
  pre() { # name expected_rc stderr_pattern  (case already prepared; runs the standard execute command)
    args t1 "$OUT" 5 20 "$TLX" -- "$PRX" a=1
    run "$1" "${W[@]}" --execute "${A[@]}"
    t_eq "pre_w/$1: exit $2" "$RC" "$2"; t_has "pre_w/$1: reason on stderr" "$ERRF" "$3"
    t_absent "pre_w/$1: tracelogger never run" "$FAKE_STATE/tl.cmdline"; t_absent "pre_w/$1: probe never run" "$FAKE_STATE/probe.cmdline"
    [ -n "${KEEPRAM:-}" ] || t_absent "pre_w/$1: no RAM file" "$CI0_SHMEM_DIR/ci0_t1.kev"
  }
  TLX="$BIN/tracelogger"; PRX="$BIN/probe"
  newcase pre_notroot;  FAKE_UID=1000; export FAKE_UID; pre notroot 21 "must run as root"; t_absent "pre_w/notroot: outdir not created" "$OUT"
  newcase pre_envargs;  export TRACELOGGER_ARGS="-M"; pre envargs 21 "TRACELOGGER_ARGS"; t_absent "pre_w/envargs: outdir not created" "$OUT"
  newcase pre_envempty; export TRACELOGGER_ARGS=""; pre envempty 21 "TRACELOGGER_ARGS"
  newcase pre_notl;     TLX="$C/none/tracelogger"; pre notl 21 "tracelogger missing"; TLX="$BIN/tracelogger"
  newcase pre_tlnox;    cp "$BIN/tracelogger" "$C/tl_noexec"; chmod -x "$C/tl_noexec"; TLX="$C/tl_noexec"; pre tlnox 21 "tracelogger missing or not executable"; TLX="$BIN/tracelogger"
  newcase pre_noprobe;  PRX="$C/none/probe"; pre noprobe 21 "probe missing"; PRX="$BIN/probe"
  newcase pre_probenox; cp "$BIN/probe" "$C/probe_noexec"; chmod -x "$C/probe_noexec"; PRX="$C/probe_noexec"; pre probenox 21 "probe missing or not executable"; PRX="$BIN/probe"
  newcase pre_noon
    mkdir -p "$C/shims_noon"; for f in "$T"/fix/shims/*; do [ "${f##*/}" = on ] || cp "$f" "$C/shims_noon/"; done
    OLDPATH=$PATH; PATH="$C/shims_noon:${OLDPATH#"$T/fix/shims:"}"; pre noon 21 "\`on\` not found"; PATH=$OLDPATH
  newcase pre_nopidin
    mkdir -p "$C/shims_nopidin"; for f in "$T"/fix/shims/*; do [ "${f##*/}" = pidin ] || cp "$f" "$C/shims_nopidin/"; done
    OLDPATH=$PATH; PATH="$C/shims_nopidin:${OLDPATH#"$T/fix/shims:"}"; pre nopidin 21 "\`pidin\` not found"; PATH=$OLDPATH
  newcase pre_pidinfail; FAKE_PIDIN_FAIL=1; export FAKE_PIDIN_FAIL; pre pidinfail 21 "cannot verify process state"
  for nm in tracelogger timefenced tf_hog tf_periodic tf_ipc; do
    newcase "pre_run_$nm"; spawn_registered "$nm"; pre "run_$nm" 21 "a $nm process is already running"
    t_alive "pre_w/run_$nm: the foreign process was not touched" "$SPID"
  done
  newcase pre_devtf;   : > "$CI0_DEVTF"; pre devtf 21 "exists (a TimeFence resource manager"
  newcase pre_kevexists; echo old > "$CI0_SHMEM_DIR/ci0_t1.kev"; KEEPRAM=1; pre kevexists 21 "already exists"; KEEPRAM=
    t_eq "pre_w/kevexists: existing RAM file left unchanged" "$(cat "$CI0_SHMEM_DIR/ci0_t1.kev")" old
  newcase pre_outexists; mkdir -p "$OUT"; echo keep > "$OUT/marker"; pre outexists 22 "already exists (evidence is never overwritten)"
    t_eq "pre_w/outexists: existing evidence directory untouched" "$(ls "$OUT")" marker; t_eq "pre_w/outexists: marker content" "$(cat "$OUT/marker")" keep
  newcase pre_noparent;  OUT="$C/nonexistent_parent/out1"; pre noparent 22 "parent directory does not exist"
fi

# ================================================================== ok_w: successful runs
if want ok_w; then
  newcase ok_w
  P="$OUT/t1"
  args t1 "$OUT" 5 20 "$BIN/tracelogger" --filter 1 --filter 2 --buffers 4 --max-size 8M --attr scen=a1 -- "$BIN/probe" a=1 b=2
  run ok "${W[@]}" --execute "${A[@]}"
  t_eq "ok_w: exit 0" "$RC" 0
  for f in meta.txt procs_before.txt procs_after.txt pids.txt tracelogger.out probe.stdout.txt probe.stderr.txt kev status; do t_exists "ok_w: evidence file $f" "$P.$f"; done
  EXP="$BIN/tracelogger -f $CI0_SHMEM_DIR/ci0_t1.kev -s 5 -F 1 -F 2 -k 4 -S 8M -A CI0_LABEL=t1 -A scen=a1 -v"
  t_eq "ok_w: tracelogger really received the documented command" "$(cat "$FAKE_STATE/tl.cmdline")" "$EXP"
  t_eq "ok_w: probe really received its arguments" "$(cat "$FAKE_STATE/probe.cmdline")" "$BIN/probe a=1 b=2"
  t_eq "ok_w: tracelogger started before the probe" "$(tr '\n' ' ' < "$FAKE_STATE/order")" "tl probe "
  t_not "ok_w: -M never used" "$FAKE_STATE/tl.cmdline" " -M"
  t_not "ok_w: -u never used" "$FAKE_STATE/tl.cmdline" " -u"
  t_has "ok_w: status tracelogger_exit=0" "$P.status" "tracelogger_exit=0"
  t_has "ok_w: status probe_exit=0" "$P.status" "probe_exit=0"
  t_has "ok_w: status kev_state" "$P.status" "kev_state=copied_verified"
  t_has "ok_w: status cleanup ok" "$P.status" "cleanup=ok"
  t_has "ok_w: status no failures" "$P.status" "failures="
  t_line "ok_w: status wrapper_exit=0" "$P.status" "wrapper_exit=0"
  t_line "ok_w: no watchdog (probe)" "$P.status" "watchdog_probe_fired=no"
  t_line "ok_w: no watchdog (tracelogger)" "$P.status" "watchdog_tracelogger_fired=no"
  t_re "ok_w: kev_bytes numeric and nonzero" "$P.status" '^kev_bytes=[1-9][0-9]*$'
  t_re "ok_w: kev_cksum recorded" "$P.status" '^kev_cksum=[0-9]+ [0-9]+$'
  t_re "ok_w: end_utc ISO format" "$P.status" '^end_utc=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$'
  t_re "ok_w: start_utc ISO format" "$P.meta.txt" '^start_utc=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$'
  t_line "ok_w: meta label" "$P.meta.txt" "label=t1"
  t_line "ok_w: meta records the tracelogger command" "$P.meta.txt" "tracelogger_cmdline=$BIN/tracelogger -f $CI0_SHMEM_DIR/ci0_t1.kev -s 5 -F 1 -F 2 -k 4 -S 8M -A CI0_LABEL=t1 -A scen=a1 -v"
  t_line "ok_w: meta records the probe command" "$P.meta.txt" "probe_cmdline=$BIN/probe a=1 b=2"
  t_line "ok_w: meta records the environment check" "$P.meta.txt" "env_TRACELOGGER_ARGS=unset"
  t_re "ok_w: meta has tracelogger cksum" "$P.meta.txt" '^tracelogger_cksum=[0-9]+ [0-9]+$'
  t_re "ok_w: meta has probe cksum" "$P.meta.txt" '^probe_cksum=[0-9]+ [0-9]+$'
  t_has "ok_w: meta has wrapper args" "$P.meta.txt" "wrapper_args=--execute --label t1"
  t_has "ok_w: meta has uname" "$P.meta.txt" "uname="; t_has "ok_w: meta has id" "$P.meta.txt" "id=uid=0"
  t_re "ok_w: pids tracelogger_pid" "$P.pids.txt" '^tracelogger_pid=[0-9]+$'
  t_re "ok_w: pids probe_pid" "$P.pids.txt" '^probe_pid=[0-9]+$'
  t_re "ok_w: pids tracelogger guard" "$P.pids.txt" '^tl_guard_pid=[0-9]+$'
  t_re "ok_w: pids probe guard" "$P.pids.txt" '^probe_guard_pid=[0-9]+$'
  t_line "ok_w: pids tracelogger name" "$P.pids.txt" "tracelogger_name=tracelogger"
  t_line "ok_w: pids probe name" "$P.pids.txt" "probe_name=probe"
  t_eq "ok_w: kev copy content" "$(cat "$P.kev")" FAKE_KEV_FIXTURE_NOT_A_TRACE
  t_absent "ok_w: RAM copy removed" "$CI0_SHMEM_DIR/ci0_t1.kev"
  t_has "ok_w: tracelogger original output preserved" "$P.tracelogger.out" "tracelogger: fake ok"
  t_has "ok_w: probe stdout preserved" "$P.probe.stdout.txt" "probe stdout line"
  t_has "ok_w: probe stderr preserved" "$P.probe.stderr.txt" "probe stderr line"
  t_eq "ok_w: two watchdogs at priority 55" "$(grep -c '^-p 55 sh -c' "$FAKE_STATE/on.log")" 2
  t_has "ok_w: probe watchdog bound (probe-limit 20 -> 7 ticks of 5 s)" "$FAKE_STATE/on.log" "-lt 7"
  t_has "ok_w: tracelogger watchdog bound (duration 5 -> 4 ticks of 5 s)" "$FAKE_STATE/on.log" "-lt 4"
  t_has "ok_w: probe watchdog uses SIGKILL on the recorded PID only" "$FAKE_STATE/on.log" "kill -KILL "
  t_has "ok_w: tracelogger watchdog asks with SIGINT first" "$FAKE_STATE/on.log" "kill -INT "
  t_not "ok_w: no watchdog signals by name" "$FAKE_STATE/on.log" "killall"
  t_has "ok_w: wrapper prints the status" "$OUTF" "wrapper_exit=0"
  t_has "ok_w: procs_before recorded" "$P.procs_before.txt" "pid Arguments"
  # a second run under another label proves that nothing from the first is overwritten
  OUT2="$C/ev/out2"; L=t2
  args t2 "$OUT2" 5 20 "$BIN/tracelogger" -- "$BIN/probe"
  run ok2 "${W[@]}" --execute "${A[@]}"
  t_eq "ok_w: second run exit 0" "$RC" 0; t_exists "ok_w: first run evidence still present" "$P.status"; t_exists "ok_w: second run evidence" "$OUT2/t2.status"
  t_line "ok_w: second run meta has its own label" "$OUT2/t2.meta.txt" "label=t2"
fi

# ================================================================== err_w: exit-code propagation and error handling
if want err_w; then
  ew() { # name tl_mode probe_mode expected_rc
    newcase "err_$1"; P="$OUT/t1"
    [ "$2" = - ] || { FAKE_TL_MODE=$2; export FAKE_TL_MODE; }
    [ "$3" = - ] || { FAKE_PROBE_MODE=$3; export FAKE_PROBE_MODE; }
    args t1 "$OUT" 5 20 "$BIN/tracelogger" -- "$BIN/probe"
    run e "${W[@]}" --execute "${A[@]}"
    t_eq "err_w/$1: exit $4" "$RC" "$4"; t_exists "err_w/$1: status file written" "$P.status"
    t_has "err_w/$1: exit recorded in status" "$P.status" "wrapper_exit=$4"; t_exists "err_w/$1: evidence kept" "$P.meta.txt"
  }
  ew tl_fail fail - 23
    t_has "err_w/tl_fail: original tracelogger error preserved" "$P.tracelogger.out" "fake failure (mode fail)"
    t_has "err_w/tl_fail: tracelogger exit recorded" "$P.status" "tracelogger_exit=3"; t_has "err_w/tl_fail: reason recorded" "$P.status" "tracelogger_failed_early"
    t_absent "err_w/tl_fail: the probe was NOT run" "$FAKE_STATE/probe.cmdline"; t_line "err_w/tl_fail: probe_exit not_run" "$P.status" "probe_exit=not_run"
    t_absent "err_w/tl_fail: no RAM file left" "$CI0_SHMEM_DIR/ci0_t1.kev"
  ew tl_early early - 23
    t_absent "err_w/tl_early: the probe was NOT run" "$FAKE_STATE/probe.cmdline"; t_has "err_w/tl_early: reason recorded" "$P.status" "tracelogger_failed_early"
  ew tl_nokev nokev - 26
    t_line "err_w/tl_nokev: kev_state=missing" "$P.status" "kev_state=missing"; t_has "err_w/tl_nokev: reason" "$P.status" "collect_kev_missing"
    t_exists "err_w/tl_nokev: the probe still ran" "$FAKE_STATE/probe.cmdline"
  ew tl_failmid failmid - 23
    t_has "err_w/tl_failmid: tracelogger exit 4 recorded" "$P.status" "tracelogger_exit=4"; t_line "err_w/tl_failmid: kev still collected" "$P.status" "kev_state=copied_verified"
    t_has "err_w/tl_failmid: late error preserved" "$P.tracelogger.out" "fake late failure"
  ew probe_fail - fail 24
    t_has "err_w/probe_fail: probe_exit=7" "$P.status" "probe_exit=7"; t_line "err_w/probe_fail: kev still collected" "$P.status" "kev_state=copied_verified"
    t_absent "err_w/probe_fail: RAM copy removed" "$CI0_SHMEM_DIR/ci0_t1.kev"; t_has "err_w/probe_fail: stderr preserved" "$P.probe.stderr.txt" "probe stderr line"
  ew probe_hang - hang 25
    t_line "err_w/probe_hang: probe watchdog fired" "$P.status" "watchdog_probe_fired=yes"; t_has "err_w/probe_hang: probe killed (137)" "$P.status" "probe_exit=137"
    t_line "err_w/probe_hang: tracelogger watchdog quiet" "$P.status" "watchdog_tracelogger_fired=no"
    PP=$(sed -n 's/^probe_pid=//p' "$P.pids.txt"); t_dead "err_w/probe_hang: probe is dead" "$PP"; t_has "err_w/probe_hang: cleanup ok" "$P.status" "cleanup=ok"
  ew tl_hang hang - 25
    t_line "err_w/tl_hang: tracelogger watchdog fired" "$P.status" "watchdog_tracelogger_fired=yes"; t_line "err_w/tl_hang: probe watchdog quiet" "$P.status" "watchdog_probe_fired=no"
    TP=$(sed -n 's/^tracelogger_pid=//p' "$P.pids.txt"); t_dead "err_w/tl_hang: tracelogger is dead" "$TP"; t_line "err_w/tl_hang: kev still collected" "$P.status" "kev_state=copied_verified"
  # regression: the probe outlives the tracelogger window (duration+10 s); the tracelogger watchdog must NOT fire after tracelogger exited
  ew slow_probe - slow 0
    t_line "err_w/slow_probe: tracelogger watchdog stayed quiet" "$P.status" "watchdog_tracelogger_fired=no"; t_line "err_w/slow_probe: probe watchdog quiet" "$P.status" "watchdog_probe_fired=no"
  ew prec_23_24 failmid fail 23
    t_has "err_w/prec_23_24: both recorded" "$P.status" "probe_exit_not_zero"; t_has "err_w/prec_23_24: both recorded (2)" "$P.status" "tracelogger_exit_not_zero"
  ew prec_25_23 failmid hang 25
  ew tl_leak leak - 26
    t_has "err_w/tl_leak: leftover tracelogger detected" "$P.status" "cleanup=FAIL_tracelogger_alive"
    [ -f "$FAKE_STATE/tlleak.pid" ] && echo "$(cat "$FAKE_STATE/tlleak.pid")" >> "$SPAWNED"
  ew leak - leak 26
    t_has "err_w/leak: cleanup failure recorded" "$P.status" "cleanup=FAIL_probe_alive"
    [ -f "$FAKE_STATE/leak.pid" ] && echo "$(cat "$FAKE_STATE/leak.pid")" >> "$SPAWNED"
  newcase err_cpbad; P="$OUT/t1"; export FAKE_CP_BAD=1
  args t1 "$OUT" 5 20 "$BIN/tracelogger" -- "$BIN/probe"
  run e "${W[@]}" --execute "${A[@]}"
  t_eq "err_w/cpbad: exit 26" "$RC" 26; t_line "err_w/cpbad: copy not trusted" "$P.status" "kev_state=copy_unverified"
  t_has "err_w/cpbad: cleanup failure recorded" "$P.status" "cleanup=FAIL_kev_copy_unverified"
  t_exists "err_w/cpbad: the RAM copy is KEPT (not deleted after a failed verification)" "$CI0_SHMEM_DIR/ci0_t1.kev"
  unset FAKE_CP_BAD
  run cl "${W[@]}" --execute --cleanup --label t1 --outdir "$OUT"
  t_eq "err_w/cpbad: explicit cleanup exit 0" "$RC" 0; t_absent "err_w/cpbad: cleanup removed the RAM copy" "$CI0_SHMEM_DIR/ci0_t1.kev"; t_exists "err_w/cpbad: cleanup left the evidence" "$P.status"
fi

# ================================================================== cleanup_w: explicit cleanup procedure
if want cleanup_w; then
  newcase cleanup_ok; P="$OUT/t1"; mkdir -p "$OUT"
  spawn_registered tracelogger; TPID=$SPID; spawn_registered probe; PPID_=$SPID
  echo FAKEKEV > "$CI0_SHMEM_DIR/ci0_t1.kev"; echo keep > "$OUT/other.txt"
  { echo "shmem_file=$CI0_SHMEM_DIR/ci0_t1.kev"; echo "tracelogger_name=tracelogger"; echo "probe_name=probe"; echo "tracelogger_pid=$TPID"; echo "probe_pid=$PPID_"; } > "$P.pids.txt"
  run c "${W[@]}" --execute --cleanup --label t1 --outdir "$OUT"
  t_eq "cleanup_w/ok: exit 0" "$RC" 0
  t_dead "cleanup_w/ok: recorded tracelogger killed" "$TPID"; t_dead "cleanup_w/ok: recorded probe killed" "$PPID_"
  t_absent "cleanup_w/ok: RAM copy removed" "$CI0_SHMEM_DIR/ci0_t1.kev"
  t_exists "cleanup_w/ok: evidence directory kept" "$OUT"; t_exists "cleanup_w/ok: pids file kept" "$P.pids.txt"; t_eq "cleanup_w/ok: other evidence untouched" "$(cat "$OUT/other.txt")" keep
  t_has "cleanup_w/ok: reports what it did" "$OUTF" "killing recorded tracelogger pid $TPID"
  run c2 "${W[@]}" --execute --cleanup --label t1 --outdir "$OUT"
  t_eq "cleanup_w/ok: idempotent (second cleanup exit 0)" "$RC" 0

  newcase cleanup_identity; P="$OUT/t1"; mkdir -p "$OUT"
  spawn_registered otherproc; OPID=$SPID
  echo FAKEKEV > "$CI0_SHMEM_DIR/ci0_t1.kev"
  { echo "tracelogger_name=tracelogger"; echo "tracelogger_pid=$OPID"; } > "$P.pids.txt"
  run c "${W[@]}" --execute --cleanup --label t1 --outdir "$OUT"
  t_eq "cleanup_w/identity: exit 0" "$RC" 0
  t_alive "cleanup_w/identity: a process whose name no longer matches is NOT killed (PID reuse protection)" "$OPID"
  t_absent "cleanup_w/identity: RAM copy still removed" "$CI0_SHMEM_DIR/ci0_t1.kev"

  newcase cleanup_foreign; P="$OUT/t1"; mkdir -p "$OUT"
  spawn_registered tracelogger; FPID=$SPID                       # a tracelogger that is NOT in the pids file
  { echo "tracelogger_name=tracelogger"; } > "$P.pids.txt"
  run c "${W[@]}" --execute --cleanup --label t1 --outdir "$OUT"
  t_eq "cleanup_w/foreign: exit 26 (an unrecorded tracelogger remains)" "$RC" 26
  t_alive "cleanup_w/foreign: never kills by name" "$FPID"; t_has "cleanup_w/foreign: reports it" "$ERRF" "still running"

  newcase cleanup_nopids; P="$OUT/t1"; mkdir -p "$OUT"; echo FAKEKEV > "$CI0_SHMEM_DIR/ci0_t1.kev"
  run c "${W[@]}" --execute --cleanup --label t1 --outdir "$OUT"
  t_eq "cleanup_w/nopids: exit 0" "$RC" 0; t_absent "cleanup_w/nopids: RAM copy removed" "$CI0_SHMEM_DIR/ci0_t1.kev"

  newcase cleanup_noout
  run c "${W[@]}" --execute --cleanup --label t1 --outdir "$OUT"
  t_eq "cleanup_w/noout: exit 22" "$RC" 22; t_absent "cleanup_w/noout: nothing created" "$OUT"

  newcase cleanup_badpid; P="$OUT/t1"; mkdir -p "$OUT"
  { echo "tracelogger_pid=abc;rm"; echo "tracelogger_name=tracelogger"; echo "probe_pid="; echo "probe_name=probe"; } > "$P.pids.txt"
  run c "${W[@]}" --execute --cleanup --label t1 --outdir "$OUT"
  t_eq "cleanup_w/badpid: malformed pid entries ignored, exit 0" "$RC" 0
fi

# ================================================================== iq: instrumentation_query.sh
if want iq; then
  newcase iq_usage
  iu() { local d=$1; shift; UN=$((UN + 1)); run "u$UN" "${Q[@]}" "$@"
    t_eq "iq/usage: $d: exit 20" "$RC" 20; t_absent "iq/usage: $d: no outdir" "$OUT"; t_absent "iq/usage: $d: probe not run" "$FAKE_STATE/iq.ran"; }
  IQB="$BIN/instr_query"
  iu "no arguments"
  iu "missing label"   --outdir "$OUT" --binary "$IQB"
  iu "missing outdir"  --label t1 --binary "$IQB"
  iu "missing binary"  --label t1 --outdir "$OUT"
  iu "bad label"       --label 'a/b' --outdir "$OUT" --binary "$IQB"
  iu "long label"      --label "$(printf 'a%.0s' $(seq 48))" --outdir "$OUT" --binary "$IQB"
  iu "relative outdir" --label t1 --outdir rel --binary "$IQB"
  iu "outdir with .."  --label t1 --outdir /tmp/a/../b --binary "$IQB"
  iu "relative binary" --label t1 --outdir "$OUT" --binary instr_query
  iu "binary with ;"   --label t1 --outdir "$OUT" --binary '/tmp/a;b'
  iu "unknown option"  --label t1 --outdir "$OUT" --binary "$IQB" --bogus
  iu "duplicate label" --label t1 --label t2 --outdir "$OUT" --binary "$IQB"
  iu "dry-run + execute" --dry-run --execute --label t1 --outdir "$OUT" --binary "$IQB"
  iu "label without value" --label

  newcase iq_dry
  run d "${Q[@]}" --label t1 --outdir "$OUT" --binary /nonexistent/instr_query
  t_eq "iq/dry: exit 0 (default mode, nothing checked on disk)" "$RC" 0; t_has "iq/dry: says DRY RUN" "$OUTF" "DRY RUN"
  t_line "iq/dry: exact command" "$OUTF" "would run:   /nonexistent/instr_query"; t_has "iq/dry: lists the status file" "$OUTF" "$OUT/t1.status"
  t_has "iq/dry: states privileges" "$OUTF" "privileges:"; t_has "iq/dry: states cleanup" "$OUTF" "cleanup:"; t_has "iq/dry: disclaims target proof" "$OUTF" "does not prove"
  t_absent "iq/dry: outdir not created" "$OUT"
  run d2 "${Q[@]}" --dry-run --label t1 --outdir "$OUT" --binary "$IQB"
  t_eq "iq/dry: explicit --dry-run exit 0" "$RC" 0; t_absent "iq/dry: the probe was not run" "$FAKE_STATE/iq.ran"; t_absent "iq/dry: outdir still not created" "$OUT"

  newcase iq_pre
  run p "${Q[@]}" --execute --label t1 --outdir "$OUT" --binary "$C/none/instr_query"
  t_eq "iq/pre: missing binary exit 21" "$RC" 21; t_absent "iq/pre: outdir not created" "$OUT"
  cp "$IQB" "$C/noexec"; chmod -x "$C/noexec"
  run p2 "${Q[@]}" --execute --label t1 --outdir "$OUT" --binary "$C/noexec"
  t_eq "iq/pre: non-executable binary exit 21" "$RC" 21
  run p3 "${Q[@]}" --execute --label t1 --outdir "$C/noparent/o" --binary "$IQB"
  t_eq "iq/pre: missing parent exit 22" "$RC" 22; t_has "iq/pre: missing parent reason" "$ERRF" "parent directory does not exist"; t_absent "iq/pre: probe not run" "$FAKE_STATE/iq.ran"
  mkdir -p "$OUT"; echo keep > "$OUT/marker"
  run p4 "${Q[@]}" --execute --label t1 --outdir "$OUT" --binary "$IQB"
  t_eq "iq/pre: existing outdir exit 22" "$RC" 22; t_has "iq/pre: existing outdir reason" "$ERRF" "already exists (evidence is never overwritten)"; t_eq "iq/pre: existing evidence untouched" "$(ls "$OUT")" marker; t_absent "iq/pre: probe not run" "$FAKE_STATE/iq.ran"

  iqx() { # mode expected_rc expected_result expected_consistent
    newcase "iq_$1"; P="$OUT/t1"; FAKE_IQ_MODE=$1; export FAKE_IQ_MODE; mkdir -p "$C/state2"
    run x "${Q[@]}" --execute --label t1 --outdir "$OUT" --binary "$IQB"
    t_eq "iq/$1: exit $2" "$RC" "$2"; for f in meta.txt stdout.txt stderr.txt status; do t_exists "iq/$1: $f written" "$P.$f"; done
    t_eq "iq/$1: the probe ran exactly once" "$(wc -l < "$FAKE_STATE/iq.ran" | tr -d ' ')" 1
    t_has "iq/$1: consistent=$4" "$P.status" "consistent=$4"; t_has "iq/$1: wrapper_exit recorded" "$P.status" "wrapper_exit=$2"
    t_has "iq/$1: result recorded" "$P.status" "result=$3"
    t_eq "iq/$1: stdout file equals the probe output (preserved)" "$(cat "$P.stdout.txt")" "$(FAKE_STATE="$C/state2" FAKE_IQ_MODE=$1 "$IQB" 2>/dev/null)"
    t_eq "iq/$1: wrapper echoes the probe stdout first" "$(head -n "$(wc -l < "$P.stdout.txt")" "$OUTF")" "$(cat "$P.stdout.txt")"
    t_has "iq/$1: wrapper summary line" "$OUTF" "# wrapper: probe_exit=$(sed -n 's/^exit_code=//p' "$P.status")"
  }
  iqx instr 0 INSTRUMENTED yes
  iqx noinstr 10 NOT_INSTRUMENTED yes
  iqx qfail 11 QUERY_FAILED yes;  t_has "iq/qfail: probe stderr preserved in file" "$P.stderr.txt" "fake probe diagnostic"; t_has "iq/qfail: probe stderr echoed" "$ERRF" "fake probe diagnostic"
  iqx unexpected 12 UNEXPECTED_RETURN yes
  iqx mismatch 23 NOT_INSTRUMENTED no;   t_has "iq/mismatch: raw exit 0 recorded" "$P.status" "exit_code=0"
  iqx noresult 23 "" no
  iqx other_noresult 23 "" no;           t_has "iq/other_noresult: raw exit 99 recorded" "$P.status" "exit_code=99"
  iqx other 23 INSTRUMENTED no;          t_has "iq/other: raw exit 99 recorded" "$P.status" "exit_code=99"
  iqx signal 23 INSTRUMENTED no;         t_has "iq/signal: raw exit 137 recorded" "$P.status" "exit_code=137"
  newcase iq_meta; P="$OUT/t1"
  run m "${Q[@]}" --execute --label t1 --outdir "$OUT" --binary "$IQB"
  t_line "iq/meta: label" "$P.meta.txt" "label=t1"; t_line "iq/meta: binary" "$P.meta.txt" "binary=$IQB"
  t_re "iq/meta: binary cksum" "$P.meta.txt" '^binary_cksum=[0-9]+ [0-9]+$'; t_re "iq/meta: start_utc" "$P.meta.txt" '^start_utc=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$'
  t_re "iq/meta: end_utc" "$P.status" '^end_utc=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$'; t_has "iq/meta: uname" "$P.meta.txt" "uname="; t_has "iq/meta: id" "$P.meta.txt" "id="
  # verdicts must stay distinguishable by exit code
  codes="0 10 11 12 23"; uniq_codes=$(echo "$codes" | tr ' ' '\n' | sort -u | wc -l | tr -d ' ')
  t_eq "iq/codes: five distinct exit codes (unavailable instrumentation 10 vs query failure 11)" "$uniq_codes" 5
fi

# ================================================================== host: ci0_host.sh with ssh/scp shims
if want host; then
  newcase host_usage
  hu() { local d=$1; shift; UN=$((UN + 1)); run "u$UN" "${H[@]}" "$@"
    t_eq "host/usage: $d: exit 9" "$RC" 9; t_absent "host/usage: $d: ssh not called" "$FAKE_STATE/ssh.log"; t_absent "host/usage: $d: scp not called" "$FAKE_STATE/scp.log"; }
  DEST="$C/ev/dest"; mkdir -p "$T/build"; echo fakebin > "$T/build/instr_query"
  hu "no subcommand"
  hu "unknown subcommand" bogus
  hu "deploy without --set" deploy --build-dir "$T/build"
  hu "deploy with bad --set" deploy --set both --build-dir "$T/build"
  hu "deploy without build dir" deploy --set query
  hu "deploy with a missing file" deploy --set query --build-dir "$C/none"
  hu "query without label" query --dest "$DEST"
  hu "query with bad label" query --label 'a/b' --dest "$DEST"
  hu "query without dest" query --label q1
  hu "query with --set" query --set query --label q1 --dest "$DEST"
  hu "trace bad duration" trace --label t1 --dest "$DEST" --duration 4 --probe-limit 20 --tracelogger /x/tl -- /x/p
  hu "trace bad probe-limit" trace --label t1 --dest "$DEST" --duration 5 --probe-limit 19 --tracelogger /x/tl -- /x/p
  hu "trace relative tracelogger" trace --label t1 --dest "$DEST" --duration 5 --probe-limit 20 --tracelogger tl -- /x/p
  hu "trace without probe" trace --label t1 --dest "$DEST" --duration 5 --probe-limit 20 --tracelogger /x/tl
  hu "trace bad probe arg" trace --label t1 --dest "$DEST" --duration 5 --probe-limit 20 --tracelogger /x/tl -- /x/p 'a;b'
  hu "trace bad filter" trace --label t1 --dest "$DEST" --duration 5 --probe-limit 20 --tracelogger /x/tl --filter 8 -- /x/p
  hu "trace bad attr" trace --label t1 --dest "$DEST" --duration 5 --probe-limit 20 --tracelogger /x/tl --attr 'a::b=c' -- /x/p
  hu "trace attr with TRACE_" trace --label t1 --dest "$DEST" --duration 5 --probe-limit 20 --tracelogger /x/tl --attr TRACE_X=1 -- /x/p
  hu "trace attr with =" trace --label t1 --dest "$DEST" --duration 5 --probe-limit 20 --tracelogger /x/tl --attr a=b=c -- /x/p
  hu "unknown option" query --label q1 --dest "$DEST" --bogus

  newcase host_dry
  for sub in "deploy --set query --build-dir $T/build" "deploy --set trace --build-dir $T/build" "query --label q1 --dest $C/ev/d" \
             "trace --label t1 --dest $C/ev/d --duration 5 --probe-limit 20 --tracelogger /x/tl --filter 1 -- /x/p a=1"; do
    UN=$((UN + 1)); run "d$UN" "${H[@]}" $sub
    t_eq "host/dry: '${sub%% --*}': exit 0" "$RC" 0; t_has "host/dry: says DRY RUN" "$OUTF" "DRY RUN"; t_has "host/dry: disclaims" "$OUTF" "does not prove"
    t_absent "host/dry: ssh never called" "$FAKE_STATE/ssh.log"; t_absent "host/dry: scp never called" "$FAKE_STATE/scp.log"; t_absent "host/dry: dest not created" "$C/ev/d"
    t_has "host/dry: names the approval packet" "$OUTF" "approval packet"
  done
  run dq "${H[@]}" query --label q1 --dest "$C/ev/d"
  t_has "host/dry: exact remote query command" "$OUTF" "sh /tmp/tf-blocker/ci0/instrumentation_query.sh --execute --label q1 --outdir /tmp/tf-blocker/ci0/out/q1 --binary /tmp/tf-blocker/ci0/instr_query"
  t_has "host/dry: packet CI-1" "$OUTF" "packet CI-1"
  run dt "${H[@]}" trace --label t1 --dest "$C/ev/d" --duration 5 --probe-limit 20 --tracelogger /x/tl --filter 1 --ring -- /x/p a=1
  t_has "host/dry: exact remote trace command" "$OUTF" "sh /tmp/tf-blocker/ci0/trace_wrapper.sh --execute --label t1 --outdir /tmp/tf-blocker/ci0/out/t1 --duration 5 --probe-limit 20 --tracelogger /x/tl --filter 1 --ring -- /x/p a=1"
  t_has "host/dry: packet CI-2" "$OUTF" "packet CI-2"; t_has "host/dry: host timeout = probe-limit + duration + 90" "$OUTF" "timeout 115 ssh"

  newcase host_noapproval
  for ap in "" "CI-2" "ci-1" "CI-1 "; do
    UN=$((UN + 1)); CI0_APPROVED=$ap; export CI0_APPROVED
    run n "${H[@]}" --execute query --label q1 --dest "$C/ev/d"
    t_eq "host/approval: '$ap' is refused (exit 30)" "$RC" 30; t_absent "host/approval: '$ap': ssh not called" "$FAKE_STATE/ssh.log"; t_absent "host/approval: '$ap': dest not created" "$C/ev/d"
  done
  CI0_APPROVED=CI-1; export CI0_APPROVED
  run n2 "${H[@]}" --execute trace --label t1 --dest "$C/ev/d" --duration 5 --probe-limit 20 --tracelogger /x/tl -- /x/p
  t_eq "host/approval: CI-1 does not authorize a trace run (exit 30)" "$RC" 30; t_absent "host/approval: trace not sent" "$FAKE_STATE/ssh.log"
  CI0_APPROVED=CI-2; export CI0_APPROVED
  run n3 "${H[@]}" --execute deploy --set query --build-dir "$T/build"
  t_eq "host/approval: CI-2 does not authorize the query deploy (exit 30)" "$RC" 30; t_absent "host/approval: nothing copied" "$FAKE_STATE/scp.log"
  unset CI0_APPROVED

  hq() { # ssh_rc expected_host_rc
    newcase "host_q$1"; export CI0_APPROVED=CI-1 FAKE_SSH_RC=$1
    mkdir -p "$C/src"; echo "exit_code=$1" > "$C/src/q1.status"; echo IQ_RESULT=X > "$C/src/q1.stdout.txt"; export FAKE_SCP_SRC="$C/src"
    run q "${H[@]}" --execute query --label q1 --dest "$C/ev/d"
    t_eq "host/query ssh_rc=$1: exit $2" "$RC" "$2"; t_exists "host/query ssh_rc=$1: dest created" "$C/ev/d/q1/host_driver.txt"
    t_has "host/query ssh_rc=$1: ssh log has the exact remote command" "$FAKE_STATE/ssh.log" "sh /tmp/tf-blocker/ci0/instrumentation_query.sh --execute --label q1 --outdir /tmp/tf-blocker/ci0/out/q1 --binary /tmp/tf-blocker/ci0/instr_query"
    t_eq "host/query ssh_rc=$1: one ssh call" "$(wc -l < "$FAKE_STATE/ssh.log" | tr -d ' ')" 1; t_eq "host/query ssh_rc=$1: one scp call (no retry)" "$(wc -l < "$FAKE_STATE/scp.log" | tr -d ' ')" 1
    t_has "host/query ssh_rc=$1: host_driver records ssh_rc" "$C/ev/d/q1/host_driver.txt" "ssh_rc=$1"; t_exists "host/query ssh_rc=$1: SHA256SUMS" "$C/ev/d/q1/SHA256SUMS"
    t_exists "host/query ssh_rc=$1: guest files collected" "$C/ev/d/q1/q1.status"; unset CI0_APPROVED FAKE_SSH_RC FAKE_SCP_SRC
  }
  hq 0 0; hq 10 10; hq 11 11; hq 12 12; hq 255 40; hq 7 40; hq 23 40
  newcase host_qscpfail; export CI0_APPROVED=CI-1 FAKE_SCP_RC=5
  run q "${H[@]}" --execute query --label q1 --dest "$C/ev/d"
  t_eq "host/query: scp failure exit 41" "$RC" 41; t_has "host/query: scp failure recorded" "$C/ev/d/q1/host_driver.txt" "scp_rc=5"; unset CI0_APPROVED FAKE_SCP_RC
  newcase host_qexists; export CI0_APPROVED=CI-1; mkdir -p "$C/ev/d/q1"; echo keep > "$C/ev/d/q1/marker"
  run q "${H[@]}" --execute query --label q1 --dest "$C/ev/d"
  t_eq "host/query: existing dest exit 9" "$RC" 9; t_absent "host/query: ssh not called" "$FAKE_STATE/ssh.log"; t_eq "host/query: evidence untouched" "$(ls "$C/ev/d/q1")" marker; unset CI0_APPROVED

  newcase host_trace_ok; export CI0_APPROVED=CI-2 FAKE_SSH_RC=0
  mkdir -p "$C/src"; echo "wrapper_exit=0" > "$C/src/t1.status"; echo K > "$C/src/t1.kev"; export FAKE_SCP_SRC="$C/src"
  run t "${H[@]}" --execute trace --label t1 --dest "$C/ev/d" --duration 5 --probe-limit 20 --tracelogger /x/tl -- /x/p a=1
  t_eq "host/trace: exit 0" "$RC" 0; t_has "host/trace: verdict OK" "$C/ev/d/t1/host_driver.txt" "verdict=OK"; t_has "host/trace: kev checksummed" "$C/ev/d/t1/SHA256SUMS" "t1.kev"
  t_eq "host/trace: one ssh call" "$(wc -l < "$FAKE_STATE/ssh.log" | tr -d ' ')" 1
  newcase host_trace_bad; export CI0_APPROVED=CI-2 FAKE_SSH_RC=24
  mkdir -p "$C/src"; echo "wrapper_exit=24" > "$C/src/t1.status"; export FAKE_SCP_SRC="$C/src"
  run t "${H[@]}" --execute trace --label t1 --dest "$C/ev/d" --duration 5 --probe-limit 20 --tracelogger /x/tl -- /x/p
  t_eq "host/trace: wrapper nonzero -> exit 1 (anomaly, no retry)" "$RC" 1; t_has "host/trace: anomaly recorded" "$C/ev/d/t1/host_driver.txt" "ANOMALY(wrapper_exit=24)"
  t_eq "host/trace: still only one ssh call" "$(wc -l < "$FAKE_STATE/ssh.log" | tr -d ' ')" 1
  newcase host_trace_nostatus; export CI0_APPROVED=CI-2 FAKE_SSH_RC=0; mkdir -p "$C/src"; : > "$C/src/other"; export FAKE_SCP_SRC="$C/src"
  run t "${H[@]}" --execute trace --label t1 --dest "$C/ev/d" --duration 5 --probe-limit 20 --tracelogger /x/tl -- /x/p
  t_eq "host/trace: missing status file -> exit 1" "$RC" 1; t_has "host/trace: reason recorded" "$C/ev/d/t1/host_driver.txt" "no status file"
  unset CI0_APPROVED FAKE_SSH_RC FAKE_SCP_SRC

  newcase host_deploy; export CI0_APPROVED=CI-1
  run dp "${H[@]}" --execute deploy --set query --build-dir "$T/build"
  t_eq "host/deploy: exit 0" "$RC" 0; t_has "host/deploy: DEPLOY OK" "$OUTF" "DEPLOY OK"
  t_exists "host/deploy: instr_query copied" "$FAKE_STATE/guest/instr_query"; t_exists "host/deploy: instrumentation_query.sh copied" "$FAKE_STATE/guest/instrumentation_query.sh"
  t_absent "host/deploy: trace_wrapper.sh NOT copied by the query set" "$FAKE_STATE/guest/trace_wrapper.sh"
  t_has "host/deploy: only the ci0 directory is written" "$FAKE_STATE/scp.log" ":/tmp/tf-blocker/ci0/"
  newcase host_deploy_bad; export CI0_APPROVED=CI-1 FAKE_CORRUPT=1
  run dp "${H[@]}" --execute deploy --set query --build-dir "$T/build"
  t_eq "host/deploy: cksum mismatch -> exit 1" "$RC" 1; t_has "host/deploy: mismatch reported" "$OUTF" "CKSUM MISMATCH"; t_has "host/deploy: DEPLOY FAILED" "$OUTF" "DEPLOY FAILED"
  newcase host_deploy_trace; export CI0_APPROVED=CI-2
  run dp "${H[@]}" --execute deploy --set trace --build-dir "$T/build"
  t_eq "host/deploy trace: exit 0" "$RC" 0; t_exists "host/deploy trace: trace_wrapper.sh copied" "$FAKE_STATE/guest/trace_wrapper.sh"; t_absent "host/deploy trace: instr_query not copied" "$FAKE_STATE/guest/instr_query"
  unset CI0_APPROVED FAKE_CORRUPT
fi

# ================================================================== static: properties of the script text itself
if want static; then
  CUR=static
  for f in trace_wrapper.sh instrumentation_query.sh ci0_host.sh; do
    S="$T/scripts/$f"
    if grep -nE '(^|[^A-Za-z_./-])(reboot|shutdown|slay|pkill|killall|halt|poweroff)([^A-Za-z_]|$)' "$S" | grep -vE '^[0-9]+:[[:space:]]*#' > "$C/static.txt" 2>/dev/null && [ -s "$C/static.txt" ]; then fail "static: $f contains a forbidden command: $(head -1 "$C/static.txt")"; else ok "static: $f has no reboot/shutdown/slay/pkill/killall"; fi
    if grep -nE 'rm +-[a-zA-Z]*r' "$S" | grep -vE '^[0-9]+:[[:space:]]*#' | grep -q .; then fail "static: $f has a recursive rm"; else ok "static: $f has no recursive rm"; fi
    if grep -nE 'traceprinter|timefenced +--|/dev/timefence/ctl|rm .*frozen|tracelogger.* -M( |$)' "$S" | grep -vE '^[0-9]+:[[:space:]]*#' | grep -vE 'echo|refuse|DEVTF|for nm in' | grep -q .; then fail "static: $f invokes traceprinter/timefenced/-M"; else ok "static: $f never invokes traceprinter, timefenced or -M"; fi
  done
  W_S="$T/scripts/trace_wrapper.sh"
  t_not "static: wrapper has no 'kill -9 \$(pidin' by-name kill" "$W_S" 'kill -9 $(pidin'
  t_has "static: every numeric-PID kill uses a recorded variable" "$W_S" 'kill -9 "$pid"'
  t_not "static: no -M in TL_ARGS construction" "$W_S" 'TL_ARGS="$TL_ARGS -M'
  t_not "static: no -u in TL_ARGS construction" "$W_S" 'TL_ARGS="$TL_ARGS -u'
  t_has "static: wrapper header says default is dry-run" "$W_S" "DEFAULT IS --dry-run"
  t_has "static: query wrapper header says default is dry-run" "$T/scripts/instrumentation_query.sh" "DEFAULT IS --dry-run"
  for f in trace_wrapper.sh instrumentation_query.sh; do
    if head -1 "$T/scripts/$f" | grep -q '^#!/bin/sh$'; then ok "static: $f shebang /bin/sh"; else fail "static: $f shebang"; fi
    if grep -nE '\[\[|^[[:space:]]*local |\barray=|<\(|\bfunction [a-z_]+ *\{|\becho -e\b|\bsource ' "$T/scripts/$f" | grep -vE '^[0-9]+:[[:space:]]*#' | grep -q .; then fail "static: $f uses a non-POSIX construct: $(grep -nE '\[\[|^[[:space:]]*local |<\(|\becho -e\b|\bsource ' "$T/scripts/$f" | head -1)"; else ok "static: $f uses no obvious bashism"; fi
  done
fi

echo "CI0_SHELL_TESTS shell=$SHT_STR checks=$N failed=$NF"
[ "$NF" -eq 0 ]
