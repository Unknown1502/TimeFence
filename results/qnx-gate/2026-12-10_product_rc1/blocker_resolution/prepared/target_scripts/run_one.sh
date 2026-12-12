#!/bin/bash
# PREPARED, NOT EXECUTED.  Host-side driver (Git Bash) for ONE run of c4_matrix or timer_probe2 on a guest. TimeFence-free.
# usage: run_one.sh [--dry-run] <c4_matrix|timer_probe2> <label> <limit_s> <dest_dir> [tool arguments...]
#   --dry-run   prints the exact ssh/scp command lines and exits 0 without contacting anything
# Rules built in:
#   - the destination directory for the label must NOT exist (evidence is never overwritten, failed runs are kept)
#   - independent host timeout = limit + 60 s
#   - collects the guest files, writes a SHA256SUMS of what was collected, prints a verdict and exits non-zero on ANY anomaly:
#     ssh/scp failure, tool exit != 0, watchdog fired, cleanup failure, TimeFence process seen, missing end marker or summary lines
#   - never retries, never reboots or resets anything; an anomaly is a result, not a reason to run again
# The guest alias and key file come from C:/tf-qnx/keys/ssh_config (alias tf-qnx).  Override the alias for a clone with TF_GUEST=<alias>.
set -u
dry=0
if [ "${1:-}" = "--dry-run" ]; then dry=1; shift; fi
[ $# -ge 4 ] || { echo "usage: run_one.sh [--dry-run] <tool> <label> <limit_s> <dest_dir> [tool args]"; exit 9; }
tool=$1; label=$2; limit=$3; dest=$4; shift 4
case "$tool" in c4_matrix|timer_probe2) ;; *) echo "unknown tool: $tool"; exit 9 ;; esac
case "$label" in ''|*[!A-Za-z0-9_-]*) echo "bad label"; exit 9 ;; esac
case "$limit" in ''|*[!0-9]*) echo "bad limit"; exit 9 ;; esac
{ [ "$limit" -ge 20 ] && [ "$limit" -le 600 ]; } || { echo "limit must be 20..600"; exit 9; }
for a in "$@"; do case "$a" in *[!A-Za-z0-9_.-]*) echo "bad tool argument: $a"; exit 9 ;; esac; done
SSHC="C:/tf-qnx/keys/ssh_config"
GUEST="${TF_GUEST:-tf-qnx}"
GOUT="/tmp/tf-blocker/out/$label"
remote="sh /tmp/tf-blocker/probe_remote.sh $tool $label $limit $GOUT $*"
if [ $dry -eq 1 ]; then
  echo "DRY RUN (nothing executed)"
  echo "mkdir -p \"$dest/$label\""
  echo "timeout $((limit + 60)) ssh -F \"$SSHC\" -o ConnectTimeout=15 -o BatchMode=yes $GUEST \"$remote\""
  echo "scp -F \"$SSHC\" -o ConnectTimeout=15 -o BatchMode=yes \"$GUEST:$GOUT/*\" \"$dest/$label/\""
  exit 0
fi
[ ! -e "$dest/$label" ] || { echo "REFUSED: $dest/$label already exists (evidence is never overwritten); choose a new label"; exit 9; }
mkdir -p "$dest/$label" || exit 9
start=$(date -u +%Y-%m-%dT%H:%M:%SZ)
timeout $((limit + 60)) ssh -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "$GUEST" "$remote" > "$dest/$label/ssh_stdout.txt" 2>&1
sshrc=$?
end=$(date -u +%Y-%m-%dT%H:%M:%SZ)
echo "host_start_utc=$start host_end_utc=$end ssh_rc=$sshrc tool=$tool args=$*" > "$dest/$label/host_driver.txt"
( cd "$dest/$label" && timeout 90 scp -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "$GUEST:$GOUT/*" . > scp_stdout.txt 2>&1 )
scprc=$?
echo "scp_rc=$scprc" >> "$dest/$label/host_driver.txt"
st="$dest/$label/$label.status"
verdict=OK
[ $sshrc -eq 0 ] || verdict="ANOMALY(ssh_rc=$sshrc)"
[ $scprc -eq 0 ] || verdict="ANOMALY(scp_rc=$scprc)"
if [ -f "$st" ]; then
  grep -q '^exit_code=0$' "$st" || verdict="ANOMALY(tool exit: $(head -1 "$st"))"
  grep -Eq 'WATCHDOG_FIRED|CLEANUP_FAIL|TIMEFENCE_PROCESS|STALE_PROBE' "$st" && verdict="ANOMALY($(grep -E 'WATCHDOG|CLEANUP|TIMEFENCE|STALE' "$st" | tr '\n' ' '))"
else
  verdict="ANOMALY(no status file)"
fi
raw="$dest/$label/$label.raw.txt"
if [ -f "$raw" ]; then
  if [ "$tool" = timer_probe2 ]; then
    nd=$(grep -c '^D ' "$raw"); ns=$(grep -c '^S ' "$raw"); miss=$(grep -c ' MISSED$' "$raw")
    echo "summary_lines=$nd sample_lines=$ns missed_samples=$miss" >> "$dest/$label/host_driver.txt"
    grep -q '^# EXIT_STATUS=0$' "$raw" || verdict="ANOMALY(no clean end marker in raw output)"
    [ "$miss" -eq 0 ] || verdict="ANOMALY(missed_samples=$miss)"
    [ "$nd" -gt 0 ] || verdict="ANOMALY(no summary lines)"
  else
    grep -q '^C4_MATRIX_DONE$' "$raw" || verdict="ANOMALY(no C4_MATRIX_DONE marker)"
    echo "case_lines=$(grep -c '^CASE ' "$raw") $(grep '^SUMMARY ' "$raw")" >> "$dest/$label/host_driver.txt"
    grep -Eq 'status=(TARGET_SETUP_FAILED|SETUP_FAILED|FORK_FAILED|SKIPPED|REFUSED)' "$raw" && verdict="ANOMALY(case could not run: see raw)"
  fi
else
  verdict="ANOMALY(no raw file)"
fi
( cd "$dest/$label" && sha256sum -- * 2>/dev/null | grep -v ' SHA256SUMS$' > SHA256SUMS )
echo "verdict=$verdict" >> "$dest/$label/host_driver.txt"
cat "$dest/$label/host_driver.txt"
[ "$verdict" = OK ] || exit 1
exit 0
