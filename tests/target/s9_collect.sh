#!/bin/sh
# Build the one-line key=value record that s9_eval.awk judges, from the three raw files of one S9 variant.
# Usage: sh s9_collect.sh <server.out> <client.out> <events-file>
# part_consumed_ns = sum of "a=" (consumed ns) over the WINDOW events of the partition (each window's consumed CPU at its roll).
# Plain POSIX sh + awk + sed; runs unchanged on the QNX guest and on the host (tests/scripts/test_s9_eval.sh).
srv=$1; cli=$2; evs=$3
sdone=$(grep 'tf_ipc server done' "$srv" | tail -1)
cdone=$(grep 'tf_ipc client done' "$cli" | tail -1)
g() { echo "$1" | sed -n "s/.*[ ]$2=\([-0-9]*\).*/\1/p" | tail -1; }
part=$(awk '/ev=WINDOW/{for(i=1;i<=NF;i++){split($i,k,"="); if(k[1]=="a"){s+=k[2]; n++}}} END{printf "%.0f", s+0}' "$evs" 2> /dev/null)
echo "requests=$(g "$sdone" requests) served=$(g "$sdone" served) work_ms_total=$(g "$sdone" work_ms_total) server_cpu_ns=$(g "$sdone" self_cpu_ns) client_cpu_ns=$(g "$cdone" self_cpu_ns) part_consumed_ns=$part demoted_seen=$(g "$sdone" demoted_seen) demoted_prio_min=$(g "$sdone" demoted_prio_min) demoted_prio_max=$(g "$sdone" demoted_prio_max) own_prio_min=$(g "$sdone" own_prio_min) own_prio_max=$(g "$sdone" own_prio_max) sent=$(g "$cdone" sent) sent_demoted=$(g "$cdone" sent_demoted)"
