#!/usr/bin/env bash
# Build the HOST SIMULATION. Output goes to host_model/build/ (not part of the product build, not QNX).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$here/build"
cc -std=c11 -O2 -Wall -Wextra -Werror -o "$here/build/tfmodel" "$here/tfmodel.c" -lm
echo "built $here/build/tfmodel"
