#!/usr/bin/env bash
# Reproduce every number in MODEL_RESULTS.md: build, self-test, all suites, hashes.
# HOST ONLY. No QNX, no guest, no network. Usage: bash run_all.sh [RUNS] [SEED]   (defaults 200 20261210)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
runs="${1:-200}"
seed="${2:-20261210}"
mkdir -p "$here/out"
bash "$here/build.sh"
{
  echo "date_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "host=$(uname -srmo)"
  echo "cc=$(cc --version | head -1)"
  echo "command=./build/tfmodel --suite all --runs $runs --seed $seed"
  echo "source_sha256=$(sha256sum "$here/tfmodel.c" | cut -d' ' -f1)"
} > "$here/out/environment.txt"
"$here/build/tfmodel" --selftest > "$here/out/selftest.txt" 2>&1 || { cat "$here/out/selftest.txt"; exit 1; }
"$here/build/tfmodel" --suite all --runs "$runs" --seed "$seed" > "$here/out/suite_all.txt"
( cd "$here/out" && sha256sum environment.txt selftest.txt suite_all.txt > SHA256SUMS )
cat "$here/out/selftest.txt"
echo "wrote $here/out/suite_all.txt"
cat "$here/out/SHA256SUMS"
