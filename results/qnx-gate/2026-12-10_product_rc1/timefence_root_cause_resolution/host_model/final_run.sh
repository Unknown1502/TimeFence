#!/usr/bin/env bash
# One command: build, self-test, all suites, mutation check, hashes. HOST ONLY.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
bash "$here/run_all.sh" 200 20261210
bash "$here/mutation_check.sh" > "$here/out/mutation_check.txt" 2>&1 || true
( cd "$here/out" && sha256sum environment.txt selftest.txt suite_all.txt mutation_check.txt target_s1_regime.txt > SHA256SUMS )
tail -2 "$here/out/mutation_check.txt"
echo FINAL_RUN_DONE
