#!/usr/bin/env bash
# Argument-handling test for scripts/deploy_qemu.sh using STUB ssh/scp binaries.
# This tests only the shell logic (validation, quoting, option placement). It does not and cannot
# say anything about a real ssh server or a QNX guest.
set -u
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin"
for t in ssh scp; do
    printf '#!/usr/bin/env bash\nprintf "%%s\n" "$(basename "$0") $*" >>"%s/calls.log"\n' "$work" >"$work/bin/$t"
    chmod +x "$work/bin/$t"
done
echo hello >"$work/prog"; echo x >"$work/-dash"; echo x >"$work/co:lon"
fails=0
check() {  # label expected_rc cmd...
    local label="$1" want="$2"; shift 2
    : >"$work/calls.log"
    PATH="$work/bin:$PATH" "$@" >"$work/out" 2>&1
    local rc=$?
    if [[ $rc -eq $want ]]; then echo "PASS $label (rc=$rc)"; else echo "FAIL $label: rc=$rc want $want"; cat "$work/out"; fails=$((fails+1)); fi
}
calls() { cat "$work/calls.log"; }
d="$root/scripts/deploy_qemu.sh"

check "no target"                         2 env -u TF_TARGET "$d" "$work/prog"
check "no files"                          2 env TF_TARGET=root@10.0.0.2 "$d"
check "option-injection target"           2 env TF_TARGET='-oProxyCommand=touch /tmp/pwn' "$d" "$work/prog"
[[ -z "$(calls)" ]] && echo "PASS injection target never reached ssh" || { echo "FAIL ssh was called"; fails=$((fails+1)); }
check "target with space"                 2 env TF_TARGET='root@a b' "$d" "$work/prog"
check "target with shell metachar"        2 env TF_TARGET='root@h;id' "$d" "$work/prog"
check "dir with quote"                    2 env TF_TARGET=root@10.0.0.2 TF_TARGET_DIR="/tmp/x'; id; '" "$d" "$work/prog"
check "dir with dotdot"                   2 env TF_TARGET=root@10.0.0.2 TF_TARGET_DIR="/tmp/../etc" "$d" "$work/prog"
check "relative dir"                      2 env TF_TARGET=root@10.0.0.2 TF_TARGET_DIR="tmp/x" "$d" "$work/prog"
check "missing file"                      2 env TF_TARGET=root@10.0.0.2 "$d" "$work/nope"
check "port out of range"                 2 env TF_TARGET=root@10.0.0.2 TF_SSH_PORT=70000 "$d" "$work/prog"
check "port not a number"                 2 env TF_TARGET=root@10.0.0.2 TF_SSH_PORT='22;id' "$d" "$work/prog"
check "bad -o token"                      2 env TF_TARGET=root@10.0.0.2 TF_SSH_OO='ProxyCommand=a b' "$d" "$work/prog"
check "bad -o token with metachar"        2 env TF_TARGET=root@10.0.0.2 TF_SSH_OO='Foo=$(id)' "$d" "$work/prog"
check "leading-dash file name"            2 env TF_TARGET=root@10.0.0.2 "$d" "$work/-dash"
check "colon in directory part is fine, in name is refused" 2 env TF_TARGET=root@10.0.0.2 "$d" "$work/co:lon"

check "valid call"                        0 env TF_TARGET=root@10.0.0.2 "$d" "$work/prog"
c="$(calls)"
echo "$c" | grep -q "^scp .* -- $work/prog root@10.0.0.2:/tmp/timefence/$" && echo "PASS scp argv: '--' before operands, absolute file, dest dir" || { echo "FAIL scp argv: $c"; fails=$((fails+1)); }
echo "$c" | grep -q "^ssh .* -- root@10.0.0.2 mkdir -p '/tmp/timefence'$" && echo "PASS ssh mkdir argv quoted" || { echo "FAIL ssh mkdir argv"; fails=$((fails+1)); }
echo "$c" | grep -q "chmod 755 '/tmp/timefence/prog'" && echo "PASS chmod issued" || { echo "FAIL chmod"; fails=$((fails+1)); }

check "port: ssh uses -p, scp uses -P"    0 env TF_TARGET=root@10.0.0.2 TF_SSH_PORT=2222 "$d" "$work/prog"
c="$(calls)"
echo "$c" | grep -q "^ssh .* -p 2222 " && echo "$c" | grep -q "^scp .* -P 2222 " && ! echo "$c" | grep -q "^scp .* -p 2222" \
    && echo "PASS port flags differ per tool" || { echo "FAIL port flags: $c"; fails=$((fails+1)); }
check "ident + -o options accepted"       0 env TF_TARGET=root@10.0.0.2 TF_SSH_IDENT="$work/prog" TF_SSH_OO="StrictHostKeyChecking=accept-new UserKnownHostsFile=/dev/null" "$d" "$work/prog"
calls | grep -q "StrictHostKeyChecking=accept-new" && echo "PASS -o forwarded to both tools" || { echo "FAIL -o forwarding"; fails=$((fails+1)); }

echo "failures: $fails"
exit $((fails != 0))
