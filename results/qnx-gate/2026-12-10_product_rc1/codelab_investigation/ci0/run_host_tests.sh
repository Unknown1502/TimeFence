#!/usr/bin/env bash
# Host-only validation of the CI-0 tooling.  Nothing here touches a QNX guest, a VM, a real tracelogger/traceprinter or the network.
#   1. iq_core.h unit tests (ASan + UBSan, -Wall -Wextra -Werror)
#   2. the real main() of instr_query.c against a fake TraceEvent()
#   3. the shell-script suite under dash and under bash --posix (fake tracelogger/probe/pidin/on/id/sleep/cp/ssh/scp)
#   4. the mutation check (sh + C mutants)            skip with RUN_MUTATION=0
# Usage: bash run_host_tests.sh [logfile]      Exit 0 only if every stage passes.
set -u -o pipefail
here="$(cd "$(dirname "$0")" && pwd)"
log="${1:-/dev/stdout}"
rc=0
tmp="$(mktemp -d /tmp/ci0all.XXXXXX)"; trap 'rm -rf "$tmp"' EXIT
{
  echo "run_host_tests.sh at $(date -u +%Y-%m-%dT%H:%M:%SZ)  gcc: $(gcc --version | head -1)  dash: $(command -v dash)  bash: ${BASH_VERSION}"
  if gcc -std=c11 -g -O0 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize-recover=all -I"$here" -o "$tmp/core" "$here/tests/test_iq_core.c"; then
    "$tmp/core" || rc=1
  else echo "COMPILE FAILED: test_iq_core.c"; rc=1; fi
  bash "$here/tests/test_instr_query_stub.sh" || rc=1
  for sh in dash "bash --posix"; do bash "$here/tests/test_ci0_scripts.sh" "$sh" || rc=1; done
  if [ "${RUN_MUTATION:-1}" = 1 ]; then bash "$here/tests/mutation_check_ci0.sh" all || rc=1; else echo "SKIPPED mutation check (RUN_MUTATION=0)"; fi
  echo "OVERALL rc=$rc"
} >"$log" 2>&1
exit $rc
