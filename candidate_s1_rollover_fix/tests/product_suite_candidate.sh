#!/bin/sh
# TimeFence product test suite, GUEST side (QNX 8.0, run as root). Usage: sh product_suite_remote.sh <run-tag> [scenario ...]
# Every scenario uses ONLY the controlled test processes it starts itself (tf_hog, tf_periodic) and its own short-lived
# timefenced (--exit-after). A priority-55 watchdog kills the test hogs even if the governor fails to protect the system.
# Output: one "RESULT <id> <PASS|FAIL|INCOMPLETE|INFO> threshold=... measured=..." line per check in $OUT/results.txt.
# Periodic victim jobs emit per-job CSV records to their scenario log for alignment with governor events.
# Shell arithmetic is 32-bit here: ALL nanosecond maths goes through awk.
D=${TF_TEST_DIR:-/tmp/timefence-candidate-s1-20261211}
RUN=${1:-run1}
shift
OUT=$D/suite_$RUN
mkdir -p $OUT
cd $D || exit 2
: > $OUT/results.txt
SECS=${SECS:-10}
HOG_PRIO=${HOG_PRIO:-30}
VICTIM_PRIO=${VICTIM_PRIO:-20}

res() { echo "RESULT $1 $2 threshold=\"$3\" measured=\"$4\"" | tee -a $OUT/results.txt; }
num() { awk -v v="$1" 'BEGIN{printf "%d", v}'; }
pctl() { sort -n | awk -v p="$1" '{a[NR]=$1} END{ if (NR==0) {print "NA"; exit} i=int(NR*p/100+0.5); if (i<1) i=1; if (i>NR) i=NR; print a[i]}'; }
kv() { sed -n "s/.*[ ]$1=\([0-9A-Za-z_.%-]*\).*/\1/p" | head -1; }
isnum() { case "$1" in ''|*[!0-9.]*) return 1 ;; esac; return 0; }
ge() { isnum "$1" && isnum "$2" && awk -v a="$1" -v b="$2" 'BEGIN{exit !(a+0>=b+0)}'; }
le() { isnum "$1" && isnum "$2" && awk -v a="$1" -v b="$2" 'BEGIN{exit !(a+0<=b+0)}'; }

watchdog() { on -p 55 sh -c 'sleep '"$1"'; slay -f tf_hog; slay -f tf_periodic; slay -f tf_ipc' > /dev/null 2>&1 & WD=$!; }
start_daemon() { # $1 = tag
  ./timefenced --exit-after 90 --prio 40 > $OUT/$1.daemon.log 2>&1 &
  DP=$!
  sleep 1
}
stop_daemon() { kill -TERM $DP 2> /dev/null; sleep 1; }
follow_events() { # $1 = tag, $2 = seconds
  ./tf events --follow --max-seconds $2 > $OUT/$1.events 2>&1 &
  EVP=$!
}
overshoots() { awk '/ev=WINDOW/{A="";B=""; for(i=1;i<=NF;i++){split($i,kv,"="); if(kv[1]=="a")A=kv[2]; if(kv[1]=="b")B=kv[2]} if(A!=""){o=A-B; if(o<0)o=0; printf "%d\n", o}}' "$1"; }
hog_cpu() { sed -n 's/.*self_cpu_ns=\([0-9]*\).*/\1/p' "$1" | head -1; }
util_pct() { awk -v c="$1" -v s="$2" 'BEGIN{printf "%.1f", c/(s*1e9)*100}'; }
daemon_cpu_pct() { c=$(sed -n 's/.*cpu_ns=\([0-9]*\).*/\1/p' $OUT/$1.daemon.log | tail -1); awk -v c="${c:-0}" -v s="$2" 'BEGIN{printf "%.2f", c/(s*1e9)*100}'; }

# run_case <tag> <off|adaptive|hard> <window> <budget%> <seconds> <periodic 0|1> [extra tf_hog args]
run_case() {
  tag=$1; mode=$2; win=$3; bud=$4; secs=$5; per=$6; shift 6
  extra="$*"
  watchdog $((secs + 25))
  MISS=NA; HUTIL=NA; DPCT=NA
  if [ $mode != off ]; then
    start_daemon $tag
    follow_events $tag $((secs + 4))
    ./tf create hogs $bud $win $mode > $OUT/$tag.create 2>&1 || echo "CREATE FAILED" >> $OUT/$tag.create
  fi
  if [ $per = 1 ]; then
    ./tf_periodic --period-ms 10 --work-ms 2 --seconds $secs --prio $VICTIM_PRIO --csv > $OUT/$tag.periodic 2>&1 &
    PP=$!
    sleep 1
  fi
  if [ $mode = off ]; then
    ./tf_hog --seconds $secs --prio $HOG_PRIO $extra > $OUT/$tag.hog 2>&1
  else
    ./tf run hogs -- ./tf_hog --seconds $secs --prio $HOG_PRIO $extra > $OUT/$tag.hog 2>&1
  fi
  [ $per = 1 ] && wait $PP
  if [ $mode != off ]; then
    ./tf show hogs > $OUT/$tag.show 2>&1
    sleep 1
    wait $EVP 2> /dev/null
    stop_daemon
  fi
  kill $WD 2> /dev/null
  [ $per = 1 ] && MISS=$(kv miss_permille < $OUT/$tag.periodic)
  HC=$(hog_cpu $OUT/$tag.hog)
  [ -n "$HC" ] && HUTIL=$(util_pct $HC $secs)
  [ $mode != off ] && DPCT=$(daemon_cpu_pct $tag $((secs + 2)))
}

s_nodes() {
  start_daemon nodes
  ls -ln /dev/timefence > $OUT/nodes.ls 2>&1
  c=$(grep -c "crw-------.* ctl" $OUT/nodes.ls); p=$(grep -c "cr--r--r--.* partitions" $OUT/nodes.ls); e=$(grep -c "cr--r--r--.* events" $OUT/nodes.ls)
  [ "$c$p$e" = "111" ] && res I1_nodes_and_modes PASS "ctl 0600, partitions/events 0444, owner root" "ok" || res I1_nodes_and_modes FAIL "ctl 0600, partitions/events 0444" "$(tr '\n' ';' < $OUT/nodes.ls)"
  pr=$(pidin -p $DP 2>&1 | tail -1 | awk '{print $4}')
  ./tf status > /dev/null 2>&1; pr2=$(pidin -p $DP 2>&1 | tail -1 | awk '{print $4}')
  [ "$pr" = "40r" ] && [ "$pr2" = "40r" ] && res I2_daemon_priority_fixed PASS "40r before and after client messages" "$pr/$pr2" || res I2_daemon_priority_fixed FAIL "40r before and after client messages" "$pr/$pr2"
  ./tf create a 10 100ms > /dev/null 2>&1; ./tf create b 95 100ms > /dev/null 2>&1; r1=$?
  ./tf create c 1 1ms > /dev/null 2>&1; r2=$?
  ./tf join a 1 > /dev/null 2>&1; r3=$?
  ./tf join a 99999999 > /dev/null 2>&1; r4=$?
  printf 'create x budget=1 window=10ms\ncreate y budget=1 window=10ms\n' > /dev/timefence/ctl 2> /dev/null; r5=$?
  [ $r1 != 0 ] && [ $r2 != 0 ] && [ $r3 != 0 ] && [ $r4 != 0 ] && [ $r5 != 0 ] && res I3_bad_commands_rejected PASS "over-100%, sub-floor window, pid 1, no-such-pid, two-commands-in-one-write all refused" "rc=$r1,$r2,$r3,$r4,$r5" || res I3_bad_commands_rejected FAIL "all refused" "rc=$r1,$r2,$r3,$r4,$r5"
  su qnxuser -c "$D/tf create evil 1 100ms" > /dev/null 2>&1; r6=$?
  su qnxuser -c "$D/tf show" > /dev/null 2>&1; r7=$?
  [ $r6 != 0 ] && [ $r7 = 0 ] && res I4_nonroot_cannot_control PASS "non-root create refused; non-root show allowed" "create rc=$r6 show rc=$r7" || res I4_nonroot_cannot_control FAIL "non-root create refused; show allowed" "create rc=$r6 show rc=$r7"
  stop_daemon
  grep -q "restore failures=0" $OUT/nodes.daemon.log && [ ! -e /dev/timefence/ctl ] && res I5_clean_stop PASS "SIGTERM: restore failures=0 and nodes removed" "ok" || res I5_clean_stop FAIL "restore failures=0 and nodes removed" "$(tail -2 $OUT/nodes.daemon.log | tr '\n' ';')"
}

s_s1() {
  run_case s1_off off 10ms 25 $SECS 1
  m_off=$MISS; res S1_control_without_timefence_meaningful $(ge "$m_off" 500 && echo PASS || echo FAIL) "miss_permille >= 500" "$m_off"
  for w in 10ms 100ms; do
    for mode in adaptive hard; do
      run_case s1_${mode}_$w $mode $w 25 $SECS 1
      kind=INFO; thr="informational (not the pre-registered window)"
      if [ $w = 10ms ]; then thr="pre-registered: miss_permille <= 10 (25%/10ms)"; kind=$(le "$MISS" 10 && echo PASS || echo FAIL); fi
      res S1_${mode}_${w}_victim_miss $kind "$thr" "miss_permille=$MISS hog_util_pct=$HUTIL governor_cpu_pct=$DPCT"
    done
  done
}

s_s2() {
  run_case s2_hard hard 100ms 25 $SECS 0
  overshoots $OUT/s2_hard.events > $OUT/s2_hard.overshoot
  n=$(wc -l < $OUT/s2_hard.overshoot | tr -d ' ')
  p50=$(pctl 50 < $OUT/s2_hard.overshoot); p99=$(pctl 99 < $OUT/s2_hard.overshoot); mx=$(sort -n $OUT/s2_hard.overshoot | tail -1)
  # criterion: p99 overshoot <= ncpu * (tick + 1 ms) = 2 ms (1 CPU, 1 ms tick)
  [ "$n" -ge 20 ] 2> /dev/null && le "$p99" 2000000 && k=PASS || k=FAIL
  [ "$n" -ge 20 ] 2> /dev/null || k=INCOMPLETE
  res S2_overshoot_p99 $k "p99 overshoot <= 2000000 ns (ncpu*(tick+1ms)); >= 20 windows" "windows=$n p50=$p50 p99=$p99 max=$mx ns"
}

s_s1_adaptive() {
  run_case s1_adaptive adaptive 10ms 25 $SECS 1
  kind=$(le "$MISS" 10 && echo PASS || echo FAIL)
  res S1_adaptive_victim_miss $kind "miss_permille <= 10 (25%/10ms)" "miss_permille=$MISS hog_util_pct=$HUTIL governor_cpu_pct=$DPCT"
}

s_s1_control() {
  run_case s1_control off 10ms 25 $SECS 1
  jobs=$(kv jobs < $OUT/s1_control.periodic)
  misses=$(kv misses < $OUT/s1_control.periodic)
  p99=$(kv p99_response_ns < $OUT/s1_control.periodic)
  max=$(kv max_response_ns < $OUT/s1_control.periodic)
  res S1_control_no_governor INFO "no governor; 10ms period/2ms work, 25% hog budget reference" \
    "jobs=$jobs misses=$misses miss_permille=$MISS p99_response_ns=$p99 max_response_ns=$max hog_util_pct=$HUTIL"
}

s_s1_hard() {
  run_case s1_hard hard 10ms 25 $SECS 1
  kind=$(le "$MISS" 10 && echo PASS || echo FAIL)
  res S1_hard_victim_miss $kind "miss_permille <= 10 (25%/10ms)" "miss_permille=$MISS hog_util_pct=$HUTIL governor_cpu_pct=$DPCT"
}

s_s3() {
  run_case s3_adaptive adaptive 100ms 20 $SECS 0
  res S3_adaptive_uses_idle_cpu $(ge "$HUTIL" 20.1 && echo PASS || echo FAIL) "hog utilisation > 20% on an otherwise idle system (documented adaptive behaviour)" "util_pct=$HUTIL"
  run_case s3_hard hard 100ms 20 $SECS 0
  overshoots $OUT/s3_hard.events > $OUT/s3_hard.overshoot
  mx=$(sort -n $OUT/s3_hard.overshoot | tail -1); lim=$(awk -v m="${mx:-0}" 'BEGIN{printf "%.1f", 20 + m/100000000*100}')
  res S3_hard_caps_utilisation $(le "$HUTIL" "$lim" && echo PASS || echo FAIL) "util <= 20% + measured max overshoot share" "util_pct=$HUTIL limit_pct=$lim max_overshoot_ns=${mx:-0}"
}

s_s4() {
  watchdog 60; start_daemon s4; follow_events s4 $((SECS + 4))
  ./tf create hogs 20 100ms adaptive > /dev/null 2>&1
  ./tf run hogs -- ./tf_hog --seconds $SECS --prio 30 > $OUT/s4.hog 2>&1 &
  HP=$!
  sleep 5
  ./tf modify hogs budget=40 > $OUT/s4.modify 2>&1; mrc=$?
  wait $HP; sleep 1; wait $EVP 2> /dev/null; stop_daemon; kill $WD 2> /dev/null
  old=$(grep -c "ev=WINDOW.* b=20000000 " $OUT/s4.events); new=$(grep -c "ev=WINDOW.* b=40000000 " $OUT/s4.events)
  first_new=$(grep -n "ev=WINDOW.* b=40000000 " $OUT/s4.events | head -1 | cut -d: -f1)
  mod_line=$(grep -n "ev=MODIFY" $OUT/s4.events | head -1 | cut -d: -f1)
  [ $mrc = 0 ] && [ "${new:-0}" -ge 5 ] && [ "${old:-0}" -ge 5 ] && [ -n "$first_new" ] && [ "$first_new" -gt "$mod_line" ] && k=PASS || k=FAIL
  res S4_modify_applies_next_window $k "20->40% via tf modify without restart; new budget visible in WINDOW events after the MODIFY event; >=5 windows each" "modify rc=$mrc windows_at_20=$old windows_at_40=$new"
  grep -q "restore failures=0" $OUT/s4.daemon.log && res S4_no_restore_failures PASS "restore failures=0" ok || res S4_no_restore_failures FAIL "restore failures=0" "see s4.daemon.log"
}

s_s5() {
  run_case s5_escape adaptive 100ms 25 $SECS 0 --escape 30
  le0=$(grep -c "ev=LEAK.* b=1 " $OUT/s5_escape.events)
  [ "${le0:-0}" -ge 1 ] && k=PASS || k=FAIL
  res S5_escape_detected $k ">= 1 LEAK event with b=1 (thread re-raised its own priority); classification: DETECTED and re-demoted, NOT prevented" "leak_events_escape=$le0 hog_util_pct=$HUTIL"
}

s_s6() {
  run_case s6_children adaptive 100ms 25 $SECS 0 --spawn-children 10
  mem=$(awk '{for(i=1;i<=NF;i++){split($i,k,"="); if(k[1]=="members")print k[2]}}' $OUT/s6_children.show | head -1)
  res S6_children_not_enrolled INFO "documented limit: children are NOT enrolled automatically (not fork-proof)" "partition members at end=$mem (10 children were forked by the enrolled process)"
}

s_s7() {
  run_case s7_late adaptive 100ms 25 $SECS 0 --late-threads 8 --late-after-ms 3000
  mx=$(grep "ev=ENFORCE" $OUT/s7_late.events | awk '{for(i=1;i<=NF;i++){split($i,k,"="); if(k[1]=="a")print k[2]}}' | sort -n | tail -1)
  [ "${mx:-0}" -ge 10 ] && k=PASS || k=FAIL
  res S7_late_threads_demoted $k "some ENFORCE demotes >= 10 threads (main + 1 worker + 8 created after enrolment)" "max threads demoted in one enforcement=${mx:-0}"
}

hog_prios() { pidin -p $1 2>&1 | awk 'NR>1{printf "%s ", $4}'; }

s_s8() {
  for sig in TERM KILL; do
    watchdog 60; start_daemon s8_$sig
    echo "daemon_pid=$DP alive_after_start=$(kill -0 $DP 2> /dev/null && echo yes || echo no) ctl=$([ -e /dev/timefence/ctl ] && echo yes || echo no)" > $OUT/s8_$sig.state
    # 1500 ms window / 25%: enforced span ~1.1 s; the 1 s poll period must NOT equal the window (aliasing), so the polls drift across phases
    ./tf create hogs 25 1500ms adaptive > $OUT/s8_$sig.create 2>&1
    ./tf_hog --seconds 12 --prio 30 > $OUT/s8_$sig.hog 2>&1 &
    HP=$!
    sleep 1
    ./tf join hogs $HP > $OUT/s8_$sig.join 2>&1; echo "join_rc=$? hp=$HP" >> $OUT/s8_$sig.join
    i=0; enf=0; before=""
    while [ $i -lt 8 ]; do
      sleep 1
      ./tf show hogs > $OUT/s8_$sig.show 2>&1
      if grep -q "enforced=1" $OUT/s8_$sig.show; then before=$(hog_prios $HP); enf=1; break; fi
      i=$((i + 1))
    done
    echo "daemon_alive_before_signal=$(kill -0 $DP 2> /dev/null && echo yes || echo no)" >> $OUT/s8_$sig.state
    kill -$sig $DP 2>> $OUT/s8_$sig.state; sleep 1
    after=$(hog_prios $HP)
    kill -KILL $HP 2> /dev/null; kill $WD 2> /dev/null; sleep 1
    lo=$(echo "$after" | tr ' ' '\n' | grep -c -E '^1[rf]?$')
    blo=$(echo "$before" | tr ' ' '\n' | grep -c -E '^1[rf]?$')
    if [ $sig = TERM ]; then
      [ $enf = 1 ] && [ "$blo" -ge 1 ] && [ "$lo" = 0 ] && grep -q "restore failures=0" $OUT/s8_TERM.daemon.log && k=PASS || k=FAIL
      { [ $enf = 1 ] && [ "$blo" -ge 1 ]; } || k=INCOMPLETE
      res S8_sigterm_restores $k "caught enforced with a thread at prio 1; after SIGTERM no thread left at priority 1; restore failures=0" "enforced_seen=$enf prio1_before=$blo prios_before=[$before] prios_after=[$after]"
    else
      res S8_sigkill_outcome INFO "documented: SIGKILL cannot restore" "enforced_seen=$enf prio1_before=$blo prios_before=[$before] prios_after=[$after] threads_left_at_1=$lo"
    fi
  done
}

s_s10() {
  for w in 20ms 50ms 100ms 200ms; do
    run_case s10_$w adaptive $w 25 8 0
    pps=$(awk -v n="$(grep -c 'ev=PULSE' $OUT/s10_$w.events)" 'BEGIN{printf "%.1f", n/8}')
    res S10_window_$w INFO "governor CPU > 5% of one CPU => not viable" "governor_cpu_pct=$DPCT pulses_per_s=$pps hog_util_pct=$HUTIL"
  done
}

# S9 (docs/TEST_PLAN.md: IPC / priority inheritance). A demoted client sends requests to a server at priority 30; the server's
# CPU must be billed to the server, not to the client partition. Verdict logic: s9_eval.awk (host-tested: tests/scripts/test_s9_eval.sh).
#   fixed   : the server channel is created FIXED_PRIORITY, i.e. "server at prio 30": PASS / FAIL / INCOMPLETE
#   inherit : QNX's default channel (the server takes the sender's priority): INFO only, no criterion
# NOT part of the default scenario list: it runs only when named (`sh product_suite_remote.sh <tag> s9`) and was NEVER executed on
# the target at the time of writing (docs/TRACEABILITY.md). Requires the tf_ipc binary and s9_collect.sh / s9_eval.awk.
s_s9() {
  for variant in fixed inherit; do
    tag=s9_$variant
    watchdog 90
    start_daemon $tag
    follow_events $tag 40
    ./tf create s9 10 100ms adaptive > $OUT/$tag.create 2>&1
    fx=""
    [ $variant = fixed ] && fx="--fixed"
    ./tf_ipc server --prio 30 $fx --requests 50 --work-ms 8 --seconds 40 > $OUT/$tag.server 2>&1 &
    SRVP=$!
    sleep 1
    spid=$(kv pid < $OUT/$tag.server)
    schid=$(kv chid < $OUT/$tag.server)
    if [ -n "$spid" ] && [ -n "$schid" ]; then
      ./tf run s9 -- ./tf_ipc client --server-pid $spid --chid $schid --requests 50 --spin-ms 12 --work-ms 8 --prio 20 --seconds 40 > $OUT/$tag.client 2>&1
    else
      : > $OUT/$tag.client
    fi
    wait $SRVP 2> /dev/null
    ./tf show s9 > $OUT/$tag.show 2>&1
    sleep 1
    wait $EVP 2> /dev/null
    stop_daemon
    kill $WD 2> /dev/null
    rec=$(sh ./s9_collect.sh $OUT/$tag.server $OUT/$tag.client $OUT/$tag.events)
    v=$(echo "$rec" | awk -f ./s9_eval.awk)
    echo "$rec" > $OUT/$tag.record
    echo "$v" > $OUT/$tag.verdict
    kind=$(echo "$v" | sed -n 's/^VERDICT \([A-Z]*\).*/\1/p')
    [ -n "$kind" ] || kind=INCOMPLETE
    if [ $variant = fixed ]; then
      res S9_server_cpu_billed_to_server $kind "server-side CPU billed to the server, not the client partition (demoted client -> FIXED_PRIORITY server at prio 30)" "$v ## $rec"
    else
      res S9_inherit_variant INFO "informational: QNX default priority-inheriting channel, no criterion" "$v ## $rec"
    fi
  done
}

all="nodes s1 s2 s3 s4 s5 s6 s7 s8 s10"
[ $# -gt 0 ] && all="$*"
{
  echo "== suite run=$RUN start=$(date) =="; uname -a; id
  for s in $all; do
    echo "== scenario $s =="
    case $s in
      nodes) s_nodes ;; s1) s_s1 ;; s1_control) s_s1_control ;; s1_adaptive) s_s1_adaptive ;; s1_hard) s_s1_hard ;; s2) s_s2 ;; s3) s_s3 ;; s4) s_s4 ;; s5) s_s5 ;; s6) s_s6 ;; s7) s_s7 ;; s8) s_s8 ;; s9) s_s9 ;; s10) s_s10 ;;
      *) echo "unknown scenario $s" ;;
    esac
  done
  echo "== suite run=$RUN end=$(date) =="
} > $OUT/suite.log 2>&1
echo SUITE_DONE >> $OUT/suite.log

