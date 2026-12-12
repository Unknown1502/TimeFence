#!/bin/sh
# S1 starvation protection, one case per invocation: sh s1_remote.sh <off|adaptive|hard> <runtag>
# Controlled processes only: tf_periodic (victim, prio 20, never enrolled) and tf_hog (prio 30; enrolled unless mode=off).
mode=$1; tag=$2; JOIN=${3:-0}; WIN=${4:-10ms}; d=/tmp/timefence-rc1; cd $d || exit 2
out=$d/s1_${mode}_${tag}; : > $out.txt
{
echo "== S1 mode=$mode tag=$tag =="; uname -a; date; id
# watchdog at priority 55 (above everything here): kills the test hog even if the governor failed to protect the system
on -p 55 sh -c 'sleep 45; slay -f tf_hog' > /dev/null 2>&1 &
WD=$!
DP=""
if [ $mode != off ]; then
  ./timefenced --exit-after 40 --prio 40 > $out.daemon.log 2>&1 &
  DP=$!
  sleep 1
  m=adaptive; [ $mode = hard ] && m=hard
  ./tf create hogs 25 $WIN $m || echo "CREATE FAILED"
fi
./tf_periodic --period-ms 10 --work-ms 2 --seconds 10 --prio 20 > $out.periodic.txt 2>&1 &
PP=$!
sleep 1
if [ $mode = off ]; then
  ./tf_hog --seconds 10 --prio 30 > $out.hog.txt 2>&1
else
  if [ "$JOIN" = 1 ]; then
    ./tf_hog --seconds 10 --prio 30 > $out.hog.txt 2>&1 &
    HP=$!
    sleep 0.2
    ./tf join hogs $HP
    wait $HP
  else
    ./tf run hogs -- ./tf_hog --seconds 10 --prio 30 > $out.hog.txt 2>&1
  fi
fi
echo "hog exit=$?"
wait $PP
echo "periodic exit=$?"
cat $out.periodic.txt | grep -v '^CSV'
echo "-- hog --"; cat $out.hog.txt
if [ $mode != off ]; then
  echo "-- partition --"; ./tf show hogs
  echo "-- events (counts) --"; ./tf events > $out.events.txt; grep -o 'ev=[A-Z]*' $out.events.txt | sort | uniq -c
  echo "-- first 12 events --"; head -12 $out.events.txt
  kill -TERM $DP; sleep 1; echo "-- daemon log --"; cat $out.daemon.log
fi
kill $WD 2>/dev/null
echo "== done =="
} > $out.txt 2>&1
