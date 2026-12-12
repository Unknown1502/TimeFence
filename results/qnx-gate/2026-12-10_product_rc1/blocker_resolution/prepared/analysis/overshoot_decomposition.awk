# overshoot_decomposition.awk - READ-ONLY analysis of a governor event dump (frozen evidence is never modified; output goes to stdout).
# Splits the overshoot of every budgeted window into two parts using only the governor's own events:
#   pre-pulse  = PULSE.a  - PULSE.b   CPU time the member consumed beyond its budget BEFORE the daemon handled the budget pulse
#                                      (timer expiry lateness + pulse delivery + daemon scheduling + the clock read)
#   post-pulse = WINDOW.a - PULSE.a   CPU time the member consumed AFTER the pulse was handled and before the window ended
#                                      (enforcement latency: demotion / SIGSTOP taking effect, plus anything consumed after restore)
# A window is paired with the PULSE of the same partition that precedes it (highest seq below the WINDOW's, after the previous WINDOW).
# Windows with no PULSE (the member stayed within budget) are counted and left out. Values are raw (negative values are kept).
# This decomposes WHERE the overshoot accrued; it does not say WHY the pulse was late (that needs the TimeFence-free probes).
# usage: awk -f overshoot_decomposition.awk <events file>
function kv(line, key,   n, parts, i, p) { n = split(line, parts, " "); for (i = 1; i <= n; i++) { split(parts[i], p, "="); if (p[1] == key) return p[2] } return "" }
function isort(arr, n,   i, j, x) { for (i = 2; i <= n; i++) { x = arr[i]; j = i - 1; while (j >= 1 && arr[j] > x) { arr[j + 1] = arr[j]; j-- } arr[j + 1] = x } }
function pct(arr, n, p,   idx) { idx = int(n * p / 100); if (idx > n - 1) idx = n - 1; return arr[idx + 1] }
function stats(name, arr, n) {
  if (n == 0) { printf "%s n=0\n", name; return }
  isort(arr, n)
  printf "%s n=%d min=%.0f p50=%.0f p95=%.0f p99=%.0f max=%.0f\n", name, n, arr[1], pct(arr, n, 50), pct(arr, n, 95), pct(arr, n, 99), arr[n]
}
/ev=PULSE/ { part = kv($0, "part"); LP[part] = 1; PA[part] = kv($0, "a") + 0; PB[part] = kv($0, "b") + 0; PT[part] = kv($0, "t") + 0; next }
/ev=ENFORCE/ { part = kv($0, "part"); if (part in LP) { et = kv($0, "t") + 0; hd[++nh] = et - PT[part] } ; next }
/ev=WINDOW/ {
  part = kv($0, "part"); wa = kv($0, "a") + 0; wb = kv($0, "b") + 0
  total++
  if (part in LP) {
    paired++
    pre[paired] = PA[part] - PB[part]; post[paired] = wa - PA[part]; tot[paired] = wa - wb
    if (tot[paired] > 0 && pre[paired] >= 0) { share_sum += pre[paired] / tot[paired]; share_n++ }
    delete LP[part]
  } else { nopulse++ }
}
END {
  printf "windows=%d with_pulse=%d without_pulse=%d\n", total, paired, nopulse
  stats("pre_pulse_overshoot_ns ", pre, paired)
  stats("post_pulse_overshoot_ns", post, paired)
  stats("window_overshoot_ns    ", tot, paired)
  stats("pulse_to_enforce_handler_ns", hd, nh)
  if (share_n > 0) printf "mean_fraction_of_window_overshoot_accrued_before_the_pulse=%.4f (windows=%d)\n", share_sum / share_n, share_n
}
