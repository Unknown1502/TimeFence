#!/bin/bash
# PREPARED, NOT EXECUTED.  AR-3 R1 runner: ONE run of timer_probe2 --probe mono --load idle (the idle control / smoke test).
# It is deliberately R1-ONLY: the tool, limit and arguments are constants below; there is no way to pass --load spin or another
# probe (R2, R3, R4 need their own reviewed runner and their own approval).  R1 does NOT discriminate between hypotheses: it is a
# control and a first-use smoke test of the deployed files (loader, `on`, `pidin ar` layout, watchdog start).
#
# usage: ar3_r1_run.sh [--dry-run | --execute] --deploy-evidence DIR --label p2a_mono_idle_YYYYMMDD_HHMMSS --dest-dir NEWDIR
#   --dry-run (default): verifies the pinned host files and the AR-1-min evidence, prints the exact plan and commands; calls nothing.
#   --execute          : additionally needs AR3_R1_APPROVED=AR-3-R1 (set only after the owner approved R1 as a separate step)
#                        and a --dest-dir that does not exist.
# Target identity is pinned exactly as in deploy_ar1_min_v2.sh (same values; a test compares the blocks).  Forbidden environment:
# any AR1_*, AR3_* (except AR3_R1_APPROVED), XP1_*, TF_GUEST.
#
# Steps (ssh/scp with the pinned identity and explicit HostName/Port/User/StrictHostKeyChecking/UserKnownHostsFile):
#   P1 guest precheck (read-only): openssl present; uname and BootTime equal the AR-1-min record; /tmp/tf-blocker is a real directory
#      holding exactly timer_probe2 and probe_remote.sh (an `out` directory may exist) whose openssl sha256 equal the pins;
#      out/<label> does not exist.  Any difference stops before the wrapper is started.
#   P2 ssh: sh /tmp/tf-blocker/probe_remote.sh timer_probe2 <label> 120 /tmp/tf-blocker/out/<label> --probe mono --load idle
#      (host timeout limit+60 = 180 s; the wrapper's own watchdog fires at 130 s; the tool's alarm is 120 s).
#   P3 scp collects /tmp/tf-blocker/out/<label>/* into <dest-dir>; SHA256SUMS of the collected files is written.
#   Verdict OK only if: ssh rc 0, scp rc 0, the status file's first line is exactly exit_code=0, it holds no WATCHDOG_* /
#   CLEANUP_FAIL* / TIMEFENCE_PROCESS* / STALE_PROBE* / PROCESS_LISTING_UNUSABLE line, the raw output ends with "# EXIT_STATUS=0",
#   has >=1 summary ("D ") line and no MISSED sample.  First anomaly => verdict ANOMALY, exit 1; nothing is retried.
# Failure behaviour: the script never deletes anything (guest or host), never reboots, never starts anything but the wrapper.
# Exit codes: 0 verdict OK; 1 anomaly / step failed; 9 usage; 12 forbidden environment; 13 AR-1-min evidence not acceptable;
#   14 guest precheck refused; 15 pinned identity check failed; 30 no approval variable; 31 dest-dir problem.
set -u

# ===== BEGIN PINNED CONSTANTS (reviewed values; the only block a test may substitute) =====
PIN_SSH=/usr/bin/ssh
PIN_SCP=/usr/bin/scp
PIN_TIMEOUT=/usr/bin/timeout
PIN_SSHC=C:/tf-qnx/keys/ssh_config
PIN_SSHC_SHA256=fa89bf7aeca0a3e5abad4d8349ea3456e4b2a05ede0e896c1eed290679e84959
PIN_KNOWN_HOSTS=C:/tf-qnx/keys/known_hosts
PIN_KNOWN_HOSTS_SHA256=7ab4afbcca3db0057f7b178b4154adca60f178198e26da79db73a3bd2000a1c9
PIN_ALIAS=tf-qnx
PIN_HOST=127.0.0.1
PIN_PORT=2222
PIN_USER=root
PIN_GDIR=/tmp/tf-blocker
PIN_SHA_TP2=64c8eec2f95780cc8008c50b9568df8dbb7d00877b41dc39a783dee08c3f8b74
PIN_SHA_PR=0c21d874df8bccf752fd141a8ae2ff5623c7ef4017bf3898939d96d627397b64
PIN_R1_LIMIT=120
PIN_DEPLOY_MAX_AGE_S=86400
# ===== END PINNED CONSTANTS =====
R1_TOOL=timer_probe2
R1_ARGS="--probe mono --load idle"
R1_LABEL_RE='^p2a_mono_idle_[0-9]{8}_[0-9]{6}$'

usage() { echo "usage: ar3_r1_run.sh [--dry-run | --execute] --deploy-evidence DIR --label p2a_mono_idle_YYYYMMDD_HHMMSS --dest-dir NEWDIR" >&2; exit 9; }

bad_env=""
for v in $(compgen -e); do
  case "$v" in AR3_R1_APPROVED) ;; AR1_*|AR3_*|XP1_*|TF_GUEST) bad_env="$bad_env $v" ;; esac
done
if [ -n "$bad_env" ]; then echo "REFUSED: forbidden environment variable(s):$bad_env" >&2; exit 12; fi

mode=dry; seen_dry=0; seen_exec=0; dep=""; label=""; dest=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) seen_dry=1 ;;
    --execute) seen_exec=1 ;;
    --deploy-evidence) [ $# -ge 2 ] || usage; dep=$2; shift ;;
    --label)           [ $# -ge 2 ] || usage; label=$2; shift ;;
    --dest-dir)        [ $# -ge 2 ] || usage; dest=$2; shift ;;
    *) usage ;;
  esac
  shift
done
[ $seen_dry -eq 1 ] && [ $seen_exec -eq 1 ] && { echo "--dry-run and --execute are mutually exclusive" >&2; exit 9; }
[ $seen_exec -eq 1 ] && mode=exec
[ -n "$dep" ] && [ -n "$label" ] || usage
printf '%s\n' "$label" | grep -qE "$R1_LABEL_RE" || { echo "label must match $R1_LABEL_RE (unique, R1 only)" >&2; exit 9; }
[ ${#label} -le 47 ] || { echo "label too long" >&2; exit 9; }

# ---- pinned identity
for b in "$PIN_SSH" "$PIN_SCP" "$PIN_TIMEOUT"; do [ -x "$b" ] || { echo "REFUSED: pinned executable $b is missing or not executable" >&2; exit 15; }; done
shaof() { sha256sum < "$1" | awk '{print $1}'; }
[ -f "$PIN_SSHC" ] && [ "$(shaof "$PIN_SSHC")" = "$PIN_SSHC_SHA256" ] || { echo "REFUSED: ssh config missing or sha256 differs from the pin" >&2; exit 15; }
[ -f "$PIN_KNOWN_HOSTS" ] && [ "$(shaof "$PIN_KNOWN_HOSTS")" = "$PIN_KNOWN_HOSTS_SHA256" ] || { echo "REFUSED: known_hosts missing or sha256 differs from the pin" >&2; exit 15; }
[ "$(grep -c . "$PIN_KNOWN_HOSTS")" = 1 ] || { echo "REFUSED: known_hosts must hold exactly one entry" >&2; exit 15; }

# ---- AR-1-min evidence (written by deploy_ar1_min_v2.sh --execute)
d_uname=""; d_boot=""; dep_err=""
verify_deploy() {
  local d=$1 f="$1/deploy.txt" last endt now
  [ -f "$f" ] && [ -f "$d/SHA256SUMS" ] || { dep_err="deploy.txt or SHA256SUMS missing"; return 1; }
  ( cd "$d" && sha256sum -c SHA256SUMS >/dev/null 2>&1 ) || { dep_err="SHA256SUMS does not verify"; return 1; }
  last=$(tr -d '\r' < "$f" | grep -v '^[[:space:]]*$' | tail -1)
  [ "$last" = "DEPLOY OK" ] || { dep_err="last line of deploy.txt is not 'DEPLOY OK' (got '$last')"; return 1; }
  grep -qx "target (pinned, not configurable): alias $PIN_ALIAS -> $PIN_HOST:$PIN_PORT user $PIN_USER" <(tr -d '\r' < "$f") || { dep_err="deploy.txt target identity differs from the pin"; return 1; }
  grep -qF "  $PIN_SHA_TP2  timer_probe2 " <(tr -d '\r' < "$f") && grep -qF "  $PIN_SHA_PR  probe_remote.sh " <(tr -d '\r' < "$f") || { dep_err="deploy.txt source hashes differ from the pins"; return 1; }
  d_uname=$(tr -d '\r' < "$f" | sed -n 's/^AR1_UNAME=//p' | head -1); d_boot=$(tr -d '\r' < "$f" | sed -n 's/^AR1_BOOT=//p' | head -1)
  [ -n "$d_uname" ] && [ -n "$d_boot" ] || { dep_err="guest uname / BootTime not recorded in deploy.txt"; return 1; }
  endt=$(date -u -r "$f" +%s 2>/dev/null) || { dep_err="cannot read deploy.txt mtime"; return 1; }
  now=$(date -u +%s)
  [ $((now - endt)) -le "$PIN_DEPLOY_MAX_AGE_S" ] || { dep_err="deploy evidence older than ${PIN_DEPLOY_MAX_AGE_S}s"; return 1; }
  return 0
}
verify_deploy "$dep" || { echo "REFUSED: AR-1-min evidence not acceptable: $dep_err" >&2; exit 13; }

SSH_OPTS=(-F "$PIN_SSHC" -o "HostName=$PIN_HOST" -o "Port=$PIN_PORT" -o "User=$PIN_USER" -o IdentitiesOnly=yes
          -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$PIN_KNOWN_HOSTS" -o BatchMode=yes
          -o ConnectTimeout=15 -o ServerAliveInterval=5 -o ServerAliveCountMax=3)
G="$PIN_GDIR"; OUTD="$G/out/$label"
P1=$(cat <<EOF
command -v openssl >/dev/null 2>&1 || { echo R1_NO_OPENSSL; exit 14; }
echo "R1_UNAME=\$(uname -a)"
echo "R1_BOOT=\$(pidin info 2>&1 | sed -n 's/.*BootTime:\\(.*\\)\$/\\1/p' | head -1)"
if [ -L $G ] || [ ! -d $G ]; then echo R1_NO_REAL_DIR; exit 14; fi
if [ -e $OUTD ]; then echo R1_LABEL_EXISTS; exit 14; fi
echo R1_SHA_BEGIN
openssl dgst -sha256 $G/timer_probe2 $G/probe_remote.sh || echo R1_OPENSSL_FAILED
echo R1_SHA_END
echo R1_LS_BEGIN
ls -A $G
echo R1_LS_END
EOF
)
P2="sh $G/probe_remote.sh $R1_TOOL $label $PIN_R1_LIMIT $OUTD $R1_ARGS"
HT=$((PIN_R1_LIMIT + 60))
q() { printf '%q ' "$@"; }

plan() {
  echo "AR-3 R1 plan (idle control and smoke test; NOT a discriminating experiment)"
  echo "target (pinned, not configurable): alias $PIN_ALIAS -> $PIN_HOST:$PIN_PORT user $PIN_USER"
  echo "AR-1-min evidence: VERIFIED ($dep): DEPLOY OK; guest uname '$d_uname'; BootTime '$d_boot'"
  echo "label (unique): $label   guest output directory: $OUTD   host destination: ${dest:-<--dest-dir>}"
  echo "fixed R1 parameters: tool $R1_TOOL, limit ${PIN_R1_LIMIT} s, arguments: $R1_ARGS"
  echo "bounds: tool alarm ${PIN_R1_LIMIT} s; guest watchdog fires at $(( ((PIN_R1_LIMIT + 14) / 5) * 5 )) s (priority 55, verified-PID only); host ssh timeout ${HT} s; scp timeout 90 s"
  echo "  P1. $(q "$PIN_TIMEOUT" 60 "$PIN_SSH" "${SSH_OPTS[@]}" "$PIN_ALIAS" "<P1>")"
  printf '%s\n' "$P1" | sed 's/^/       | /'
  echo "  P2. $(q "$PIN_TIMEOUT" "$HT" "$PIN_SSH" "${SSH_OPTS[@]}" "$PIN_ALIAS" "<P2>")"
  echo "       | $P2"
  echo "  P3. (cd <dest-dir> && $(q "$PIN_TIMEOUT" 90 "$PIN_SCP" "${SSH_OPTS[@]}" "$PIN_ALIAS:$OUTD/*" .))"
  echo "guest files created: $OUTD/ (wrapper files <label>.identity/.scan/.procs_*/.raw/.stderr/.status/.pids/.probe_pid/.wd_ready/.watchdog_out and possibly .wd_procs/.watchdog_fired/.watchdog_note)"
  echo "no daemon, no governor, no tracer is started; no file outside $OUTD is created or changed on the guest."
  echo "cleanup (NOT run; owner decision): $(q "$PIN_SSH" "${SSH_OPTS[@]}" "$PIN_ALIAS" "rm -r $OUTD")"
}

if [ "$mode" = dry ]; then
  plan
  echo "DRY RUN COMPLETE: nothing executed; ssh and scp were NOT called."
  exit 0
fi

[ "${AR3_R1_APPROVED:-}" = "AR-3-R1" ] || { echo "REFUSED: --execute needs AR3_R1_APPROVED=AR-3-R1 (set only after explicit owner approval of R1)" >&2; exit 30; }
[ -n "$dest" ] || { echo "REFUSED: --execute needs --dest-dir (a new directory)" >&2; exit 31; }
[ ! -e "$dest" ] || { echo "REFUSED: $dest already exists (evidence is never overwritten)" >&2; exit 31; }
[ -d "$(dirname "$dest")" ] || { echo "REFUSED: parent of $dest does not exist" >&2; exit 31; }
mkdir "$dest" || exit 31
log() { echo "$@" | tee -a "$dest/host_driver.txt"; }
plan > "$dest/plan.txt"
anoms=""; anomaly() { anoms="$anoms${anoms:+; }$1"; }
finish() {
  if [ -z "$anoms" ]; then verdict=OK; else verdict="ANOMALY($anoms)"; fi
  log "verdict=$verdict"
  ( cd "$dest" && sha256sum -- * 2>/dev/null | grep -v ' SHA256SUMS$' > SHA256SUMS )
  [ "$verdict" = OK ] && exit 0
  exit 1
}

log "host_start_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ) label=$label"
o=$("$PIN_TIMEOUT" 60 "$PIN_SSH" "${SSH_OPTS[@]}" "$PIN_ALIAS" "$P1" 2>&1); rc=$?
printf '%s\n' "$o" > "$dest/p1_output.txt"; log "p1_rc=$rc"
o=$(printf '%s\n' "$o" | tr -d '\r')
if [ $rc -ne 0 ]; then anomaly "precheck rc=$rc"; finish; fi
[ "$(printf '%s\n' "$o" | sed -n 's/^R1_UNAME=//p')" = "$d_uname" ] || { anomaly "guest uname differs from the AR-1-min record"; finish; }
[ "$(printf '%s\n' "$o" | sed -n 's/^R1_BOOT=//p')" = "$d_boot" ] || { anomaly "guest BootTime differs from the AR-1-min record (rebooted?)"; finish; }
shab=$(printf '%s\n' "$o" | sed -n '/^R1_SHA_BEGIN$/,/^R1_SHA_END$/p' | grep -v '^R1_SHA_')
lsb=$(printf '%s\n' "$o" | sed -n '/^R1_LS_BEGIN$/,/^R1_LS_END$/p' | grep -v '^R1_LS_')
g1=$(printf '%s\n' "$shab" | grep -F "($G/timer_probe2)=" | sed -n 's/^.*= *\([0-9a-f]\{64\}\)$/\1/p')
g2=$(printf '%s\n' "$shab" | grep -F "($G/probe_remote.sh)=" | sed -n 's/^.*= *\([0-9a-f]\{64\}\)$/\1/p')
{ [ "$g1" = "$PIN_SHA_TP2" ] && [ "$g2" = "$PIN_SHA_PR" ]; } || { anomaly "guest file hashes differ from the pins"; finish; }
for n in $(printf '%s\n' "$lsb"); do case "$n" in timer_probe2|probe_remote.sh|out) ;; *) anomaly "unexpected file '$n' in $G"; finish ;; esac; done
printf '%s\n' "$lsb" | grep -qx timer_probe2 && printf '%s\n' "$lsb" | grep -qx probe_remote.sh || { anomaly "deployed files missing"; finish; }

"$PIN_TIMEOUT" "$HT" "$PIN_SSH" "${SSH_OPTS[@]}" "$PIN_ALIAS" "$P2" > "$dest/ssh_stdout.txt" 2>&1
sshrc=$?; log "ssh_rc=$sshrc"
( cd "$dest" && "$PIN_TIMEOUT" 90 "$PIN_SCP" "${SSH_OPTS[@]}" "$PIN_ALIAS:$OUTD/*" . > scp_stdout.txt 2>&1 )
scprc=$?; log "scp_rc=$scprc"
[ $sshrc -eq 0 ] || anomaly "ssh_rc=$sshrc"
[ $scprc -eq 0 ] || anomaly "scp_rc=$scprc"
st="$dest/$label.status"; raw="$dest/$label.raw.txt"
if [ -f "$st" ]; then
  [ "$(head -1 "$st" | tr -d '\r')" = "exit_code=0" ] || anomaly "status: $(head -1 "$st" | tr -d '\r')"
  if grep -Eq '^(WATCHDOG_|CLEANUP_FAIL|TIMEFENCE_PROCESS|STALE_PROBE|PROCESS_LISTING_UNUSABLE|DEV_TIMEFENCE|OUT_DIR_EXISTS)' "$st"; then anomaly "$(grep -E '^(WATCHDOG_|CLEANUP_FAIL|TIMEFENCE_PROCESS|STALE_PROBE|PROCESS_LISTING_UNUSABLE|DEV_TIMEFENCE|OUT_DIR_EXISTS)' "$st" | tr '\r\n' '  ')"; fi
else anomaly "no status file"; fi
if [ -f "$raw" ]; then
  nd=$(grep -c '^D ' "$raw"); ns=$(grep -c '^S ' "$raw"); miss=$(grep -c ' MISSED$' "$raw")
  log "summary_lines=$nd sample_lines=$ns missed_samples=$miss"
  grep -q '^# EXIT_STATUS=0' "$raw" || anomaly "no clean end marker in raw output"
  [ "$miss" -eq 0 ] || anomaly "missed_samples=$miss"
  [ "$nd" -gt 0 ] || anomaly "no summary lines"
else anomaly "no raw file"; fi
finish
