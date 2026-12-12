#!/bin/bash
# HOST-ONLY mutation check of ar3_r1_run.sh.  Each mutant = the shipped script with ONE literal replacement (old text must
# occur exactly once).  A mutant is KILLED when test_ar3_r1_run.sh (run on the mutant through RUN_SUT) reports failures.
# A survivor makes this script exit 1.  Nothing is contacted; the shipped script is never modified.
# usage: bash mutation_ar3_r1_run.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SUT="$HERE/../scripts/ar3_r1_run.sh"
M=$(mktemp -d /tmp/dpmut.XXXXXX) || exit 9
trap 'rm -rf "$M"' EXIT
mkdir -p "$M/scripts"; cp -r "$HERE/../scripts/target" "$M/scripts/target"
killed=0; survived=0; invalid=0; total=0
rep() { perl -0777 -e 'my($o,$n)=@ARGV; local $/; my $s=<STDIN>; my $c=()=$s=~/\Q$o\E/g; exit 3 if $c!=1; $s=~s/\Q$o\E/$n/; print $s' "$1" "$2"; }
mut() { # NAME OLD NEW
  name=$1; old=$2; new=$3; total=$((total + 1)); f="$M/scripts/$name.sh"
  if ! rep "$old" "$new" < "$SUT" > "$f"; then echo "INVALID  $name (old text not found exactly once)"; invalid=$((invalid + 1)); return; fi
  if cmp -s "$SUT" "$f"; then echo "INVALID  $name (identical)"; invalid=$((invalid + 1)); return; fi
  if ! bash -n "$f" 2>/dev/null; then echo "INVALID  $name (syntax error in mutant)"; invalid=$((invalid + 1)); return; fi
  chmod +x "$f"
  out=$(RUN_SUT="$f" timeout 900 bash "$HERE/test_ar3_r1_run.sh" 2>&1); rc=$?
  nfail=$(printf '%s\n' "$out" | grep -c '^FAIL:'); first=$(printf '%s\n' "$out" | grep -m1 '^FAIL:' | cut -c1-110)
  if [ $rc -ne 0 ] || [ "$nfail" -gt 0 ]; then echo "KILLED   $name  ($nfail failing checks; first: $first)"; killed=$((killed + 1))
  else echo "SURVIVED $name"; survived=$((survived + 1)); fi
}

mut R01_approval_gate_removed '[ "${AR3_R1_APPROVED:-}" = "AR-3-R1" ] ||' 'true ||'
mut R02_label_pattern_relaxed "R1_LABEL_RE='^p2a_mono_idle_[0-9]{8}_[0-9]{6}\$'" "R1_LABEL_RE='.*'"
mut R03_deploy_evidence_not_verified 'verify_deploy "$dep" ||' 'true ||'
mut R04_deploy_not_DEPLOY_OK '[ "$last" = "DEPLOY OK" ] ||' 'true ||'
mut R05_deploy_target_identity_not_checked 'grep -qx "target (pinned, not configurable): alias $PIN_ALIAS -> $PIN_HOST:$PIN_PORT user $PIN_USER" <(tr -d '"'"'\r'"'"' < "$f") ||' 'true ||'
mut R06_deploy_hashes_not_checked 'grep -qF "  $PIN_SHA_TP2  timer_probe2 " <(tr -d '"'"'\r'"'"' < "$f") && grep -qF "  $PIN_SHA_PR  probe_remote.sh " <(tr -d '"'"'\r'"'"' < "$f") ||' 'true ||'
mut R07_uname_continuity_removed '[ "$(printf '"'"'%s\n'"'"' "$o" | sed -n '"'"'s/^R1_UNAME=//p'"'"')" = "$d_uname" ] ||' 'true ||'
mut R08_boottime_continuity_removed '[ "$(printf '"'"'%s\n'"'"' "$o" | sed -n '"'"'s/^R1_BOOT=//p'"'"')" = "$d_boot" ] ||' 'true ||'
mut R09_guest_hashes_not_checked '{ [ "$g1" = "$PIN_SHA_TP2" ] && [ "$g2" = "$PIN_SHA_PR" ]; } ||' 'true ||'
mut R10_unexpected_files_allowed 'case "$n" in timer_probe2|probe_remote.sh|out) ;; *) anomaly "unexpected file '"'"'$n'"'"' in $G"; finish ;; esac' ':'
mut R11_label_exists_not_checked 'if [ -e $OUTD ]; then echo R1_LABEL_EXISTS; exit 14; fi' ':'
mut R12_tool_exit_not_checked '[ "$(head -1 "$st" | tr -d '"'"'\r'"'"')" = "exit_code=0" ] || anomaly "status: $(head -1 "$st" | tr -d '"'"'\r'"'"')"' ':'
mut R13_ssh_rc_ignored '[ $sshrc -eq 0 ] || anomaly "ssh_rc=$sshrc"' ':'
mut R14_scp_rc_ignored '[ $scprc -eq 0 ] || anomaly "scp_rc=$scprc"' ':'
mut R15_end_marker_not_required 'grep -q '"'"'^# EXIT_STATUS=0'"'"' "$raw" || anomaly "no clean end marker in raw output"' ':'
mut R16_missed_not_checked '[ "$miss" -eq 0 ] || anomaly "missed_samples=$miss"' ':'
mut R17_summary_lines_not_required '[ "$nd" -gt 0 ] || anomaly "no summary lines"' ':'
mut R18_watchdog_tokens_ignored "if grep -Eq '^(WATCHDOG_|CLEANUP_FAIL|TIMEFENCE_PROCESS|STALE_PROBE|PROCESS_LISTING_UNUSABLE|DEV_TIMEFENCE|OUT_DIR_EXISTS)' \"\$st\"; then" 'if false; then'
mut R19_dest_exists_allowed '[ ! -e "$dest" ] || { echo "REFUSED: $dest already exists (evidence is never overwritten)" >&2; exit 31; }' ':'
mut R20_env_refusal_removed 'if [ -n "$bad_env" ]; then' 'if false; then'
mut R21_load_spin_in_command 'R1_ARGS="--probe mono --load idle"' 'R1_ARGS="--probe mono --load spin"'
mut R22_strict_host_key_off 'StrictHostKeyChecking=yes' 'StrictHostKeyChecking=no'
mut R23_hostname_not_pinned '-o "HostName=$PIN_HOST" ' ''
mut R24_ssh_config_hash_not_checked '[ -f "$PIN_SSHC" ] && [ "$(shaof "$PIN_SSHC")" = "$PIN_SSHC_SHA256" ] ||' 'true ||'
mut R25_known_hosts_hash_not_checked '[ -f "$PIN_KNOWN_HOSTS" ] && [ "$(shaof "$PIN_KNOWN_HOSTS")" = "$PIN_KNOWN_HOSTS_SHA256" ] ||' 'true ||'
mut R26_host_timeout_removed '"$PIN_TIMEOUT" "$HT" "$PIN_SSH" "${SSH_OPTS[@]}" "$PIN_ALIAS" "$P2" >' '"$PIN_SSH" "${SSH_OPTS[@]}" "$PIN_ALIAS" "$P2" >'
mut R27_limit_changed 'PIN_R1_LIMIT=120' 'PIN_R1_LIMIT=600'
mut R28_only_first_anomaly_reported 'anomaly() { anoms="$anoms${anoms:+; }$1"; }' 'anomaly() { [ -z "$anoms" ] && anoms="$1"; }'
echo "MUTATION_AR3_R1 total=$total killed=$killed survived=$survived invalid=$invalid"
[ "$survived" -eq 0 ] && [ "$invalid" -eq 0 ]
