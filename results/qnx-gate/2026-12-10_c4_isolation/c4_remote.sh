#!/bin/sh
# Runs on the QNX guest as root. Controlled test hogs only; nothing else is touched.
d=/tmp/timefence-c4; cd $d || exit 2
chmod 755 $d; : > $d/hog_r.out; : > $d/hog_u.out; chmod 666 $d/hog_*.out
echo "== env =="; uname -a; id; date
runcase() { # label hog_owner(root|user) caller(root|user) outfile
  label=$1; owner=$2; caller=$3; out=$d/$4
  if [ $owner = root ]; then ./spike_hog --seconds 12 > $out 2>&1 & else su qnxuser -c "$d/spike_hog --seconds 12" > $out 2>&1 & fi
  sleep 2
  hp=$(sed -n 's/^spike_hog pid=\([0-9]*\).*/\1/p' $out | head -1)
  echo "== case $label: hog pid=$hp owner=$owner caller=$caller =="
  [ -n "$hp" ] || { echo "RESULT $label INCOMPLETE no hog pid"; cat $out; return; }
  ls -ln /proc/$hp 2>&1 | head -2
  if [ $caller = root ]; then ./spike_c4 $hp 1 --assume-policy 2 --assume-orig-prio 10; else su qnxuser -c "$d/spike_c4 $hp 1 --assume-policy 2 --assume-orig-prio 10"; fi
  echo "spike_c4 exit=$?"
  wait
}
runcase control_root_on_root root root hog_c0.out
runcase C4_nonroot_on_root_hog root user hog_c1.out
runcase C4_nonroot_on_same_uid_hog user user hog_c2.out
echo "== done =="
