# Host-only, read-only analysis of a frozen TimeFence event log (seq=.. t=.. ev=.. a=.. b=.. c=..).
# Window k = the interval ending at WINDOW event k. A window "has a pulse" if a PULSE event precedes its WINDOW (after the previous WINDOW).
# Outputs: windows, windows with pulse, transitions, delay (previous WINDOW -> PULSE) and lateness at pulse (PULSE.a - PULSE.b, CPU-time ns).
function kv(s, k,   r, m) { r = k "="; m = index(s, " " r); if (m == 0) return ""; s = substr(s, m + length(r) + 1); sub(/ .*/, "", s); return s }
/ev=WINDOW/ {
  t = kv($0, "t") + 0
  if (havew) {
    nw++
    hp = haspulse ? 1 : 0
    H[nw] = hp
    if (hp) { np++; D[np] = pdelay; L[np] = plate; PREVH[np] = (nw > 1) ? H[nw-1] : -1 }
    if (nw > 1) { tr[H[nw-1] "" hp]++ }
    wl[nw] = t - lastw
  }
  lastw = t; havew = 1; haspulse = 0; next
}
/ev=JOIN/ { lastw = kv($0, "t") + 0; havew = 1; haspulse = 0; next }
/ev=PULSE/ {
  if (havew) { haspulse = 1; pdelay = (kv($0, "t") + 0) - lastw; plate = (kv($0, "a") + 0) - (kv($0, "b") + 0) }
  next
}
function srt(arr, n,   i, j, x) { for (i = 2; i <= n; i++) { x = arr[i]; j = i - 1; while (j >= 1 && arr[j] > x) { arr[j+1] = arr[j]; j-- } arr[j+1] = x } }
function q(arr, n, p,   i) { i = int(n * p / 100 + 0.5); if (i < 1) i = 1; if (i > n) i = n; return arr[i] }
END {
  printf "windows=%d with_pulse=%d (%.1f%%)\n", nw, np, 100.0 * np / nw
  printf "transitions prev->this (1=pulse,0=none): 00=%d 01=%d 10=%d 11=%d\n", tr["00"], tr["01"], tr["10"], tr["11"]
  p_after1 = (tr["10"] + tr["11"]) ? tr["11"] / (tr["10"] + tr["11"]) : -1
  p_after0 = (tr["00"] + tr["01"]) ? tr["01"] / (tr["00"] + tr["01"]) : -1
  printf "P(pulse | prev window had pulse)=%.3f   P(pulse | prev window had none)=%.3f\n", p_after1, p_after0
  for (i = 1; i <= np; i++) { d[i] = D[i]; l[i] = L[i] }
  srt(d, np); srt(l, np)
  printf "pulse delay from previous roll (ms): p10=%.2f p50=%.2f p90=%.2f max=%.2f\n", q(d,np,10)/1e6, q(d,np,50)/1e6, q(d,np,90)/1e6, d[np]/1e6
  printf "CPU-time lateness at pulse a-b (ms): p10=%.2f p50=%.2f p90=%.2f max=%.2f\n", q(l,np,10)/1e6, q(l,np,50)/1e6, q(l,np,90)/1e6, l[np]/1e6
  for (i = 1; i <= nw; i++) w[i] = wl[i]
  srt(w, nw)
  printf "window length (ms): p10=%.2f p50=%.2f p90=%.2f max=%.2f\n", q(w,nw,10)/1e6, q(w,nw,50)/1e6, q(w,nw,90)/1e6, w[nw]/1e6
  # run lengths of consecutive no-pulse windows
  run = 0; maxrun = 0; nruns = 0
  for (i = 1; i <= nw; i++) { if (!H[i]) { run++ } else { if (run > 0) { nruns++; sumrun += run; if (run > maxrun) maxrun = run } run = 0 } }
  if (run > 0) { nruns++; sumrun += run; if (run > maxrun) maxrun = run }
  printf "no-pulse runs=%d mean_len=%.2f max_len=%d\n", nruns, nruns ? sumrun / nruns : 0, maxrun
}
