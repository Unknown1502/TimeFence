#!/usr/bin/env bash
# Build and run the host unit tests (pure-C core only; proves nothing about QNX behaviour).
# Usage: scripts/build_host.sh [make args...]   e.g. scripts/build_host.sh SAN=
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
make -C "$root" test "$@"
