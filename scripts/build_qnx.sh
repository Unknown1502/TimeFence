#!/usr/bin/env bash
# Build the TimeFence QNX 8.0 target binaries (currently: the feasibility-gate spikes).
#
# STATUS: NOT EXECUTED. No QNX SDP on the development machine (docs/ENVIRONMENT_AUDIT.md).
# The spike sources have never been through qcc; expect compile errors on the first run and
# record them as evidence (results/qnx-gate/), do not hide them.
#
# Prerequisite: `source <your SDP>/qnxsdp-env.sh`. No SDK path is hardcoded here.
# Output: build/qnx/x86_64/<binary> and build/qnx/x86_64/build.log
#   TF_WERROR=1   treat compiler warnings as errors (default: warnings are kept and counted, never hidden)
# Exit: 0 all built, 1 at least one compile failed (or warnings under TF_WERROR=1), 2 environment problem.
set -uo pipefail

if [[ -z "${QNX_HOST:-}" || -z "${QNX_TARGET:-}" ]]; then
    echo "build_qnx: QNX_HOST/QNX_TARGET are unset. Run: source <sdp>/qnxsdp-env.sh" >&2
    exit 2
fi
if ! command -v qcc >/dev/null 2>&1; then
    echo "build_qnx: qcc not on PATH even though QNX_HOST=$QNX_HOST" >&2
    exit 2
fi
variant="gcc_ntox86_64"
# [A] the variant name is the one used in QNX 7.x examples; confirm it against this list.
if ! qcc -V 2>&1 | grep -q -- "$variant"; then
    echo "build_qnx: qcc does not list variant '$variant' (qcc -V). Edit \$variant after reading that list." >&2
    exit 2
fi

root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/build/qnx/x86_64"
mkdir -p "$out"
log="$out/build.log"
# gnu11, not c11: strict ISO mode can hide POSIX/QNX declarations in system headers.
flags=("-V$variant" -std=gnu11 -Wall -Wextra -O2 -g)
[[ "${TF_WERROR:-0}" == "1" ]] && flags+=(-Werror)

shopt -s nullglob
sources=("$root"/tests/spike/spike_*.c)
if [[ ${#sources[@]} -eq 0 ]]; then
    echo "build_qnx: no spike sources under $root/tests/spike" >&2
    exit 2
fi

{
    echo "build_qnx at $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "QNX_HOST=$QNX_HOST"
    echo "QNX_TARGET=$QNX_TARGET"
    echo "flags: ${flags[*]}"
    qcc -V 2>&1 | head -20
} >"$log"

fail=0
for src in "${sources[@]}"; do
    name="$(basename "$src" .c)"
    one="$out/$name.compile.log"
    if qcc "${flags[@]}" -o "$out/$name" "$src" >"$one" 2>&1; then
        status="OK  "
    else
        status="FAIL"
        fail=1
        rm -f "$out/$name"   # never leave a stale binary that looks like a fresh build
    fi
    warns="$(grep -c 'warning:' "$one")"
    errs="$(grep -c 'error:' "$one")"
    { echo "--- $name"; cat "$one"; } >>"$log"
    echo "$status $name  warnings=$warns errors=$errs  (log: $one)" | tee -a "$log"
done
exit "$fail"
