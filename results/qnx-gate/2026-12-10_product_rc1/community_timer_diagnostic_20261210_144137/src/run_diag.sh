#!/bin/bash
# Host-side driver for ONE timer_diag run on the guest (Git Bash). TimeFence-free; starts no daemon.
# usage: run_diag.sh <canary|full> <idle|busy> <label> <limit_s> <dest_dir>
# Independent host timeout = limit + 60 s. Collects the guest files, prints a verdict and exits non-zero on ANY anomaly:
#   ssh failure/timeout, probe exit != 0, watchdog fired, cleanup failure, TimeFence process seen, missing summary lines.
# Never retries. Never reboots or resets anything.
set -u
profile=$1; mode=$2; label=$3; limit=$4; dest=$5
SSHC="C:/tf-qnx/keys/ssh_config"
GOUT="/tmp/timefence-diag/out/$label"
mkdir -p "$dest/$label" || exit 9
start=$(date -u +%Y-%m-%dT%H:%M:%SZ)
timeout $((limit + 60)) ssh -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx "sh /tmp/timefence-diag/diag_remote.sh $mode $profile $label $limit $GOUT" > "$dest/$label/ssh_stdout.txt" 2>&1
sshrc=$?
end=$(date -u +%Y-%m-%dT%H:%M:%SZ)
echo "host_start_utc=$start host_end_utc=$end ssh_rc=$sshrc" > "$dest/$label/host_driver.txt"
( cd "$dest/$label" && timeout 90 scp -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "tf-qnx:$GOUT/*" . > scp_stdout.txt 2>&1 )
scprc=$?
echo "scp_rc=$scprc" >> "$dest/$label/host_driver.txt"
st="$dest/$label/$label.status"
verdict=OK
[ $sshrc -eq 0 ] || verdict="ANOMALY(ssh_rc=$sshrc)"
[ $scprc -eq 0 ] || verdict="ANOMALY(scp_rc=$scprc)"
if [ -f "$st" ]; then
  grep -q '^exit_code=0$' "$st" || verdict="ANOMALY(probe exit: $(head -1 "$st"))"
  grep -Eq 'WATCHDOG_FIRED|CLEANUP_FAIL|TIMEFENCE_PROCESS' "$st" && verdict="ANOMALY($(grep -E 'WATCHDOG|CLEANUP|TIMEFENCE' "$st" | tr '\n' ' '))"
else
  verdict="ANOMALY(no status file)"
fi
raw="$dest/$label/$label.raw.txt"
if [ -f "$raw" ]; then
  nd=$(grep -c '^D ' "$raw"); ns=$(grep -c '^S ' "$raw"); miss=$(grep -c ' MISSED$' "$raw")
  echo "summary_lines=$nd sample_lines=$ns missed_samples=$miss" >> "$dest/$label/host_driver.txt"
  [ "$miss" -eq 0 ] || verdict="ANOMALY(missed_samples=$miss)"
else
  verdict="ANOMALY(no raw file)"
fi
echo "verdict=$verdict" >> "$dest/$label/host_driver.txt"
cat "$dest/$label/host_driver.txt"
[ "$verdict" = OK ] || exit 1
exit 0
