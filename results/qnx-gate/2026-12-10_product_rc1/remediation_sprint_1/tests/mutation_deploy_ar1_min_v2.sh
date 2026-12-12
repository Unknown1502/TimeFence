#!/bin/bash
# HOST-ONLY mutation check of deploy_ar1_min_v2.sh.  Each mutant = the shipped script with ONE literal replacement (old text must
# occur exactly once).  A mutant is KILLED when test_deploy_ar1_min_v2.sh (run on the mutant through DEP_SUT) reports failures.
# A survivor makes this script exit 1.  Nothing is contacted; the shipped script is never modified.
# usage: bash mutation_deploy_ar1_min_v2.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SUT="$HERE/../scripts/deploy_ar1_min_v2.sh"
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
  out=$(DEP_SUT="$f" timeout 900 bash "$HERE/test_deploy_ar1_min_v2.sh" 2>&1); rc=$?
  nfail=$(printf '%s\n' "$out" | grep -c '^FAIL:'); first=$(printf '%s\n' "$out" | grep -m1 '^FAIL:' | cut -c1-110)
  if [ $rc -ne 0 ] || [ "$nfail" -gt 0 ]; then echo "KILLED   $name  ($nfail failing checks; first: $first)"; killed=$((killed + 1))
  else echo "SURVIVED $name"; survived=$((survived + 1)); fi
}

# environment overrides and target redirection
mut D01_env_refusal_disabled 'if [ -n "$bad_env" ]; then' 'if false; then'
mut D02_AR1_star_overrides_allowed 'AR1_APPROVED) ;; AR1_*|TF_GUEST) bad_env=' 'AR1_APPROVED) ;; TF_GUEST) bad_env='
mut D03_TF_GUEST_allowed 'AR1_*|TF_GUEST) bad_env=' 'AR1_*) bad_env='
mut D04_ssh_config_hash_not_checked '[ "$(shaof "$PIN_SSHC")" = "$PIN_SSHC_SHA256" ] ||' 'true ||'
mut D05_known_hosts_hash_not_checked '[ "$(shaof "$PIN_KNOWN_HOSTS")" = "$PIN_KNOWN_HOSTS_SHA256" ] ||' 'true ||'
mut D06_known_hosts_single_entry_not_checked '[ "$(grep -c . "$PIN_KNOWN_HOSTS")" = 1 ] ||' 'true ||'
mut D07_pinned_binary_check_removed '[ -x "$b" ] || { echo "REFUSED: pinned executable $b is missing or not executable" >&2; exit 15; }' ':'
mut D08_HostName_option_removed '-o "HostName=$PIN_HOST" ' ''
mut D09_Port_option_removed '-o "Port=$PIN_PORT" ' ''
mut D10_User_option_removed '-o "User=$PIN_USER" ' ''
mut D11_strict_host_key_off 'StrictHostKeyChecking=yes' 'StrictHostKeyChecking=no'
mut D12_known_hosts_option_removed '-o "UserKnownHostsFile=$PIN_KNOWN_HOSTS" ' ''
mut D13_batchmode_removed '-o BatchMode=yes' '-o BatchMode=no'
# host source hashes
mut D14_timer_probe2_hash_not_checked '[ "$h1" = "$PIN_SHA_TP2" ] ||' 'true ||'
mut D15_probe_remote_hash_not_checked '[ "$h2" = "$PIN_SHA_PR" ]  ||' 'true ||'
# gates
mut D16_approval_gate_removed '[ "${AR1_APPROVED:-}" = "AR-1" ] ||' 'true ||'
mut D17_xp1_evidence_not_required_for_execute '[ -n "$xp1" ] || { echo "REFUSED: --execute needs --xp1-evidence DIR (verified XP-1 record)" >&2; exit 13; }' ':'
mut D18_existing_evidence_dir_allowed '[ ! -e "$ev" ] || { echo "REFUSED: evidence directory $ev already exists (never overwritten)" >&2; exit 31; }' ':'
mut D19_dry_run_not_dry 'if [ "$mode" = dry ]; then' 'if false; then'
# XP-1 evidence verification
mut D20_xp1_sha256sums_not_verified '( cd "$d" && sha256sum -c SHA256SUMS >/dev/null 2>&1 ) ||' 'true ||'
mut D21_xp1_rc_not_checked '[ "$(tr -d '"'"'\r'"'"' < "$d/xp1_rc.txt")" = "ssh_rc=0" ] ||' 'true ||'
mut D22_xp1_end_marker_not_checked '[ "$last" = "## end" ] ||' 'true ||'
mut D23_xp1_openssl_not_required 'for u in openssl chmod ls wc; do' 'for u in chmod ls wc; do'
mut D24_xp1_chmod_not_required 'for u in openssl chmod ls wc; do' 'for u in openssl ls wc; do'
mut D25_xp1_selftest_hash_not_required 'grep -qE "^[^=]*\(.*\)= *$SELFTEST_SHA\$" <(tr -d '"'"'\r'"'"' < "$out") ||' 'true ||'
mut D26b_xp1_flag_checks_not_required 'grep -qx "ls -A OK" <(tr -d '"'"'\r'"'"' < "$out") && grep -qx "wc -l OK" <(tr -d '"'"'\r'"'"' < "$out") ||' 'true ||'
mut D26_xp1_tfblocker_absent_not_required 'grep -qx "tf-blocker ABSENT" <(tr -d '"'"'\r'"'"' < "$out") ||' 'true ||'
mut D27_xp1_config_pin_not_compared 'grep -qx "ssh_config_sha256=$PIN_SSHC_SHA256" <(tr -d '"'"'\r'"'"' < "$d/xp1_host.txt") ||' 'true ||'
mut D28_xp1_target_not_compared 'grep -qx "target=$PIN_ALIAS $PIN_HOST:$PIN_PORT $PIN_USER" <(tr -d '"'"'\r'"'"' < "$d/xp1_host.txt") ||' 'true ||'
mut D29_xp1_age_not_checked '[ $((now - endt)) -le "$PIN_XP1_MAX_AGE_S" ] && [ $((now - endt)) -ge -300 ] ||' 'true ||'
# guest steps
mut D30_guest_openssl_check_removed 'command -v openssl >/dev/null 2>&1 || { echo AR1_NO_OPENSSL; exit 14; }' ':'
mut D31_nonempty_directory_allowed '[ "\$n" -eq 0 ] || { echo "AR1_DIR_NOT_EMPTY \$n"; exit 14; }' ':'
mut D32_mkdir_dash_p 'mkdir $G || { echo AR1_MKDIR_FAILED; exit 14; }' 'mkdir -p $G || { echo AR1_MKDIR_FAILED; exit 14; }'
mut D33_uname_continuity_not_checked '[ "$(printf '"'"'%s\n'"'"' "$o" | sed -n '"'"'s/^AR1_UNAME=//p'"'"')" = "$xp_uname" ] ||' 'true ||'
mut D34_boottime_continuity_not_checked '[ "$(printf '"'"'%s\n'"'"' "$o" | sed -n '"'"'s/^AR1_BOOT=//p'"'"')" = "$xp_boot" ] ||' 'true ||'
mut D35_step1_marker_not_required 'grep -qE '"'"'^AR1_(MKDIR_OK|DIR_EXISTS_EMPTY)$'"'"' ||' 'true ||'
mut D36_scp1_failure_ignored '[ $rc -eq 0 ] || { fail "step 2a (scp timer_probe2)"; return 1; }' ':'
mut D37_scp2_failure_ignored '[ $rc -eq 0 ] || { fail "step 2b (scp probe_remote.sh; timer_probe2 was already copied and is left in place)"; return 1; }' ':'
mut D38_step3_failure_ignored '[ $rc -eq 0 ] || { fail "step 3 (chmod / openssl dgst / ls; rc=$rc)"; return 1; }' ':'
mut D39_guest_hash_timer_probe2_not_compared '[ "$g1" = "$PIN_SHA_TP2" ] ||' 'true ||'
mut D40_guest_hash_probe_remote_not_compared '[ "$g2" = "$PIN_SHA_PR" ]  ||' 'true ||'
mut D41_directory_content_not_compared '[ "$(printf '"'"'%s\n'"'"' "$lsb" | sort | tr '"'"'\n'"'"' '"'"' '"'"')" = "probe_remote.sh timer_probe2 " ] ||' 'true ||'
mut D42_sha_block_size_not_checked '[ "$(printf '"'"'%s\n'"'"' "$shab" | grep -c .)" = 2 ] ||' 'true ||'
mut D43_guest_hash_via_cksum_fallback 'openssl dgst -sha256 $G/timer_probe2 $G/probe_remote.sh || echo AR1_OPENSSL_FAILED' 'cksum $G/timer_probe2 $G/probe_remote.sh || echo AR1_OPENSSL_FAILED'
mut D44_guest_deletes_in_step3 'echo AR1_LS_END
EOF' 'echo AR1_LS_END
rm -f $G/extra
EOF'
mut D45_copies_extra_binary 'o=$(cd "$here/target" && "$PIN_TIMEOUT" 120 "$PIN_SCP"' 'o=$(cd "$build" && "$PIN_TIMEOUT" 120 "$PIN_SCP" "${SSH_OPTS[@]}" c4_matrix "$PIN_ALIAS:$G/c4_matrix" >/dev/null 2>\&1; cd "$here/target" && "$PIN_TIMEOUT" 120 "$PIN_SCP"'
mut D46_wrong_destination_directory 'probe_remote.sh "$PIN_ALIAS:$G/probe_remote.sh" 2>&1); rc=$?' 'probe_remote.sh "$PIN_ALIAS:/tmp/probe_remote.sh" 2>&1); rc=$?'

echo "MUTATION_DEPLOY_V2 total=$total killed=$killed survived=$survived invalid=$invalid"
[ "$survived" -eq 0 ] && [ "$invalid" -eq 0 ]
