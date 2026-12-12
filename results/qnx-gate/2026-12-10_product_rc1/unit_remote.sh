#!/bin/sh
cd /tmp/timefence-rc1 || exit 2
uname -a; date
for t in budget acct config parser_audit spike_criteria governor; do
  echo "== target_test_$t =="
  ./target_test_$t 2>&1 | tail -4
  echo "EXIT target_test_$t=$?"
done
echo "== target_test_properties (small iteration budget) =="
TF_FUZZ_ITERS=20000 ./target_test_properties 2>&1 | tail -3
echo "EXIT target_test_properties=$?"
