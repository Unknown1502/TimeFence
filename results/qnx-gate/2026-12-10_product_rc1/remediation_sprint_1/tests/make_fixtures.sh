#!/bin/sh
# Deterministic generator of the SYNTHETIC pidin-ar fixtures.  Host-only; contacts nothing.
# Every synthetic fixture is derived from the REAL guest listing real_busy_rep1_procs_before.txt (copied byte-for-byte
# from community_timer_diagnostic_20261210_144137/runs/busy_rep1/busy_rep1.procs_before.txt, an approved run on
# 2026-12-10).  Added lines imitate that layout (pid right-aligned, arguments, trailing space).  Synthetic lines are
# NOT target evidence: no probe process was ever observed in a real listing.
# usage: sh make_fixtures.sh   (writes into ./fixtures next to this script; overwrites only the synth_*.txt files)
set -eu
D="$(cd "$(dirname "$0")" && pwd)/fixtures"
R="$D/real_busy_rep1_procs_before.txt"
[ -f "$R" ] || { echo "missing $R" >&2; exit 9; }
WRAP='48476184 sh /tmp/tf-blocker/probe_remote.sh timer_probe2 p2a_mono_idle_20261211_000000 120 /tmp/tf-blocker/out/p2a_mono_idle_20261211_000000 --probe mono --load idle '
WD='48590002 on -p 55 sh /tmp/tf-blocker/probe_remote.sh --watchdog /tmp/tf-blocker/out/p2a_mono_idle_20261211_000000/p2a_mono_idle_20261211_000000 26 timer_probe2 '

# 1. the wrapper itself (and its watchdog) in the listing: the self-match regression case
sed "s#^48476184 .*\$#$WRAP#" "$R" > "$D/synth_wrapper_self.txt"
printf '%s\n' "$WD" >> "$D/synth_wrapper_self.txt"
grep -q 'probe_remote.sh timer_probe2' "$D/synth_wrapper_self.txt"

# 2. the probe itself running
cp "$D/synth_wrapper_self.txt" "$D/synth_probe_running.txt"
printf '%s\n' '48590001 /tmp/tf-blocker/timer_probe2 --label p2a_mono_idle_20261211_000000 --limit 120 --probe mono --load idle ' >> "$D/synth_probe_running.txt"

# 3. unrelated processes whose arguments or names contain similar text
cp "$R" "$D/synth_similar_text.txt"
printf '%s\n' '48600001 grep -E timer_probe2 ' '48600002 /tmp/tf-blocker/timer_probe2.bak ' '48600003 timer_probe2x --probe mono ' \
  '48600004 vi /tmp/tf-blocker/timer_probe2 ' '48600005 sh -c /tmp/tf-blocker/timer_probe2 ' '48600006 /tmp/notes/tf_hog_notes ' \
  '48600007 less /tmp/timefence-rc1/timefenced.log ' '48600008 /tmp/c4_matrix_old ' >> "$D/synth_similar_text.txt"

# 4. several probe processes
cp "$R" "$D/synth_multiple.txt"
printf '%s\n' '48610001 /tmp/tf-blocker/timer_probe2 --label a ' '48610002 ./timer_probe2 --label b ' '48610003 /tmp/tf-blocker/c4_matrix --limit 60 ' \
  '48610004 timer_probe2 ' >> "$D/synth_multiple.txt"

# 5. TimeFence processes present
cp "$R" "$D/synth_timefence_present.txt"
printf '%s\n' '48620001 /tmp/timefence-rc1/timefenced -f /tmp/timefence-rc1/x.conf ' '48620002 ./tf_hog 30 ' >> "$D/synth_timefence_present.txt"

# 6-13. malformed, ambiguous and empty listings
sed '1d' "$R" > "$D/synth_no_header.txt"
cp "$R" "$D/synth_garbage_line.txt"; printf '%s\n' 'pidin: unable to read process 48476184' >> "$D/synth_garbage_line.txt"
grep -v '^ *1 procnto' "$R" > "$D/synth_no_pid1.txt"
cp "$R" "$D/synth_dup_pid.txt"; printf '%s\n' '   57351 /tmp/tf-blocker/other ' >> "$D/synth_dup_pid.txt"
cp "$R" "$D/synth_pid_no_args.txt"; printf '%s\n' '48630001' >> "$D/synth_pid_no_args.txt"
: > "$D/synth_empty.txt"
sed -n '1p' "$R" > "$D/synth_header_only.txt"
sed 's/$/\r/' "$R" > "$D/synth_crlf.txt"
# 14. documented limitation: a listing cut at a line boundary still parses (truncation is not detectable)
head -n 11 "$R" > "$D/synth_truncated_at_line.txt"
echo "fixtures written to $D"
