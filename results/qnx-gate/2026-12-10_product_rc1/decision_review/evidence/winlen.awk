function kv(s, k,   r, m) { r = k "="; m = index(s, " " r); if (m == 0) return ""; s = substr(s, m + length(r) + 1); sub(/ .*/, "", s); return s }
/ev=WINDOW/ { t = kv($0,"t")+0; if (havew) { len=(t-lastw)/1e6; cls = haspulse ? "pulse" : "none"; n[cls]++; s[cls]+=len; if (len>15) lg[cls]++; c[cls]+=kv($0,"a")/1e6 } lastw=t; havew=1; haspulse=0; next }
/ev=JOIN/ { lastw=kv($0,"t")+0; havew=1; haspulse=0; next }
/ev=PULSE/ { haspulse=1; next }
END { for (k in n) printf "%-6s windows=%d mean_len_ms=%.2f frac_len_gt15ms=%.2f mean_consumed_ms=%.2f\n", k, n[k], s[k]/n[k], lg[k]/n[k], c[k]/n[k] }
