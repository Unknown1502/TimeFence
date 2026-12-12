#!/bin/sh
# Host test of the S9 verdict logic (tests/target/s9_eval.awk) and of the record builder (tests/target/s9_collect.sh).
# Pure shell/awk on fixtures: it never touches a QNX guest and starts nothing. Shell logic only, proves nothing about QNX.
here=$(cd "$(dirname "$0")" && pwd)
T=$here/../target
fail=0; n=0
tmp=$(mktemp -d "${TMPDIR:-/tmp}/s9test.XXXXXX") || exit 2
trap 'rm -rf "$tmp"' EXIT

# verdict <expected> <record>
verdict() {
  n=$((n + 1))
  got=$(printf '%s\n' "$2" | awk -f "$T/s9_eval.awk" | sed -n 's/^VERDICT \([A-Z]*\).*/\1/p')
  if [ "$got" != "$1" ]; then fail=$((fail + 1)); echo "FAIL #$n: expected $1 got '$got' for: $2"; fi
}
base="requests=50 served=50 work_ms_total=400 server_cpu_ns=400500000 client_cpu_ns=600000000 part_consumed_ns=590000000 demoted_seen=30 demoted_prio_min=30 demoted_prio_max=30"
verdict PASS "$base"
# boundary (B): accounted == client CPU passes, one ns more fails
verdict PASS "requests=50 served=50 work_ms_total=400 server_cpu_ns=400000000 client_cpu_ns=600000000 part_consumed_ns=600000000 demoted_seen=1 demoted_prio_max=1"
verdict FAIL "requests=50 served=50 work_ms_total=400 server_cpu_ns=400000000 client_cpu_ns=600000000 part_consumed_ns=600000001 demoted_seen=1 demoted_prio_max=1"
# boundary (A): server CPU == requested work passes, one ns less fails
verdict PASS "requests=50 served=50 work_ms_total=400 server_cpu_ns=400000000 client_cpu_ns=1 part_consumed_ns=0 demoted_seen=1 demoted_prio_max=30"
verdict FAIL "requests=50 served=50 work_ms_total=400 server_cpu_ns=399999999 client_cpu_ns=1 part_consumed_ns=0 demoted_seen=1 demoted_prio_max=30"
# the server's CPU billed to the client partition (the thing S9 looks for)
verdict FAIL "requests=50 served=50 work_ms_total=400 server_cpu_ns=400500000 client_cpu_ns=600000000 part_consumed_ns=1000500000 demoted_seen=30 demoted_prio_max=30"
# INCOMPLETE: nothing demoted, not all served, missing / non-numeric values, empty input
verdict INCOMPLETE "requests=50 served=50 work_ms_total=400 server_cpu_ns=400500000 client_cpu_ns=600000000 part_consumed_ns=590000000 demoted_seen=0 demoted_prio_max=-1"
verdict INCOMPLETE "requests=50 served=49 work_ms_total=392 server_cpu_ns=400500000 client_cpu_ns=600000000 part_consumed_ns=590000000 demoted_seen=30 demoted_prio_max=30"
verdict INCOMPLETE "requests=50 served=50 work_ms_total=400 server_cpu_ns=400500000 client_cpu_ns= part_consumed_ns=590000000 demoted_seen=30 demoted_prio_max=30"
verdict INCOMPLETE "requests=50 served=50 work_ms_total=400 server_cpu_ns=abc client_cpu_ns=600000000 part_consumed_ns=590000000 demoted_seen=30 demoted_prio_max=30"
verdict INCOMPLETE "requests=50 served=50 work_ms_total=400 client_cpu_ns=600000000 part_consumed_ns=590000000 demoted_seen=30 demoted_prio_max=30"
verdict INCOMPLETE ""
verdict INCOMPLETE "requests=50 served=50 work_ms_total=400 server_cpu_ns=-5 client_cpu_ns=600000000 part_consumed_ns=590000000 demoted_seen=30 demoted_prio_max=30"
# a precedence check: unserved requests are INCOMPLETE even if (B) would fail
verdict INCOMPLETE "requests=50 served=10 work_ms_total=80 server_cpu_ns=80000000 client_cpu_ns=1 part_consumed_ns=999 demoted_seen=3 demoted_prio_max=30"
# a missing key must be reported as missing (not silently read as 0): part_consumed_ns would otherwise pass check (B), demoted_seen would give a different reason
verdict INCOMPLETE "requests=50 served=50 work_ms_total=400 server_cpu_ns=400500000 client_cpu_ns=600000000 demoted_seen=30 demoted_prio_max=30"
n=$((n + 1))
r=$(printf '%s\n' "requests=50 served=50 work_ms_total=400 server_cpu_ns=400500000 client_cpu_ns=600000000 part_consumed_ns=590000000 demoted_prio_max=30" | awk -f "$T/s9_eval.awk")
case "$r" in *"missing demoted_seen"*) ;; *) fail=$((fail + 1)); echo "FAIL #$n: a missing demoted_seen must be reported as missing: $r" ;; esac
n=$((n + 1))
r=$(printf '%s\n' "requests=50 served=50 work_ms_total=400 server_cpu_ns=400500000 client_cpu_ns=600000000 demoted_seen=30 demoted_prio_max=30" | awk -f "$T/s9_eval.awk")
case "$r" in *"missing part_consumed_ns"*) ;; *) fail=$((fail + 1)); echo "FAIL #$n: a missing part_consumed_ns must be reported as missing: $r" ;; esac
# escape text
n=$((n + 1))
e1=$(printf '%s\n' "$base" | awk -f "$T/s9_eval.awk")
case "$e1" in *"known escape"*) ;; *) fail=$((fail + 1)); echo "FAIL #$n: escape text missing for prio 30: $e1" ;; esac
n=$((n + 1))
e2=$(printf '%s\n' "requests=50 served=50 work_ms_total=400 server_cpu_ns=400500000 client_cpu_ns=600000000 part_consumed_ns=590000000 demoted_seen=30 demoted_prio_max=1" | awk -f "$T/s9_eval.awk")
case "$e2" in *"demotion followed the request"*) ;; *) fail=$((fail + 1)); echo "FAIL #$n: follow text missing for prio 1: $e2" ;; esac

# collector on fixture files
cat > "$tmp/server.out" <<'EOT'
tf_ipc server pid=100 chid=1 prio=30 fixed=1 requests=3 work_ms=8
tf_ipc server done served=3 requests=3 work_ms_total=24 self_cpu_ns=24300000 own_prio_min=30 own_prio_max=30 demoted_seen=2 demoted_prio_min=30 demoted_prio_max=30
EOT
cat > "$tmp/client.out" <<'EOT'
tf_ipc client pid=101 requests=3 spin_ms=12 prio=20
tf_ipc client done pid=101 sent=3 sent_demoted=2 self_cpu_ns=37000000
EOT
cat > "$tmp/events" <<'EOT'
seq=1 t=1 ev=CREATE part=s9 pid=0 err=0 a=1000 b=100000000 c=0
seq=2 t=2 ev=JOIN part=s9 pid=101 err=0 a=0 b=0 c=0
seq=3 t=3 ev=WINDOW part=s9 pid=0 err=0 a=12000000 b=10000000 c=2
seq=4 t=4 ev=PULSE part=s9 pid=101 err=0 a=99999999 b=10000000 c=0
seq=5 t=5 ev=WINDOW part=s9 pid=0 err=0 a=13000000 b=10000000 c=2
EOT
rec=$(sh "$T/s9_collect.sh" "$tmp/server.out" "$tmp/client.out" "$tmp/events")
n=$((n + 1))
want="requests=3 served=3 work_ms_total=24 server_cpu_ns=24300000 client_cpu_ns=37000000 part_consumed_ns=25000000 demoted_seen=2 demoted_prio_min=30 demoted_prio_max=30 own_prio_min=30 own_prio_max=30 sent=3 sent_demoted=2"
[ "$rec" = "$want" ] || { fail=$((fail + 1)); echo "FAIL #$n: collector record differs"; echo " got:  $rec"; echo " want: $want"; }
# only WINDOW events are summed (the PULSE a= above must not be); a server that printed nothing gives INCOMPLETE
n=$((n + 1))
got=$(sh "$T/s9_collect.sh" "$tmp/server.out" "$tmp/client.out" "$tmp/events" | awk -f "$T/s9_eval.awk" | sed -n 's/^VERDICT \([A-Z]*\).*/\1/p')
[ "$got" = PASS ] || { fail=$((fail + 1)); echo "FAIL #$n: end-to-end fixture should PASS, got '$got'"; }
: > "$tmp/empty"
n=$((n + 1))
got=$(sh "$T/s9_collect.sh" "$tmp/empty" "$tmp/empty" "$tmp/empty" | awk -f "$T/s9_eval.awk" | sed -n 's/^VERDICT \([A-Z]*\).*/\1/p')
[ "$got" = INCOMPLETE ] || { fail=$((fail + 1)); echo "FAIL #$n: empty files must be INCOMPLETE, got '$got'"; }
n=$((n + 1))
got=$(sh "$T/s9_collect.sh" "$tmp/nonexistent" "$tmp/nonexistent" "$tmp/nonexistent" 2> /dev/null | awk -f "$T/s9_eval.awk" | sed -n 's/^VERDICT \([A-Z]*\).*/\1/p')
[ "$got" = INCOMPLETE ] || { fail=$((fail + 1)); echo "FAIL #$n: missing files must be INCOMPLETE, got '$got'"; }

echo "test_s9_eval: $n checks, $fail failures"
[ "$fail" = 0 ]
