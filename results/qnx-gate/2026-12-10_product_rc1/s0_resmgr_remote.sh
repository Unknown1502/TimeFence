#!/bin/sh
# S0: resource manager + CLI smoke test. NO workload is started and no process is enrolled.
d=/tmp/timefence-rc1; cd $d || exit 2
uname -a; date; id
./timefenced --exit-after 60 --prio 40 > $d/s0_daemon.log 2>&1 &
DP=$!
sleep 2
echo "== daemon pid=$DP alive? =="; pidin -p $DP 2>&1 | head -3
echo "== nodes =="; ls -ln /dev/timefence 2>&1
echo "== tf status =="; ./tf status; echo "rc=$?"
echo "== daemon priority after status (fixed-priority channel?) =="; pidin -p $DP 2>&1 | tail -1
echo "== tf create/show/modify =="
./tf create web 20 100ms; echo "rc=$?"
./tf create batch 30 50ms hard; echo "rc=$?"
./tf show; echo "rc=$?"
./tf show web; echo "rc=$?"
./tf modify web budget=25 window=200ms; echo "rc=$?"
./tf mode web hard; echo "rc=$?"
./tf mode web adaptive; echo "rc=$?"
echo "== rejected commands =="
./tf create web 20 100ms; echo "rc=$? (duplicate)"
./tf create big 90 100ms; echo "rc=$? (over 100%)"
./tf create bad 0 100ms; echo "rc=$? (zero budget)"
./tf create tiny 10 1ms; echo "rc=$? (window below floor)"
./tf join web 1; echo "rc=$? (pid 1)"
./tf join web 999999; echo "rc=$? (no such pid)"
./tf join nosuch 5; echo "rc=$?"
./tf 'create x;rm' 5 5ms; echo "rc=$? (CLI arg validation)"
echo "== raw ctl write of an overlong / NUL-less garbage line =="
printf 'create zz budget=1 window=10ms\ncreate yy budget=1 window=10ms\n' > /dev/timefence/ctl; echo "rc=$? (two commands in one write)"
echo "== non-root =="
su qnxuser -c "$d/tf show" | head -3; echo "rc=$?"
su qnxuser -c "$d/tf create evil 1 10ms"; echo "rc=$? (must be refused)"
echo "== daemon priority after many client messages =="; pidin -p $DP 2>&1 | tail -1
echo "== remove =="
./tf remove batch; echo "rc=$?"
./tf show
echo "== events =="
./tf events
echo "== daemon log =="; cat $d/s0_daemon.log
echo "== stop daemon with SIGTERM =="
kill -TERM $DP; sleep 2
echo "-- log after TERM --"; tail -3 $d/s0_daemon.log
ls /dev/timefence 2>&1 | head -2
echo "== done =="
