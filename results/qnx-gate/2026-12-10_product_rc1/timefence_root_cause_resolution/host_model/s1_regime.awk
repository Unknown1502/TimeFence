# Read-only analysis of a FROZEN governor event log (e.g. s1_hard_10ms.events). Prints, per file:
#   windows, share of windows that contain an ENFORCE, mean consumed per window, CPU share, window-interval percentiles.
# Usage: awk -v name=LABEL -f s1_regime.awk FILE.events        (the input is never modified)
/ev=PULSE/   { pulse = 1 }
/ev=ENFORCE/ { enf = 1 }
/ev=WINDOW/ {
    split($2, tt, "="); t = tt[2] + 0
    split($7, aa, "="); a = aa[2] + 0
    if (havet) {
        iv[n] = t - prevt
        n++
        sumcons += a
        sumiv += (t - prevt)
        if (enf) { enfw++ }
        if (!pulse) { nopulse++ }
    }
    prevt = t; havet = 1; pulse = 0; enf = 0
}
END {
    m = asort(iv, s)
    printf "%s: windows=%d with_ENFORCE=%d (%.1f%%) without_PULSE=%d (%.1f%%) mean_consumed=%.2f ms cpu_share=%.1f%% interval_ms p10=%.2f p50=%.2f p90=%.2f max=%.2f\n",
           name, n, enfw, 100 * enfw / n, nopulse, 100 * nopulse / n, sumcons / n / 1e6, 100 * sumcons / sumiv,
           s[int(m * 0.1) + 1] / 1e6, s[int(m * 0.5) + 1] / 1e6, s[int(m * 0.9) + 1] / 1e6, s[m] / 1e6
}
