#!/bin/bash
# PREPARED, NOT EXECUTED.  XP-1: ONE read-only ssh session that records the guest environment (see packets/XP1_APPROVAL_PACKET.md).
#
# usage: xp1_run.sh [--dry-run | --execute] [--evidence-dir NEWDIR]
#   --dry-run (default): verifies the pinned host files and prints the exact ssh command and the remote script; calls nothing.
#   --execute          : needs XP1_APPROVED=XP-1 (set only after the owner approved XP-1 as a separate step) and
#                        --evidence-dir (must not exist; written: xp1_output.txt xp1_stderr.txt xp1_rc.txt xp1_host.txt SHA256SUMS).
# SUCCESS means: ssh_rc=0 AND the last non-empty line of xp1_output.txt is "## end".  Anything else is reported XP-1 INCOMPLETE.
# The remote script only reads: no file is created, modified or removed, no process is started other than the commands
# themselves, no device is opened, nothing is run from /tmp/tf-blocker.  The guest-side effects are those of the ssh login.
# The target identity is pinned exactly as in deploy_ar1_min_v2.sh (same values; a test compares the two blocks).
# Exit codes: 0 success; 1 ssh failed or the output is incomplete; 9 usage; 12 forbidden environment; 15 pinned identity check
#   failed; 30 no approval variable; 31 evidence directory problem.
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
PIN_XP1_TIMEOUT_S=90
# ===== END PINNED CONSTANTS =====

usage() { echo "usage: xp1_run.sh [--dry-run | --execute] [--evidence-dir NEWDIR]" >&2; exit 9; }

bad_env=""
for v in $(compgen -e); do
  case "$v" in XP1_APPROVED) ;; XP1_*|AR1_*|TF_GUEST) bad_env="$bad_env $v" ;; esac
done
if [ -n "$bad_env" ]; then echo "REFUSED: forbidden environment variable(s):$bad_env" >&2; exit 12; fi

mode=dry; seen_dry=0; seen_exec=0; ev=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) seen_dry=1 ;;
    --execute) seen_exec=1 ;;
    --evidence-dir) [ $# -ge 2 ] || usage; ev=$2; shift ;;
    *) usage ;;
  esac
  shift
done
[ $seen_dry -eq 1 ] && [ $seen_exec -eq 1 ] && { echo "--dry-run and --execute are mutually exclusive" >&2; exit 9; }
[ $seen_exec -eq 1 ] && mode=exec

for b in "$PIN_SSH" "$PIN_TIMEOUT"; do [ -x "$b" ] || { echo "REFUSED: pinned executable $b is missing or not executable" >&2; exit 15; }; done
shaof() { sha256sum < "$1" | awk '{print $1}'; }
[ -f "$PIN_SSHC" ] && [ "$(shaof "$PIN_SSHC")" = "$PIN_SSHC_SHA256" ] || { echo "REFUSED: ssh config missing or its sha256 differs from the pin" >&2; exit 15; }
[ -f "$PIN_KNOWN_HOSTS" ] && [ "$(shaof "$PIN_KNOWN_HOSTS")" = "$PIN_KNOWN_HOSTS_SHA256" ] || { echo "REFUSED: known_hosts missing or its sha256 differs from the pin" >&2; exit 15; }
[ "$(grep -c . "$PIN_KNOWN_HOSTS")" = 1 ] || { echo "REFUSED: known_hosts must hold exactly one entry" >&2; exit 15; }

SSH_OPTS=(-F "$PIN_SSHC" -o "HostName=$PIN_HOST" -o "Port=$PIN_PORT" -o "User=$PIN_USER" -o IdentitiesOnly=yes
          -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$PIN_KNOWN_HOSTS" -o BatchMode=yes
          -o ConnectTimeout=15 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 -T)

# The remote script: read-only.  No single quote appears in it (it is passed as ONE argument, never through a host shell).
REMOTE=$(cat <<'EOF'
echo "## uname"; uname -a
echo "## id"; id
echo "## date"; date
echo "## pidin info"; pidin info
echo "## pidin"; pidin
echo "## pidin ar"; pidin ar
echo "## syspage qtime"; pidin syspage=qtime 2>&1
echo "## syspage cpuinfo"; pidin syspage=cpuinfo 2>&1
echo "## dev/timefence"; if [ -e /dev/timefence ]; then echo "dev/timefence PRESENT"; ls -ld /dev/timefence 2>&1; else echo "dev/timefence ABSENT"; fi
echo "## tf-blocker"; if [ -L /tmp/tf-blocker ]; then echo "tf-blocker SYMLINK"; ls -ld /tmp/tf-blocker 2>&1; elif [ -e /tmp/tf-blocker ]; then echo "tf-blocker EXISTS"; ls -la /tmp/tf-blocker 2>&1; else echo "tf-blocker ABSENT"; fi
echo "## ls /tmp"; ls -la /tmp 2>&1
echo "## df"; df -h /tmp /dev/shmem 2>&1
echo "## proc/boot"; ls -l /proc/boot 2>&1
echo "## utilities"; for c in id uname date cksum sha256sum wc head sed awk cat cp rm mkdir touch sleep tr on pidin sh ksh grep chmod ls openssl; do command -v $c >/dev/null 2>&1 && echo "present $c" || echo "MISSING $c"; done
echo "## openssl self-test"; echo x | openssl dgst -sha256 2>&1
echo "## flag checks"; ls -A /tmp > /dev/null 2>&1 && echo "ls -A OK" || echo "ls -A UNSUPPORTED"; [ "$(echo x | wc -l | tr -d " ")" = 1 ] && echo "wc -l OK" || echo "wc -l UNEXPECTED"
echo "## tracelogger"; ls -l /system/bin/tracelogger /system/lib/libtracelog.so.1 /bin/tracelogger /usr/sbin/tracelogger /proc/boot/tracelogger 2>&1
echo "## end"
EOF
)
q() { printf '%q ' "$@"; }

plan() {
  echo "XP-1 plan: ONE read-only ssh session; target (pinned): $PIN_ALIAS -> $PIN_HOST:$PIN_PORT user $PIN_USER"
  echo "ssh config $PIN_SSHC sha256 $PIN_SSHC_SHA256; known_hosts $PIN_KNOWN_HOSTS sha256 $PIN_KNOWN_HOSTS_SHA256"
  echo "command: $(q "$PIN_TIMEOUT" "$PIN_XP1_TIMEOUT_S" "$PIN_SSH" "${SSH_OPTS[@]}" "$PIN_ALIAS" "<REMOTE>") < /dev/null"
  echo "<REMOTE> (verbatim):"; printf '%s\n' "$REMOTE" | sed 's/^/  | /'
  echo "success = ssh_rc 0 AND last non-empty output line is '## end'"
}

if [ "$mode" = dry ]; then
  plan
  echo "DRY RUN COMPLETE: nothing executed; ssh was NOT called."
  exit 0
fi

[ "${XP1_APPROVED:-}" = "XP-1" ] || { echo "REFUSED: --execute needs XP1_APPROVED=XP-1 (set only after explicit owner approval of XP-1)" >&2; exit 30; }
[ -n "$ev" ] || { echo "REFUSED: --execute needs --evidence-dir (a new directory)" >&2; exit 31; }
[ ! -e "$ev" ] || { echo "REFUSED: evidence directory $ev already exists (never overwritten)" >&2; exit 31; }
[ -d "$(dirname "$ev")" ] || { echo "REFUSED: parent of $ev does not exist" >&2; exit 31; }
mkdir "$ev" || exit 31

{ echo "start_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "target=$PIN_ALIAS $PIN_HOST:$PIN_PORT $PIN_USER"
  echo "ssh_path=$PIN_SSH"; echo "ssh_version=$("$PIN_SSH" -V 2>&1)"; echo "timeout_path=$PIN_TIMEOUT"
  echo "ssh_config_sha256=$PIN_SSHC_SHA256"; echo "known_hosts_sha256=$PIN_KNOWN_HOSTS_SHA256"
  echo "remote_script_sha256=$(printf '%s\n' "$REMOTE" | sha256sum | awk '{print $1}')"; } > "$ev/xp1_host.txt"
"$PIN_TIMEOUT" "$PIN_XP1_TIMEOUT_S" "$PIN_SSH" "${SSH_OPTS[@]}" "$PIN_ALIAS" "$REMOTE" < /dev/null > "$ev/xp1_output.txt" 2> "$ev/xp1_stderr.txt"
rc=$?
echo "ssh_rc=$rc" > "$ev/xp1_rc.txt"
echo "end_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$ev/xp1_host.txt"
( cd "$ev" && sha256sum xp1_output.txt xp1_stderr.txt xp1_rc.txt xp1_host.txt > SHA256SUMS )
last=$(tr -d '\r' < "$ev/xp1_output.txt" | grep -v '^[[:space:]]*$' | tail -1)
cat "$ev/xp1_rc.txt"
if [ $rc -eq 0 ] && [ "$last" = "## end" ]; then echo "XP-1 SUCCESS: ssh_rc=0 and final line '## end'"; exit 0; fi
echo "XP-1 INCOMPLETE: ssh_rc=$rc, last line '$last' (success needs ssh_rc=0 AND '## end'); nothing retried"
exit 1
