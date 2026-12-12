#!/bin/bash
# HOST-ONLY tests of deploy_ar1_min_v2.sh and xp1_run.sh (remediation sprint 1).  Never contacts a guest: the scripts under
# test are run from COPIES in which only the PINNED CONSTANTS block is substituted (everything else is verified identical
# to the shipped file); the pinned ssh / scp point to fake executables that log their arguments and simulate a guest
# directory.  The shipped file itself is exercised for the checks that need no pinned file (environment refusal, usage).
# These tests show host-side logic only; they are NOT target validation.
# usage: bash test_deploy_ar1_min_v2.sh     prints: DEPLOY_V2_TESTS checks=N failed=M skipped=K
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SDIR="$HERE/../scripts"; [ -n "${DEP_SUT:-}" ] && SDIR_DEP=$(dirname "$DEP_SUT")
DEP="${DEP_SUT:-$SDIR/deploy_ar1_min_v2.sh}"; XPS="$SDIR/xp1_run.sh"; WRAP="$SDIR/target/probe_remote.sh"
T=$(mktemp -d /tmp/dptest.XXXXXX) || exit 9
trap 'rm -rf "$T"' EXIT
checks=0; failed=0; skipped=0
ok()   { checks=$((checks+1)); }
bad()  { checks=$((checks+1)); failed=$((failed+1)); echo "FAIL: $1"; }
eq()   { if [ "$2" = "$3" ]; then ok; else bad "$1 (got '$2' want '$3')"; fi; }
has()  { if printf '%s' "$2" | grep -qF -- "$3"; then ok; else bad "$1 (missing '$3')"; fi; }
hasnt(){ if printf '%s' "$2" | grep -qF -- "$3"; then bad "$1 (unexpected '$3')"; else ok; fi; }
notok() { if printf "%s\n" "$2" | grep -qx "DEPLOY OK"; then bad "$1 (a line DEPLOY OK was printed)"; else ok; fi; }
skip() { skipped=$((skipped+1)); echo "SKIPPED: $1"; }

TIMEOUT_BIN=$(command -v timeout) || { echo "no timeout binary"; exit 9; }
mkdir -p "$T/bin" "$T/keys" "$T/build" "$T/guest" "$T/calls" "$T/decoy"
# ---- fixtures: ssh config / known_hosts / probe binary / wrapper
printf 'Host tf-qnx\n  HostName 127.0.0.1\n  Port 2222\n  User root\n' > "$T/keys/ssh_config"
printf '[127.0.0.1]:2222 ssh-ed25519 AAAAFAKEFAKEFAKE\n' > "$T/keys/known_hosts"
printf 'FAKE-TIMER-PROBE2-BINARY\n' > "$T/build/timer_probe2"
sha() { sha256sum < "$1" | awk '{print $1}'; }
SSHC_SHA=$(sha "$T/keys/ssh_config"); KH_SHA=$(sha "$T/keys/known_hosts"); TP2_SHA=$(sha "$T/build/timer_probe2")

# ---- fake ssh / scp (log argv NUL-separated, one file per call; simulate the guest directory $T/guest)
cat > "$T/bin/ssh" <<'EOF'
#!/bin/bash
[ "${1:-}" = -V ] && { echo "OpenSSH_fake (test double)"; exit 0; }
n=$(cat "$FAKE_T/ncalls" 2>/dev/null || echo 0); n=$((n+1)); echo $n > "$FAKE_T/ncalls"
{ printf 'ssh\0'; printf '%s\0' "$@"; } > "$FAKE_T/calls/$(printf %03d $n).argv"
cmd="${!#}"; G="$FAKE_T/guest"
case "$cmd" in
  *AR1_NO_OPENSSL*)
    [ -n "${FAKE_NO_OPENSSL:-}" ] && { echo AR1_NO_OPENSSL; exit 14; }
    echo "AR1_UNAME=${FAKE_UNAME:-QNX timefence-qnx 8.0.0 2025/10/06-11:34:30EDT x86_64 x86pc}"
    echo "AR1_BOOT=${FAKE_BOOT:-Dec 09 17:28:17 UTC 2026}"
    if [ -n "${FAKE_DIR_SYMLINK:-}" ]; then echo AR1_DIR_IS_SYMLINK; exit 14; fi
    if [ "$(ls -A "$G" | wc -l)" -ne 0 ]; then echo "AR1_DIR_NOT_EMPTY $(ls -A "$G" | wc -l)"; exit 14; fi
    echo AR1_MKDIR_OK; exit 0 ;;
  *AR1_SHA_BEGIN*)
    [ -n "${FAKE_G3_RC:-}" ] && { echo "g3 failed"; exit "$FAKE_G3_RC"; }
    [ -n "${FAKE_EXTRA:-}" ] && echo junk > "$G/extra_file"
    echo AR1_SHA_BEGIN
    for f in timer_probe2 probe_remote.sh; do
      h=$(sha256sum < "$G/$f" | awk '{print $1}'); [ -n "${FAKE_BAD_HASH:-}" ] && [ "$f" = "$FAKE_BAD_HASH" ] && h=0000000000000000000000000000000000000000000000000000000000000000
      echo "SHA2-256(/tmp/tf-blocker/$f)= $h"
    done
    echo AR1_SHA_END; echo AR1_LS_BEGIN; ls -A "$G"; echo AR1_LS_END; exit 0 ;;
  *"## end"*)  # xp1
    [ -n "${FAKE_XP1_RC:-}" ] && { cat "$FAKE_XP1_OUT" 2>/dev/null; exit "$FAKE_XP1_RC"; }
    cat "$FAKE_XP1_OUT"; exit 0 ;;
esac
echo "fake ssh: unexpected command" >&2; exit 99
EOF
cat > "$T/bin/scp" <<'EOF'
#!/bin/bash
n=$(cat "$FAKE_T/ncalls" 2>/dev/null || echo 0); n=$((n+1)); echo $n > "$FAKE_T/ncalls"
{ printf 'scp\0'; printf '%s\0' "$@"; } > "$FAKE_T/calls/$(printf %03d $n).argv"
src="${@: -2:1}"; dst="${!#}"; name="${dst##*/}"
[ -n "${FAKE_SCP_FAIL_ON:-}" ] && [ "$name" = "$FAKE_SCP_FAIL_ON" ] && { echo "scp: connection lost" >&2; exit 1; }
case "$dst" in tf-qnx:/tmp/tf-blocker/*) cp "$src" "$FAKE_T/guest/$name" ;; *) echo "fake scp: unexpected destination $dst" >&2; exit 98 ;; esac
exit 0
EOF
chmod +x "$T/bin/ssh" "$T/bin/scp"
export FAKE_T="$T"

# ---- transformed copies: ONLY the PINNED CONSTANTS block differs
mkdir -p "$T/dep/scripts/target"
cp "$WRAP" "$T/dep/scripts/target/probe_remote.sh"
PR_SHA=$(sha "$T/dep/scripts/target/probe_remote.sh")
mkblock() { # $1 = kind (dep|xp)
  cat <<EOF
PIN_SSH=$T/bin/ssh
PIN_SCP=$T/bin/scp
PIN_TIMEOUT=$TIMEOUT_BIN
PIN_SSHC=$T/keys/ssh_config
PIN_SSHC_SHA256=$SSHC_SHA
PIN_KNOWN_HOSTS=$T/keys/known_hosts
PIN_KNOWN_HOSTS_SHA256=$KH_SHA
PIN_ALIAS=tf-qnx
PIN_HOST=127.0.0.1
PIN_PORT=2222
PIN_USER=root
EOF
  if [ "$1" = dep ]; then printf 'PIN_GDIR=/tmp/tf-blocker\nPIN_SHA_TP2=%s\nPIN_SHA_PR=%s\nPIN_XP1_MAX_AGE_S=86400\n' "$TP2_SHA" "$PR_SHA"; else echo 'PIN_XP1_TIMEOUT_S=30'; fi
}
transform() { # $1 src $2 dst $3 kind
  awk -v blk="$(mkblock "$3")" '/^# ===== BEGIN PINNED CONSTANTS/{print; print blk; skip=1; next} /^# ===== END PINNED CONSTANTS/{skip=0} !skip{print}' "$1" > "$2"
  chmod +x "$2"
}
transform "$DEP" "$T/dep/scripts/deploy_ar1_min_v2.sh" dep
mkdir -p "$T/xp/scripts"; transform "$XPS" "$T/xp/scripts/xp1_run.sh" xp
D2="$T/dep/scripts/deploy_ar1_min_v2.sh"; X2="$T/xp/scripts/xp1_run.sh"
nonblock() { sed '/^# ===== BEGIN PINNED CONSTANTS/,/^# ===== END PINNED CONSTANTS/d' "$1"; }
eq "deploy copy differs only inside the PINNED block" "$(diff <(nonblock "$DEP") <(nonblock "$D2") >/dev/null && echo same)" same
eq "xp1 copy differs only inside the PINNED block" "$(diff <(nonblock "$XPS") <(nonblock "$X2") >/dev/null && echo same)" same
eq "exactly one PINNED block in deploy" "$(grep -c '^# ===== BEGIN PINNED CONSTANTS' "$DEP")" 1
eq "exactly one PINNED block in xp1" "$(grep -c '^# ===== BEGIN PINNED CONSTANTS' "$XPS")" 1
eq "syntax deploy (bash -n)" "$(bash -n "$DEP" 2>&1 && echo ok)" ok
eq "syntax xp1 (bash -n)" "$(bash -n "$XPS" 2>&1 && echo ok)" ok
# the two scripts pin the SAME target identity
for k in PIN_SSH PIN_SCP PIN_TIMEOUT PIN_SSHC PIN_SSHC_SHA256 PIN_KNOWN_HOSTS PIN_KNOWN_HOSTS_SHA256 PIN_ALIAS PIN_HOST PIN_PORT PIN_USER; do
  eq "same pin $k in deploy and xp1" "$(grep "^$k=" "$DEP")" "$(grep "^$k=" "$XPS")"
done

# ---- XP-1 evidence fixture builder
xp_body() {
cat <<'EOF'
## uname
QNX timefence-qnx 8.0.0 2025/10/06-11:34:30EDT x86_64 x86pc
## id
uid=0(root) gid=0(root)
## date
Fri Dec 11 08:00:00 UTC 2026
## pidin info
CPU:X86_64 Release:8.0.0  FreeMem:860MB/1023MB BootTime:Dec 09 17:28:17 UTC 2026
Processor1: 524974 Intel 686 F6M140S1 2416MHz FPU
## pidin
(synthetic test content)
## pidin ar
     pid Arguments
       1 procnto-smp-instr -mr -d 0777 -u 0777
## dev/timefence
dev/timefence ABSENT
## tf-blocker
tf-blocker ABSENT
## utilities
present id
present wc
present chmod
present ls
present openssl
## openssl self-test
SHA2-256(stdin)= 87428fc522803d31065e7bce3cf03fe475096631e5e07bbd7a0fde60c4cf25c7
## flag checks
ls -A OK
wc -l OK
## end
EOF
}
mkxp() { # DIR [mutation]
  local d=$1 m=${2:-none} endu; mkdir -p "$d"
  xp_body > "$d/xp1_output.txt"; echo "ssh_rc=0" > "$d/xp1_rc.txt"; : > "$d/xp1_stderr.txt"
  endu=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  case "$m" in old) endu=$(date -u -d '3 days ago' +%Y-%m-%dT%H:%M:%SZ) ;; esac
  { echo "start_utc=$endu"; echo "target=tf-qnx 127.0.0.1:2222 root"; echo "ssh_config_sha256=$SSHC_SHA"; echo "known_hosts_sha256=$KH_SHA"; echo "end_utc=$endu"; } > "$d/xp1_host.txt"
  case "$m" in
    noend) sed -i '$d' "$d/xp1_output.txt"; echo "trailing" >> "$d/xp1_output.txt" ;;
    rc255) echo "ssh_rc=255" > "$d/xp1_rc.txt" ;;
    noopenssl) sed -i 's/^present openssl$/MISSING openssl/' "$d/xp1_output.txt" ;;
    nochmod) sed -i '/^present chmod$/d' "$d/xp1_output.txt" ;;
    nolsA) sed -i "/^ls -A OK$/d" "$d/xp1_output.txt" ;;
    nowc) sed -i "s/^wc -l OK$/wc -l UNEXPECTED/" "$d/xp1_output.txt" ;;
    nohashfmt) sed -i '/^SHA2-256(stdin)/d' "$d/xp1_output.txt" ;;
    exists) sed -i 's/^tf-blocker ABSENT$/tf-blocker EXISTS/' "$d/xp1_output.txt" ;;
    otherpins) sed -i "s/^ssh_config_sha256=.*/ssh_config_sha256=deadbeef/" "$d/xp1_host.txt" ;;
    othertarget) sed -i "s/^target=.*/target=tf-qnx-diag-recovery 127.0.0.1:2222 root/" "$d/xp1_host.txt" ;;
    nohost) rm -f "$d/xp1_host.txt" ;;
  esac
  ( cd "$d" && sha256sum xp1_output.txt xp1_stderr.txt xp1_rc.txt $( [ -f xp1_host.txt ] && echo xp1_host.txt ) > SHA256SUMS )
  case "$m" in tamper) echo "tampered" >> "$d/xp1_output.txt" ;; esac
}
GOOD="$T/xp_good"; mkxp "$GOOD"

reset() { rm -rf "$T/calls" "$T/guest"; mkdir -p "$T/calls" "$T/guest"; echo 0 > "$T/ncalls"; unset FAKE_NO_OPENSSL FAKE_UNAME FAKE_BOOT FAKE_DIR_SYMLINK FAKE_G3_RC FAKE_EXTRA FAKE_BAD_HASH FAKE_SCP_FAIL_ON FAKE_XP1_RC FAKE_XP1_OUT; rm -rf "$T/evd"; }
ncalls() { cat "$T/ncalls"; }
argv_of() { tr '\0' '\n' < "$T/calls/$(printf %03d "$1").argv"; }
lastarg() { local -a a; mapfile -d '' -t a < "$T/calls/$(printf %03d "$1").argv"; printf '%s' "${a[${#a[@]}-1]}"; }
dep() { RC=0; OUT=$(cd "$T" && "$D2" "$@" 2>&1) || RC=$?; }
dep_env() { local e=$1; shift; RC=0; OUT=$(cd "$T" && env "$e" "$D2" "$@" 2>&1) || RC=$?; }
EXEC=(--execute --build-dir "$T/build" --xp1-evidence "$GOOD" --evidence-dir "$T/evd")

# static: the shipped pins are literal, absolute and as reviewed (a transformed copy cannot show this)
for k in PIN_SSH PIN_SCP PIN_TIMEOUT; do case "$(sed -n "s/^$k=//p" "$DEP")" in /*) ok ;; *) bad "static $k is not an absolute path" ;; esac; done
eq "static PIN_HOST" "$(sed -n 's/^PIN_HOST=//p' "$DEP")" 127.0.0.1; eq "static PIN_PORT" "$(sed -n 's/^PIN_PORT=//p' "$DEP")" 2222
eq "static PIN_USER" "$(sed -n 's/^PIN_USER=//p' "$DEP")" root; eq "static PIN_ALIAS" "$(sed -n 's/^PIN_ALIAS=//p' "$DEP")" tf-qnx
eq "static PIN_GDIR" "$(sed -n 's/^PIN_GDIR=//p' "$DEP")" /tmp/tf-blocker; eq "static PIN_SSHC_SHA256 shape" "$(sed -n 's/^PIN_SSHC_SHA256=//p' "$DEP" | grep -cE '^[0-9a-f]{64}$')" 1
eq "static PIN_KNOWN_HOSTS_SHA256 shape" "$(sed -n 's/^PIN_KNOWN_HOSTS_SHA256=//p' "$DEP" | grep -cE '^[0-9a-f]{64}$')" 1; eq "static PIN_SHA_TP2 shape" "$(sed -n 's/^PIN_SHA_TP2=//p' "$DEP" | grep -cE '^[0-9a-f]{64}$')" 1
eq "static no env-driven default in the pinned block" "$(sed -n '/BEGIN PINNED/,/END PINNED/p' "$DEP" | grep -c '\${')" 0
eq "static no ssh/scp invoked by bare name" "$(grep -vE '^[[:space:]]*#' "$DEP" | grep -cE '(^|[^A-Za-z_/"$-])(ssh|scp) -')" 0
eq "static script never deletes on the host" "$(grep -vE '^[[:space:]]*#' "$DEP" | grep -E '(^|[;&| ])rm ' | grep -vc 'rm \$G/timer_probe2')" 0
# ============ A. dry-run: plan content, no ssh/scp, consistent with execute
reset; dep --dry-run --build-dir "$T/build" --xp1-evidence "$GOOD"
eq "A1 dry-run rc" $RC 0; eq "A1 no ssh/scp call" "$(ncalls)" 0
has "A1 names alias" "$OUT" "alias tf-qnx -> 127.0.0.1:2222 user root"; has "A1 host sha timer_probe2" "$OUT" "$TP2_SHA  timer_probe2"
has "A1 host sha probe_remote" "$OUT" "$PR_SHA  probe_remote.sh"; has "A1 destination" "$OUT" "/tmp/tf-blocker/timer_probe2, /tmp/tf-blocker/probe_remote.sh"
has "A1 XP-1 verified" "$OUT" "XP-1 evidence: VERIFIED"; has "A1 not copied" "$OUT" "NOT copied: c4_matrix, s11_apply"
has "A1 explicit HostName option" "$OUT" "HostName=127.0.0.1"; has "A1 explicit Port option" "$OUT" "Port=2222"; has "A1 cleanup printed not run" "$OUT" "NOT run by this script"
has "A1 closing statement" "$OUT" "ssh and scp were NOT called"
reset; dep --build-dir "$T/build"; eq "A2 default mode is dry-run (rc 0, no calls)" "$RC:$(ncalls)" "0:0"; has "A2 execute needs evidence note" "$OUT" "--execute will additionally require --xp1-evidence"
PLAN_DRY=$(printf '%s\n' "$OUT" | sed '/^DRY RUN COMPLETE/,$d')
reset; dep --dry-run --build-dir "$T/build" --xp1-evidence "$GOOD"; PLAN_DRY=$(printf '%s\n' "$OUT" | sed '/^DRY RUN COMPLETE/,$d')

# ============ B. successful execution: exact calls, evidence, consistency with the plan
reset; AR1_APPROVED=AR-1 dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"
[ "$RC" -ne 0 ] && printf "   [deploy output tail]\n%s\n" "$(printf "%s\n" "$OUT" | tail -12)"
eq "B1 execute rc" $RC 0; has "B1 DEPLOY OK" "$OUT" "DEPLOY OK"; eq "B1 exactly 4 calls" "$(ncalls)" 4
eq "B1 call order" "$(for i in 1 2 3 4; do argv_of $i | head -1; done | tr '\n' ' ')" "ssh scp scp ssh "
eq "B1 guest holds exactly the two files" "$(ls -A "$T/guest" | tr '\n' ' ')" "probe_remote.sh timer_probe2 "
eq "B1 guest timer_probe2 identical" "$(sha "$T/guest/timer_probe2")" "$TP2_SHA"; eq "B1 guest probe_remote identical" "$(sha "$T/guest/probe_remote.sh")" "$PR_SHA"
eq "B1 scp #1 destination" "$(argv_of 2 | tail -1)" "tf-qnx:/tmp/tf-blocker/timer_probe2"; eq "B1 scp #2 destination" "$(argv_of 3 | tail -1)" "tf-qnx:/tmp/tf-blocker/probe_remote.sh"
eq "B1 scp sources are relative file names" "$(argv_of 2 | tail -2 | head -1):$(argv_of 3 | tail -2 | head -1)" "timer_probe2:probe_remote.sh"
for i in 1 2 3 4; do a=$(argv_of $i | tr '\n' ' '); has "B1 call $i pins HostName" "$a" "HostName=127.0.0.1"; has "B1 call $i pins Port" "$a" "Port=2222"; has "B1 call $i pins User" "$a" "User=root"; has "B1 call $i strict host keys" "$a" "StrictHostKeyChecking=yes"; has "B1 call $i pinned known_hosts" "$a" "UserKnownHostsFile=$T/keys/known_hosts"; has "B1 call $i batch" "$a" "BatchMode=yes"; done
hasnt "B1 no c4_matrix / s11_apply anywhere" "$(for i in 1 2 3 4; do argv_of $i; done)" "c4_matrix"
hasnt "B1 no s11_apply anywhere" "$(for i in 1 2 3 4; do argv_of $i; done)" "s11_apply"
G1ARG=$(lastarg 1); G3ARG=$(lastarg 4)
for w in "rm " "rm -" "kill" "sh /tmp" "timefenced" "tracelogger" "reboot" "slay" "sudo"; do hasnt "B1 guest commands contain no '$w'" "$G1ARG$G3ARG" "$w"; done
has "B1 G1 uses openssl check" "$G1ARG" "command -v openssl"; has "B1 G3 uses openssl dgst" "$G3ARG" "openssl dgst -sha256 /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh"
hasnt "B1 no cksum fallback in G3" "$G3ARG" "cksum"; hasnt "B1 no sha256sum on guest" "$G1ARG$G3ARG" "sha256sum"
has "B1 mkdir without -p" "$G1ARG" "mkdir /tmp/tf-blocker ||"; hasnt "B1 no mkdir -p" "$G1ARG" "mkdir -p"
has "B1 log: alias" "$(cat "$T/evd/deploy.txt")" "alias tf-qnx"; has "B1 log: source hash" "$(cat "$T/evd/deploy.txt")" "$TP2_SHA  timer_probe2"; has "B1 log: destination" "$(cat "$T/evd/deploy.txt")" "/tmp/tf-blocker/probe_remote.sh"
has "B1 log: xp1 evidence digest" "$(cat "$T/evd/deploy.txt")" "xp1_evidence_sha256sums="
eq "B1 SHA256SUMS verifies" "$(cd "$T/evd" && sha256sum -c SHA256SUMS >/dev/null 2>&1 && echo ok)" ok
PLAN_EXEC=$(sed '/^xp1_evidence_sha256sums=/,$d' "$T/evd/deploy.txt" | sed '$d')
eq "B2 dry-run plan == execute plan (byte-identical)" "$PLAN_EXEC" "$PLAN_DRY"
G1PLAN=$(printf '%s\n' "$OUT" | sed -n '/<G1> = guest precheck/,/^  2\. /p' | grep '^       | ' | sed 's/^       | //')
eq "B2 G1 command printed in the plan == command sent" "$G1PLAN" "$G1ARG"
G3PLAN=$(printf '%s\n' "$OUT" | sed -n '/<G3> = chmod/,/^  4\. /p' | grep '^       | ' | sed 's/^       | //')
eq "B2 G3 command printed in the plan == command sent" "$G3PLAN" "$G3ARG"

# ============ C. gates and refusals (no ssh/scp call may happen)
reset; dep --execute --build-dir "$T/build" --xp1-evidence "$GOOD" --evidence-dir "$T/evd"; eq "C1 execute without AR1_APPROVED" "$RC" 30; eq "C1 no calls" "$(ncalls)" 0; [ -e "$T/evd" ] && bad "C1 evidence dir must not be created" || ok
reset; dep_env AR1_APPROVED=wrong "${EXEC[@]}"; eq "C2 wrong approval value" "$RC" 30
reset; dep_env AR1_APPROVED=AR-1 --execute --build-dir "$T/build" --evidence-dir "$T/evd"; eq "C3 execute without xp1 evidence" "$RC" 13; eq "C3 no calls" "$(ncalls)" 0
reset; dep_env AR1_APPROVED=AR-1 --execute --build-dir "$T/build" --xp1-evidence "$GOOD"; eq "C4 execute without evidence dir" "$RC" 31
reset; mkdir "$T/evd"; dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"; eq "C5 existing evidence dir refused" "$RC" 31; eq "C5 no calls" "$(ncalls)" 0
reset; dep --dry-run --execute --build-dir "$T/build"; eq "C6 both modes" "$RC" 9
reset; dep --bogus; eq "C7 unknown option" "$RC" 9
reset; dep --dry-run; eq "C8 missing --build-dir" "$RC" 9
reset; dep --dry-run --build-dir "$T/build" --probe-remote-dir /tmp; eq "C9 --probe-remote-dir does not exist" "$RC" 9

# ============ D. environment overrides are rejected in BOTH modes; target cannot be redirected
for e in AR1_SHA_TIMER_PROBE2=abc AR1_SHA_PROBE_REMOTE=abc AR1_PROBE_REMOTE_DIR=/tmp TF_GUEST=evil-host AR1_ANYTHING=1; do
  reset; dep_env "$e" --dry-run --build-dir "$T/build"; eq "D $e dry-run refused" "$RC" 12; has "D $e names the variable" "$OUT" "${e%%=*}"
  reset; dep_env "$e" AR1_APPROVED=AR-1 "${EXEC[@]}" 2>/dev/null; RC=0; OUT=$(cd "$T" && env AR1_APPROVED=AR-1 "$e" "$D2" "${EXEC[@]}" 2>&1) || RC=$?
  eq "D $e execute refused" "$RC" 12; eq "D $e no calls" "$(ncalls)" 0
done
# the SHIPPED script (no substitution) refuses the same variables before touching anything
for e in AR1_SHA_TIMER_PROBE2=abc AR1_SHA_PROBE_REMOTE=abc AR1_PROBE_REMOTE_DIR=/tmp TF_GUEST=evil-host; do
  RC=0; OUT=$(env "$e" bash "$DEP" --dry-run --build-dir /nonexistent 2>&1) || RC=$?; eq "D shipped script refuses $e" "$RC" 12
done
reset; RC=0; OUT=$(cd "$T" && env PATH="$T/decoy:$PATH" "$D2" "${EXEC[@]}" 2>&1) || RC=$?
printf '#!/bin/sh\necho decoy >> "$FAKE_T/decoy_used"\nexit 0\n' > "$T/decoy/ssh"; cp "$T/decoy/ssh" "$T/decoy/scp"; cp "$T/decoy/ssh" "$T/decoy/timeout"; chmod +x "$T/decoy/"*
reset; RC=0; OUT=$(cd "$T" && env AR1_APPROVED=AR-1 PATH="$T/decoy:$PATH" "$D2" "${EXEC[@]}" 2>&1) || RC=$?
eq "D PATH decoy ssh/scp/timeout never used (absolute pins)" "$(ls "$T/decoy_used" 2>/dev/null | wc -l)" 0; eq "D rc with decoy PATH still 0" "$RC" 0

# pinned identity files / binaries
reset; cp "$T/keys/ssh_config" "$T/keys/ssh_config.bak"; echo "  ProxyCommand evil" >> "$T/keys/ssh_config"
dep --dry-run --build-dir "$T/build"; eq "D ssh_config changed -> refused" "$RC" 15; has "D message" "$OUT" "ssh config sha256 differs"; cp "$T/keys/ssh_config.bak" "$T/keys/ssh_config"
cp "$T/keys/known_hosts" "$T/keys/known_hosts.bak"; echo "[10.0.0.9]:22 ssh-ed25519 AAAAOTHER" >> "$T/keys/known_hosts"
dep --dry-run --build-dir "$T/build"; eq "D known_hosts changed -> refused" "$RC" 15; cp "$T/keys/known_hosts.bak" "$T/keys/known_hosts"
mv "$T/keys/known_hosts" "$T/keys/kh.moved"; dep --dry-run --build-dir "$T/build"; eq "D known_hosts missing -> refused" "$RC" 15; mv "$T/keys/kh.moved" "$T/keys/known_hosts"
mv "$T/bin/ssh" "$T/bin/ssh.moved"; dep --dry-run --build-dir "$T/build"; eq "D pinned ssh missing -> refused" "$RC" 15; mv "$T/bin/ssh.moved" "$T/bin/ssh"
reset; dep --dry-run --build-dir "$T/build"; eq "D restored fixtures pass again" "$RC" 0

# ============ E. wrong hashes / wrong sources
reset; cp "$T/build/timer_probe2" "$T/build/tp2.bak"; echo x >> "$T/build/timer_probe2"; dep --dry-run --build-dir "$T/build"; eq "E1 wrong timer_probe2 hash (dry-run)" "$RC" 9; has "E1 message" "$OUT" "HASH MISMATCH timer_probe2"
dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"; eq "E1 wrong timer_probe2 hash (execute)" "$RC" 9; eq "E1 no calls" "$(ncalls)" 0; cp "$T/build/tp2.bak" "$T/build/timer_probe2"
cp "$T/dep/scripts/target/probe_remote.sh" "$T/pr.bak"; echo "# x" >> "$T/dep/scripts/target/probe_remote.sh"; dep --dry-run --build-dir "$T/build"; eq "E2 wrong probe_remote hash" "$RC" 9; has "E2 message" "$OUT" "HASH MISMATCH probe_remote.sh"; cp "$T/pr.bak" "$T/dep/scripts/target/probe_remote.sh"
reset; dep --dry-run --build-dir "$T/nonexistent"; eq "E3 missing build dir" "$RC" 9

# ============ F. XP-1 evidence acceptance
for m in noend rc255 noopenssl nochmod nolsA nowc nohashfmt exists otherpins othertarget nohost old tamper; do
  reset; mkxp "$T/xp_$m" "$m"; dep_env AR1_APPROVED=AR-1 --execute --build-dir "$T/build" --xp1-evidence "$T/xp_$m" --evidence-dir "$T/evd"
  eq "F xp1 evidence '$m' refused" "$RC" 13; eq "F '$m' no calls" "$(ncalls)" 0
done
reset; dep --dry-run --build-dir "$T/build" --xp1-evidence "$T/xp_noend"; eq "F dry-run also verifies supplied XP-1 evidence" "$RC" 13
reset; rm -f "$T/xp_good/xp1_rc.txt"; dep --dry-run --build-dir "$T/build" --xp1-evidence "$T/xp_good"; eq "F missing xp1_rc.txt" "$RC" 13; echo "ssh_rc=0" > "$T/xp_good/xp1_rc.txt"

# ============ G. guest-side refusals and failures
reset; FAKE_NO_OPENSSL=1 dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"; export FAKE_NO_OPENSSL=1; reset; export FAKE_NO_OPENSSL=1; dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"
eq "G1 guest without openssl stops (no downgrade)" "$RC" 14; has "G1 marker" "$OUT" "AR1_NO_OPENSSL"; eq "G1 only the precheck ran (1 call, no scp)" "$(ncalls)" 1; eq "G1 nothing on the guest" "$(ls -A "$T/guest" | wc -l)" 0
reset; echo old > "$T/guest/timer_probe2"; dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"
eq "G2 existing destination file refused" "$RC" 14; eq "G2 no scp" "$(ncalls)" 1; eq "G2 existing file untouched" "$(cat "$T/guest/timer_probe2")" old
reset; echo mine > "$T/guest/unrelated.txt"; dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"; eq "G3 unrelated file in directory => refuse" "$RC" 14; eq "G3 unrelated file kept" "$(cat "$T/guest/unrelated.txt")" mine
reset; export FAKE_UNAME="QNX other-host 8.0.0 x"; dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"; eq "G4 uname differs from XP-1" "$RC" 14; eq "G4 no scp" "$(ncalls)" 1; has "G4 message" "$OUT" "uname differs"
reset; export FAKE_BOOT="Dec 11 01:00:00 UTC 2026"; dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"; eq "G5 BootTime differs from XP-1" "$RC" 14; eq "G5 no scp" "$(ncalls)" 1; has "G5 message" "$OUT" "BootTime differs"
reset; export FAKE_DIR_SYMLINK=1; dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"; eq "G6 symlink refused" "$RC" 14
reset; export FAKE_SCP_FAIL_ON=probe_remote.sh; dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"
eq "G7 partial copy rc" "$RC" 1; has "G7 says files stay" "$OUT" "left in place"; eq "G7 first file kept on guest (never deleted)" "$(ls -A "$T/guest" | tr '\n' ' ')" "timer_probe2 "
eq "G7 stopped after the failed scp (no step 3)" "$(ncalls)" 3; notok "G7 DEPLOY OK absent" "$OUT"
reset; export FAKE_SCP_FAIL_ON=timer_probe2; dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"; eq "G8 first scp fails" "$RC" 1; eq "G8 second scp not attempted" "$(ncalls)" 2
reset; export FAKE_BAD_HASH=probe_remote.sh; dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"; eq "G9 guest hash mismatch fails" "$RC" 1; has "G9 names file" "$OUT" "GUEST SHA MISMATCH: probe_remote.sh"; notok "G9 no DEPLOY OK" "$OUT"
reset; export FAKE_BAD_HASH=timer_probe2; dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"; eq "G10 guest hash mismatch timer_probe2" "$RC" 1; has "G10 names file" "$OUT" "GUEST SHA MISMATCH: timer_probe2"
reset; export FAKE_EXTRA=1; dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"; eq "G11 unexpected extra file fails" "$RC" 1; has "G11 message" "$OUT" "UNEXPECTED DIRECTORY CONTENT"
reset; export FAKE_G3_RC=5; dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"; eq "G12 step 3 ssh failure" "$RC" 1; notok "G12 no DEPLOY OK" "$OUT"
reset; dep_env AR1_APPROVED=AR-1 "${EXEC[@]}"; eq "G13 a second run after success is refused (dir not empty)" "$RC" 0
RC=0; OUT=$(cd "$T" && env AR1_APPROVED=AR-1 "$D2" --execute --build-dir "$T/build" --xp1-evidence "$GOOD" --evidence-dir "$T/evd2" 2>&1) || RC=$?; eq "G13 rerun refused" "$RC" 14; rm -rf "$T/evd2"

# ============ H. XP-1 runner (fake ssh)
xpr() { RC=0; OUT=$(cd "$T" && env "$@" 2>&1) || RC=$?; }
reset; xpr "$X2" --dry-run; eq "H1 xp1 dry-run rc" $RC 0; eq "H1 no call" "$(ncalls)" 0; has "H1 shows ## end rule" "$OUT" "last non-empty output line is '## end'"
has "H1 flag checks present" "$OUT" "ls -A OK"; has "H1 utility inventory has grep chmod ls openssl" "$OUT" "grep chmod ls openssl"; has "H1 openssl self-test present" "$OUT" "echo x | openssl dgst -sha256"
has "H1 tf-blocker EXISTS branch lists the directory" "$OUT" 'ls -la /tmp/tf-blocker'; hasnt "H1 no ls -ld claim for files inside the dir" "$OUT" "ls -ld /dev/timefence /tmp/tf-blocker"
for w in "rm " "kill" "slay" "mkdir" "touch /" "chmod 7" "cp " "reboot" "timefenced &" "tracelogger -" "mount" "sudo"; do
  RC=0; body=$(printf '%s\n' "$OUT" | sed -n '/^<REMOTE> (verbatim):/,/^success = /p' | grep '^  | ' | grep -v 'for c in id uname'); hasnt "H1 remote script has no '$w'" "$body" "$w"
done
reset; xpr "$X2" --execute --evidence-dir "$T/xpe"; eq "H2 xp1 execute without approval" $RC 30; eq "H2 no call" "$(ncalls)" 0
reset; xpr XP1_APPROVED=XP-1 AR1_APPROVED=AR-1 "$X2" --execute --evidence-dir "$T/xpe"; eq "H3 xp1 refuses AR1_* variable" $RC 12
reset; xpr XP1_FOO=1 "$X2" --dry-run; eq "H3b xp1 refuses XP1_* override" $RC 12
reset; xp_body > "$T/xpout.txt"; export FAKE_XP1_OUT="$T/xpout.txt"; xpr XP1_APPROVED=XP-1 "$X2" --execute --evidence-dir "$T/xpe"
eq "H4 xp1 success rc" $RC 0; has "H4 success text" "$OUT" "XP-1 SUCCESS"; eq "H4 one ssh call" "$(ncalls)" 1; eq "H4 first arg is ssh" "$(argv_of 1 | head -1)" ssh
a=$(argv_of 1 | tr '\n' ' '); has "H4 pinned HostName" "$a" "HostName=127.0.0.1"; has "H4 pinned Port" "$a" "Port=2222"; has "H4 no pty" "$a" " -T "
eq "H4 evidence files" "$(ls "$T/xpe" | tr '\n' ' ')" "SHA256SUMS xp1_host.txt xp1_output.txt xp1_rc.txt xp1_stderr.txt "; eq "H4 rc file" "$(cat "$T/xpe/xp1_rc.txt")" "ssh_rc=0"
eq "H4 evidence verifies" "$(cd "$T/xpe" && sha256sum -c SHA256SUMS >/dev/null 2>&1 && echo ok)" ok
has "H4 host record has target" "$(cat "$T/xpe/xp1_host.txt")" "target=tf-qnx 127.0.0.1:2222 root"; has "H4 host record has ssh_version line" "$(cat "$T/xpe/xp1_host.txt")" "ssh_version="
# integration: the evidence written by the runner is accepted by the AR-1-min dry-run
reset; dep --dry-run --build-dir "$T/build" --xp1-evidence "$T/xpe"; eq "H5 runner evidence accepted by deploy verification" "$RC" 0; has "H5 verified" "$OUT" "XP-1 evidence: VERIFIED"
reset; head -n -1 "$T/xpout.txt" > "$T/xpout_noend.txt"; export FAKE_XP1_OUT="$T/xpout_noend.txt"; xpr XP1_APPROVED=XP-1 "$X2" --execute --evidence-dir "$T/xpe2"
eq "H6 rc 0 but no '## end' is INCOMPLETE" $RC 1; has "H6 text" "$OUT" "XP-1 INCOMPLETE"; hasnt "H6 not success" "$OUT" "XP-1 SUCCESS"
reset; export FAKE_XP1_OUT="$T/xpout.txt" FAKE_XP1_RC=255; xpr XP1_APPROVED=XP-1 "$X2" --execute --evidence-dir "$T/xpe3"; eq "H7 ssh rc 255 with full output is INCOMPLETE" $RC 1; eq "H7 rc recorded" "$(cat "$T/xpe3/xp1_rc.txt")" "ssh_rc=255"; hasnt "H7 not success" "$OUT" "XP-1 SUCCESS"
reset; export FAKE_XP1_OUT="$T/xpout.txt"; mkdir "$T/xpe4"; xpr XP1_APPROVED=XP-1 "$X2" --execute --evidence-dir "$T/xpe4"; eq "H8 existing evidence dir refused" $RC 31; eq "H8 no call" "$(ncalls)" 0
reset; dep_env AR1_APPROVED=AR-1 --execute --build-dir "$T/build" --xp1-evidence "$T/xpe2" --evidence-dir "$T/evd9"; eq "H9 deploy refuses the INCOMPLETE xp1 evidence" "$RC" 13

# ============ I. production pins (host-only, no connection): the SHIPPED script against the real local files
REALB=/c/tf-qnx/build/blocker_prepared
if [ -f "$REALB/timer_probe2" ] && [ -f "/c/tf-qnx/keys/ssh_config" ] && [ -x /usr/bin/ssh ] && ! grep -q '__PIN_SHA_PR_TO_BE_FILLED__' "$DEP"; then
  RC=0; OUT=$(bash "$DEP" --dry-run --build-dir "$REALB" 2>&1) || RC=$?
  eq "I1 shipped dry-run against the real local files (no ssh call)" "$RC" 0; has "I1 pinned identity shown" "$OUT" "alias tf-qnx -> 127.0.0.1:2222 user root"
  has "I1 real timer_probe2 hash" "$OUT" "64c8eec2f95780cc8008c50b9568df8dbb7d00877b41dc39a783dee08c3f8b74  timer_probe2"
  has "I1 real probe_remote hash is the v2 wrapper" "$OUT" "$(sha "$WRAP")  probe_remote.sh"
else skip "I1 production-pin dry-run (real local files, unfilled pin, or non-Git-Bash environment)"; fi
eq "I2 shipped PIN_SHA_PR equals the sha256 of the shipped v2 wrapper" "$(sed -n 's/^PIN_SHA_PR=//p' "$DEP")" "$(sha "$WRAP")"

echo "DEPLOY_V2_TESTS checks=$checks failed=$failed skipped=$skipped"
[ "$failed" -eq 0 ]
