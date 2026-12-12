#!/bin/sh
# Guest side: run the portable unit tests (built for QNX) and report each real exit status.
# Usage: sh unit_remote.sh [dir]   (default /tmp/timefence-rc1)
d=${1:-/tmp/timefence-rc1}
cd "$d" || exit 2
uname -a
date
fail=0
for t in budget acct config parser_audit spike_criteria governor; do
  ./target_test_$t > "unit_$t.out" 2>&1
  rc=$?
  tail -1 "unit_$t.out"
  echo "UNITRC $t $rc"
  [ $rc -eq 0 ] || fail=1
done
TF_FUZZ_ITERS=${TF_FUZZ_ITERS:-20000} ./target_test_properties > unit_properties.out 2>&1
rc=$?
tail -1 unit_properties.out
echo "UNITRC properties $rc"
[ $rc -eq 0 ] || fail=1
echo "UNIT_OVERALL $fail"
exit $fail
