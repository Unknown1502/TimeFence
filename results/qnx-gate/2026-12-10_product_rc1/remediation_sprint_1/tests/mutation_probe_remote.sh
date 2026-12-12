#!/bin/bash
# HOST-ONLY mutation check of probe_remote.sh v2.  Each mutant is the shipped wrapper with ONE literal replacement
# (the old text must occur exactly once).  A mutant is KILLED when test_probe_remote.sh (run on the mutant through
# PR_SUT) reports failed>0 or exits non-zero.  A SURVIVOR is reported as such and makes this script exit 1.
# Contacts nothing; the shipped wrapper is never modified (mutants are written to a temp directory).
# usage: TEST_SH=/bin/dash TEST_AWK=gawk bash mutation_probe_remote.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SUT="$HERE/../scripts/target/probe_remote.sh"
TEST_SH="${TEST_SH:-/bin/sh}"; TEST_AWK="${TEST_AWK:-awk}"
M=$(mktemp -d /tmp/prmut.XXXXXX) || exit 9
trap 'rm -rf "$M"' EXIT
killed=0; survived=0; invalid=0; total=0
# literal single-occurrence replace: rep OLD NEW < in > out ; exit 3 if OLD is not found exactly once
rep() { perl -0777 -e 'my($o,$n)=@ARGV; local $/; my $s=<STDIN>; my $c=()=$s=~/\Q$o\E/g; exit 3 if $c!=1; $s=~s/\Q$o\E/$n/; print $s' "$1" "$2"; }

mut() { # NAME OLD NEW  (the three arguments are literal text)
  name=$1; old=$2; new=$3; total=$((total + 1))
  if ! rep "$old" "$new" < "$SUT" > "$M/$name.sh"; then echo "INVALID  $name (old text not found exactly once)"; invalid=$((invalid + 1)); return; fi
  if cmp -s "$SUT" "$M/$name.sh"; then echo "INVALID  $name (identical to original)"; invalid=$((invalid + 1)); return; fi
  if ! "$TEST_SH" -n "$M/$name.sh" 2>/dev/null; then echo "INVALID  $name (syntax error in mutant)"; invalid=$((invalid + 1)); return; fi
  out=$(PR_SUT="$M/$name.sh" TEST_SH="$TEST_SH" TEST_AWK="$TEST_AWK" timeout 600 bash "$HERE/test_probe_remote.sh" 2>&1); rc=$?
  sum=$(printf '%s\n' "$out" | grep '^PROBE_REMOTE_TESTS' | tail -1)
  nfail=$(printf '%s\n' "$out" | grep -c '^FAIL:')
  first=$(printf '%s\n' "$out" | grep -m1 '^FAIL:' | cut -c1-110)
  if [ $rc -ne 0 ] || [ "$nfail" -gt 0 ]; then echo "KILLED   $name  ($nfail failing checks; first: $first)"; killed=$((killed + 1))
  else echo "SURVIVED $name  ($sum)"; survived=$((survived + 1)); fi
}

# M1/M2: the original defect and a weakened stale check
mut M01_v1_self_match_reintroduced \
  '[ "$pp" = "-" ] || { echo "STALE_PROBE_PROCESS $pp" > "$P.status"; exit 4; }' \
  'if grep -Eq "[c]4_matrix|[t]imer_probe2" "$P.procs_before.txt"; then echo "STALE_PROBE_PROCESS substring" > "$P.status"; exit 4; fi'
mut M02_stale_check_removed \
  '[ "$pp" = "-" ] || { echo "STALE_PROBE_PROCESS $pp" > "$P.status"; exit 4; }' ':'
mut M03_stale_exit_code_changed \
  'echo "STALE_PROBE_PROCESS $pp" > "$P.status"; exit 4;' 'echo "STALE_PROBE_PROCESS $pp" > "$P.status"; exit 1;'
# scanner mutants
mut M04_substring_instead_of_argv0 \
  'if (b == "timer_probe2" || b == "c4_matrix") pr' \
  'if (rest ~ /timer_probe2|c4_matrix/) pr'
mut M05_match_any_arg_basename_prefix \
  'if (b == "timer_probe2" || b == "c4_matrix") pr' \
  'if (index(b, "timer_probe2") == 1 || index(b, "c4_matrix") == 1) pr'
mut M06_c4_matrix_not_recognised \
  'if (b == "timer_probe2" || b == "c4_matrix") pr' \
  'if (b == "timer_probe2") pr'
mut M07_timefence_names_not_recognised \
  'else if (b == "timefenced" || b == "tf_hog" || b == "tf_periodic" || b == "tf_ipc") tf' \
  'else if (b == "timefenced") tf'
mut M08_malformed_lines_accepted 'else if (bad > 0) st = "MALFORMED_LINES"' 'else if (0) st = "MALFORMED_LINES"'
mut M09_missing_pid1_accepted 'else if (!pid1) st = "MALFORMED_NO_PID1"' 'else if (0) st = "MALFORMED_NO_PID1"'
mut M10_duplicate_pid_accepted 'else if (dup > 0 || unk > 0) st = "AMBIGUOUS"' 'else if (unk > 0) st = "AMBIGUOUS"'
mut M11_pid_without_args_accepted 'else if (dup > 0 || unk > 0) st = "AMBIGUOUS"' 'else if (dup > 0) st = "AMBIGUOUS"'
mut M12_missing_header_accepted 'if (trim(line) ~ /^pid[ \t]+Arguments$/) { hdr = 1 } else { nohdr = 1 }' 'hdr = 1'
mut M13_empty_listing_accepted 'else if (n == 0) st = "EMPTY"' 'else if (0) st = "EMPTY"'
mut M14_pidin_failure_ignored 'if [ $lrc -ne 0 ]; then' 'if [ 0 -ne 0 ]; then'
mut M15_unusable_listing_not_fatal \
  '*) echo "PROCESS_LISTING_UNUSABLE $res" > "$P.status"; exit 6 ;;' '*) ;;'
mut M16_timefence_presence_ignored \
  '[ "$tp" = "-" ] || { echo "TIMEFENCE_PROCESS_PRESENT $tp" > "$P.status"; exit 5; }' ':'
mut M17_dev_timefence_ignored 'if [ -e "$DEVTF" ]; then' 'if false; then'
# watchdog mutants
mut M18_watchdog_start_failure_not_fatal \
  '  { echo "WATCHDOG_START_FAILED wd_pid=$WD"; cat "$P.watchdog_out.txt" "$P.watchdog_note" 2>/dev/null; } > "$P.status"
  exit 7' \
  '  { echo "WATCHDOG_START_FAILED wd_pid=$WD"; cat "$P.watchdog_out.txt" "$P.watchdog_note" 2>/dev/null; } > "$P.status"'
mut M19_watchdog_ready_not_required 'if [ ! -e "$P.wd_ready" ] || ! kill -0 "$WD" 2>/dev/null; then' 'if ! kill -0 "$WD" 2>/dev/null; then'
mut M20_watchdog_liveness_not_checked 'if [ ! -e "$P.wd_ready" ] || ! kill -0 "$WD" 2>/dev/null; then' 'if [ ! -e "$P.wd_ready" ]; then'
mut M21_watchdog_sleep_not_proved '  sleep 1 || exit 3
' ''
mut M22_kill_without_identity_check '    *",$TPID:$TTOOL,"*)' '    *)'
mut M23_kill_on_unverifiable_listing '    *) echo "WD_IDENTITY_UNVERIFIABLE $res" > "$WP.watchdog_note"; exit 0 ;;' '    *) ;;'
mut M24_sleep5_failure_not_handled '    sleep 5 || { echo "WD_SLEEP_FAILED" > "$WP.watchdog_note"; exit 0; }' '    sleep 5'
mut M25_polls_too_short 'POLLS=$(( (LIMIT + 10 + 4) / 5 ))' 'POLLS=$(( LIMIT / 5 ))'
mut M26_polls_too_long 'POLLS=$(( (LIMIT + 10 + 4) / 5 ))' 'POLLS=$(( (LIMIT + 60 + 4) / 5 ))'
mut M27_tool_mismatch_not_checked '[ "$TTOOL" = "$WTOOL" ] || { echo "WD_TOOL_MISMATCH" > "$WP.watchdog_note"; exit 0; }' ':'
mut M28_bad_pid_file_not_checked "case \"\$TPID\" in ''|*[!0-9]*) echo \"WD_BAD_PID_FILE\" > \"\$WP.watchdog_note\"; exit 0 ;; esac" ':'
mut M29_watchdog_prefix_not_validated 'case "$WP" in "$BASE"/out/*) ;; *) exit 2 ;; esac' ':'
# wrapper contract mutants
mut M30_exit_code_not_preserved 'exit $RC' 'exit 0'
mut M31_existing_out_dir_accepted '[ ! -e "$OUT" ] || { echo "OUT_DIR_EXISTS $OUT (choose a new label)" >&2; exit 8; }' ':'
mut M32_output_dir_not_pinned '[ "$OUT" = "$BASE/out/$LABEL" ] || { echo "output directory must be $BASE/out/$LABEL" >&2; exit 2; }' ':'
mut M33_leftover_probe_not_reported 'CLEANUP_FAIL_probe_process_alive' 'CLEANUP_NOTE_probe_process_alive'
mut M34_unusable_after_listing_not_reported '*) echo "CLEANUP_FAIL_process_listing_unusable $res" >> "$P.status" ;;' '*) ;;'
mut M35_label_charset_not_checked "case \"\$LABEL\" in ''|*[!A-Za-z0-9_-]*) echo \"bad label\" >&2; exit 2 ;; esac" ':'
mut M36_limit_range_not_checked '{ [ "$LIMIT" -ge 20 ] && [ "$LIMIT" -le 600 ]; } || { echo "limit out of range" >&2; exit 2; }' ':'
mut M37_tool_arg_charset_not_checked "for a in \"\$@\"; do case \"\$a\" in ''|*[!A-Za-z0-9_.-]*) echo \"bad tool argument\" >&2; exit 2 ;; esac; done" ':'
mut M38_probe_pid_not_recorded 'echo "$PID $TOOL" > "$P.probe_pid"' ':'

echo "MUTATION_PROBE_REMOTE sh=$TEST_SH awk=$TEST_AWK total=$total killed=$killed survived=$survived invalid=$invalid"
[ "$survived" -eq 0 ] && [ "$invalid" -eq 0 ]
