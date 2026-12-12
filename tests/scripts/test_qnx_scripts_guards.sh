#!/usr/bin/env bash
# Guard-path tests for scripts/run_qemu.sh and scripts/build_qnx.sh using STUB mkqnximage/qcc.
# Tests only the shell logic (refusals, argument construction, exit codes). It says nothing about
# the real mkqnximage or qcc, and nothing about QNX.
set -u
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fails=0
ok()   { echo "PASS $1"; }
bad()  { echo "FAIL $1"; fails=$((fails+1)); }
expect_rc() { local label="$1" want="$2"; shift 2; "$@" >"$work/out" 2>&1; local rc=$?
    [[ $rc -eq $want ]] && ok "$label (rc=$rc)" || { bad "$label: rc=$rc want $want"; cat "$work/out"; }; }

# ---- run_qemu.sh
mkdir -p "$work/bin"
cat >"$work/bin/mkqnximage" <<'STUB'
#!/usr/bin/env bash
echo "mkqnximage $*" >>"$STUB_LOG"
case "$*" in *--getip*) echo "${STUB_IP-10.0.2.15}";; esac
mkdir -p local output; echo "stub" >local/options
exit 0
STUB
chmod +x "$work/bin/mkqnximage"
export STUB_LOG="$work/mk.log"
q="$root/scripts/run_qemu.sh"
no_mk="$work/nomk"; mkdir -p "$no_mk"; for t in bash env dirname mkdir cd ls timeout tail; do ln -sf "$(command -v $t)" "$no_mk/$t" 2>/dev/null; done
expect_rc "run_qemu without mkqnximage on PATH" 2 env PATH="$no_mk" "$(command -v bash)" "$q" start
expect_rc "run_qemu bad subcommand"             2 env PATH="$work/bin:$PATH" TF_IMAGE_DIR="$work/img0" "$q" frobnicate
mkdir -p "$work/foreign"; echo precious >"$work/foreign/notes.txt"
expect_rc "run_qemu refuses a foreign non-empty dir" 2 env PATH="$work/bin:$PATH" TF_IMAGE_DIR="$work/foreign" "$q" start
[[ "$(cat "$work/foreign/notes.txt")" == "precious" && ! -e "$work/foreign/local" ]] && ok "foreign directory untouched" || bad "foreign directory modified"
: >"$STUB_LOG"
expect_rc "run_qemu start (stub)" 0 env PATH="$work/bin:$PATH" TF_IMAGE_DIR="$work/img1" TF_MKQNX_OPTS="--cpu=2 --ram=1G" "$q" start
grep -q -- "--type=qemu --arch=x86_64 --cpu=2 --ram=1G --run=-h" "$STUB_LOG" && ok "start passes type/arch/extra opts then --run=-h" || { bad "start argv"; cat "$STUB_LOG"; }
grep -q -- "--getip" "$STUB_LOG" && ok "start asks for the ip" || bad "no --getip"
expect_rc "run_qemu start again in an mkqnximage dir" 0 env PATH="$work/bin:$PATH" TF_IMAGE_DIR="$work/img1" "$q" start
expect_rc "run_qemu no ip -> failure"  1 env PATH="$work/bin:$PATH" TF_IMAGE_DIR="$work/img1" STUB_IP= TF_GETIP_TIMEOUT=5 "$q" ip
expect_rc "run_qemu bad timeout"       2 env PATH="$work/bin:$PATH" TF_IMAGE_DIR="$work/img1" TF_GETIP_TIMEOUT='5;id' "$q" ip
expect_rc "run_qemu missing ssh ident" 2 env PATH="$work/bin:$PATH" TF_IMAGE_DIR="$work/img1" TF_SSH_IDENT="$work/none" "$q" start
expect_rc "run_qemu stop"              0 env PATH="$work/bin:$PATH" TF_IMAGE_DIR="$work/img1" "$q" stop
grep -q -- "--stop" "$STUB_LOG" && ok "stop passes --stop" || bad "no --stop"

# ---- build_qnx.sh (environment guard only; compiling needs a real qcc)
b="$root/scripts/build_qnx.sh"
expect_rc "build_qnx without QNX env"  2 env -u QNX_HOST -u QNX_TARGET "$b"
expect_rc "build_qnx env set but no qcc" 2 env PATH="$no_mk" QNX_HOST=/x QNX_TARGET=/y "$(command -v bash)" "$b"
cat >"$work/bin/qcc" <<'STUB'
#!/usr/bin/env bash
[[ "$1" == "-V" ]] && { echo "qcc stub: gcc_ntoaarch64le"; exit 0; }
exit 1
STUB
chmod +x "$work/bin/qcc"
expect_rc "build_qnx refuses when the variant is not listed" 2 env PATH="$work/bin:$PATH" QNX_HOST=/x QNX_TARGET=/y "$b"
echo "failures: $fails"
exit $((fails != 0))
