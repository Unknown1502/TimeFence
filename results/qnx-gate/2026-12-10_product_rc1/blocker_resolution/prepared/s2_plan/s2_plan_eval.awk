# s2_plan_eval.awk - evaluator for the plan-conformant S2 ("Budget accounting accuracy", TEST_PLAN.md).  PREPARED, NOT EXECUTED on any target data.
#
# The plan row, verbatim: "tf_hog enrolled at 25 %/10 ms, 60 s | Per-window consumed vs budget from governor stats and the independent CPU
# clock agree within 1 tick per member. p99 overshoot <= ncpu x (tick + 1 ms). The full distribution is published either way."
# This file applies exactly those two statements and adds NO threshold. It adds one data-validity rule (below) that can only turn a
# PASS into INCONCLUSIVE, never into FAIL, so it cannot make a result look better or worse than the data supports.
#
# Inputs (two files, in this order):
#   1. governor event dump (one line per event, format of results/.../s2_hard.events):
#        seq=<n> t=<monotonic ns> ev=WINDOW part=<name> pid=<n> err=<n> a=<consumed ns> b=<budget ns> c=<flags: 1 incomplete, 2 overrun>
#   2. independent CPU-clock samples of the SAME member, taken by a separate observer process on the SAME clock as t=:
#        S t=<CLOCK_MONOTONIC ns> cpu=<the member's process CPU clock, ns>        (non-decreasing in both fields)
# Variables (all required, -v): tick_ns, ncpu, extra_ns (the plan's "+ 1 ms" = 1000000), maxgap_ns (validity rule), minwin (>= windows
# for a verdict; the harness uses 20).
#
# Method: a window's independent consumption is I(t_k) - I(t_{k-1}), where I() interpolates linearly between the two samples that bracket
# the instant. The governor's own number for window k is a_k. They "agree" when |a_k - indep_k| <= tick_ns.
# Validity rule (the part of the plan that is silent about): the independent clock can only be read at sample instants, so an
# interpolated value is trustworthy only where the bracketing samples are close. If either bracketing gap exceeds maxgap_ns the
# window is UNDETERMINED and is neither counted as agreeing nor disagreeing. Any UNDETERMINED window makes the accuracy half
# INCONCLUSIVE.  Windows flagged incomplete (c & 1) are excluded and counted.
#
# Output: one "W ..." line per window, then "SUMMARY ..." and "VERDICT_ACCURACY / VERDICT_OVERSHOOT / VERDICT_S2" lines.
# Exit status 0 always for a computed verdict (FAIL is a result), 2 for unusable input.
function pct(arr, n, p,   idx) { idx = int(n * p / 100); if (idx > n - 1) idx = n - 1; return arr[idx + 1] }
function isort(arr, n,   i, j, x) { for (i = 2; i <= n; i++) { x = arr[i]; j = i - 1; while (j >= 1 && arr[j] > x) { arr[j + 1] = arr[j]; j-- } arr[j + 1] = x } }
function kv(line, key,   n, parts, i, kvp) { n = split(line, parts, " "); for (i = 1; i <= n; i++) { split(parts[i], kvp, "="); if (kvp[1] == key) return kvp[2] } return "" }
# returns interpolated cpu at time t, or -1 when t is outside the samples; gap_out receives the larger bracketing gap
function interp(t,   lo, hi, mid, gap) {
  if (ns < 2 || t < ST[1] || t > ST[ns]) return -1
  lo = 1; hi = ns
  while (hi - lo > 1) { mid = int((lo + hi) / 2); if (ST[mid] <= t) lo = mid; else hi = mid }
  gap = ST[hi] - ST[lo]
  GAP = gap
  if (gap == 0) return SC[lo]
  return SC[lo] + (SC[hi] - SC[lo]) * (t - ST[lo]) / gap
}
BEGIN {
  if (tick_ns == "" || ncpu == "" || extra_ns == "" || maxgap_ns == "" || minwin == "") { print "ERROR missing -v variable" > "/dev/stderr"; bad = 1; exit 2 }
  if (tick_ns <= 0 || ncpu < 1 || extra_ns < 0 || maxgap_ns <= 0 || minwin < 1) { print "ERROR bad -v value" > "/dev/stderr"; bad = 1; exit 2 }
  nw = 0; ns = 0; badsamples = 0
}
FNR == 1 { fileno++ }
fileno == 1 && /ev=WINDOW/ {
  t = kv($0, "t"); a = kv($0, "a"); b = kv($0, "b"); c = kv($0, "c")
  if (t == "" || a == "" || b == "" || c == "") { badevents++; next }
  nw++; WT[nw] = t + 0; WA[nw] = a + 0; WB[nw] = b + 0; WC[nw] = c + 0
  next
}
fileno == 2 && /^S / {
  t = kv($0, "t"); cp = kv($0, "cpu")
  if (t == "" || cp == "") { badsamples++; next }
  ns++; ST[ns] = t + 0; SC[ns] = cp + 0
  if (ns > 1 && (ST[ns] < ST[ns - 1] || SC[ns] < SC[ns - 1])) badsamples++
  next
}
END {
  if (bad) exit 2
  if (badevents > 0 || badsamples > 0 || nw < 1 || ns < 2) {
    printf "SUMMARY unusable_input bad_events=%d bad_samples=%d windows=%d samples=%d\n", badevents, badsamples, nw, ns
    print "VERDICT_S2 INCONCLUSIVE (unusable input)"
    exit 2
  }
  incomplete = 0; outside = 0; undet = 0; agree = 0; disagree = 0; nev = 0; no = 0; maxd = 0
  for (k = 1; k <= nw; k++) {
    o = WA[k] - WB[k]; if (o < 0) o = 0; OV[++no] = o
    if (int(WC[k] / 1) % 2 == 1) { incomplete++; printf "W %d t=%.0f a=%.0f b=%.0f status=INCOMPLETE_EXCLUDED\n", k, WT[k], WA[k], WB[k]; continue }
    if (k == 1) { printf "W %d t=%.0f a=%.0f b=%.0f status=FIRST_WINDOW_NO_START_BOUNDARY\n", k, WT[k], WA[k], WB[k]; outside++; continue }
    i1 = interp(WT[k - 1]); g1 = GAP
    i2 = interp(WT[k]); g2 = GAP
    if (i1 < 0 || i2 < 0) { outside++; printf "W %d t=%.0f a=%.0f b=%.0f status=OUTSIDE_SAMPLES\n", k, WT[k], WA[k], WB[k]; continue }
    if (g1 > maxgap_ns || g2 > maxgap_ns) { undet++; printf "W %d t=%.0f a=%.0f b=%.0f indep_gap_ns=%.0f status=UNDETERMINED\n", k, WT[k], WA[k], WB[k], (g1 > g2 ? g1 : g2); continue }
    indep = i2 - i1
    d = WA[k] - indep; ad = d < 0 ? -d : d
    DD[++nev] = ad; if (ad > maxd) maxd = ad
    st = (ad <= tick_ns) ? "AGREE" : "DISAGREE"
    if (ad <= tick_ns) agree++; else disagree++
    printf "W %d t=%.0f a=%.0f b=%.0f indep=%.0f diff=%.0f status=%s\n", k, WT[k], WA[k], WB[k], indep, d, st
  }
  isort(OV, no); isort(DD, nev)
  limit = ncpu * (tick_ns + extra_ns)
  p99o = pct(OV, no, 99)
  printf "SUMMARY windows=%d incomplete=%d outside_or_first=%d undetermined=%d evaluable=%d agree=%d disagree=%d max_abs_diff_ns=%.0f p99_abs_diff_ns=%.0f\n", nw, incomplete, outside, undet, nev, agree, disagree, maxd, (nev > 0 ? pct(DD, nev, 99) : 0)
  printf "SUMMARY overshoot windows=%d p50=%.0f p95=%.0f p99=%.0f max=%.0f limit_ns=%.0f (ncpu=%d tick_ns=%d extra_ns=%d)\n", no, pct(OV, no, 50), pct(OV, no, 95), p99o, OV[no], limit, ncpu, tick_ns, extra_ns
  if (disagree > 0) va = "FAIL"
  else if (undet > 0 || nev < minwin) va = "INCONCLUSIVE"
  else va = "PASS"
  if (no < minwin) vo = "INCOMPLETE"
  else if (p99o <= limit) vo = "PASS"
  else vo = "FAIL"
  printf "VERDICT_ACCURACY %s (disagree=%d undetermined=%d evaluable=%d min=%d)\n", va, disagree, undet, nev, minwin
  printf "VERDICT_OVERSHOOT %s (p99=%.0f limit=%.0f)\n", vo, p99o, limit
  if (va == "FAIL" || vo == "FAIL") v = "FAIL"
  else if (va == "INCONCLUSIVE" || vo == "INCOMPLETE") v = "INCONCLUSIVE"
  else v = "PASS"
  printf "VERDICT_S2 %s\n", v
}
