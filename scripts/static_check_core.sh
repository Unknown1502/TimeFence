#!/usr/bin/env bash
# Static checks of the portable core (src/core/*.c, src/common/utils.c) with gcc only (no other analyser is installed;
# nothing is downloaded). HOST ONLY: the QNX-specific files (src/qnx/*) need qcc and are checked by
# scripts/windows/build_product_qnx.ps1 -Werror instead.
#
# Every diagnostic in the GATING passes is a failure; advisory findings are recorded separately (see the end of this file). Passes: strict warnings at -O0/-O2/-O3 (the optimiser-dependent warnings need -O2+),
# and gcc -fanalyzer (interprocedural: null deref, use-after-free, leaks, buffer overflow, uninitialised use).
# Usage: bash scripts/static_check_core.sh [outfile]   exit 0 = no diagnostics, 1 = diagnostics, 2 = environment error
set -u -o pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root" || exit 2
out="${1:-results/host/static_check.log}"
mkdir -p "$(dirname "$out")"
files=(src/core/budget.c src/core/acct.c src/core/config.c src/core/governor.c src/common/utils.c)
warn=(-std=c11 -Iinclude -Wall -Wextra -Wpedantic -Wconversion -Wsign-conversion -Wshadow -Wstrict-prototypes
      -Wmissing-prototypes -Wformat=2 -Wformat-overflow=2 -Wformat-truncation=1 -Wcast-align -Wnull-dereference
      -Wduplicated-cond -Wduplicated-branches -Wlogical-op -Wundef -Wredundant-decls -Wswitch-enum -Wstringop-overflow=4
      -Warray-bounds=2 -Wunused -Wuninitialized -Wmaybe-uninitialized -Wvla -Wwrite-strings -Werror)
command -v gcc > /dev/null || { echo "ERROR: gcc not found"; exit 2; }
{
  echo "static_check_core.sh  $(date -u +%FT%TZ)  $(gcc --version | head -1)"
  echo "files: ${files[*]}"
  sha256sum "${files[@]}"
} > "$out"
rc=0
for opt in -O0 -O2 -O3; do
  for f in "${files[@]}"; do
    if ! gcc "${warn[@]}" "$opt" -c -o /dev/null "$f" >> "$out" 2>&1; then echo "FAIL warnings $opt $f" | tee -a "$out"; rc=1; fi
  done
  echo "PASS-OR-RECORDED warnings $opt" >> "$out"
done
for f in "${files[@]}"; do
  if ! gcc -std=c11 -Iinclude -O2 -fanalyzer -Werror -c -o /dev/null "$f" >> "$out" 2>&1; then
    echo "FAIL analyzer $f" | tee -a "$out"; rc=1
  fi
done
# Advisory (recorded, NOT gating): -Wcast-qual and -Wformat-truncation=2. Reviewed 2026-12-10:
#  - cast-qual: src/core/acct.c tf_acct_get / tf_acct_part_of cast const away for the read-only helpers part_ptr/find_member, which only return pointers and never write through them;
#  - format-truncation=2: bounded snprintf into fixed buffers where truncation is intended (error text, reply text); tf_event_format checks the return value.
adv=0
for f in "${files[@]}"; do
  n=$(gcc -std=c11 -Iinclude -O2 -Wcast-qual -Wformat-truncation=2 -c -o /dev/null "$f" 2>&1 | grep -c "warning:")
  echo "ADVISORY $f warnings=$n" >> "$out"; adv=$((adv + n))
done
echo "ADVISORY total=$adv (not gating; classification in the script header comment)" | tee -a "$out"
echo "RESULT static_check_core $([ $rc -eq 0 ] && echo PASS || echo FAIL) (rc=$rc)" | tee -a "$out"
exit $rc
