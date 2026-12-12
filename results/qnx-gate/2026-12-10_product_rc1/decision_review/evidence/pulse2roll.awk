function kv(s, k,   r, m) { r = k "="; m = index(s, " " r); if (m == 0) return ""; s = substr(s, m + length(r) + 1); sub(/ .*/, "", s); return s }
function srt(arr, n,   i, j, x) { for (i = 2; i <= n; i++) { x = arr[i]; j = i - 1; while (j >= 1 && arr[j] > x) { arr[j+1] = arr[j]; j-- } arr[j+1] = x } }
function q(arr, n, p,   i) { i = int(n * p / 100 + 0.5); if (i < 1) i = 1; if (i > n) i = n; return arr[i] }
/ev=WINDOW/ { t = kv($0,"t")+0; if (havew && haspulse) { n++; G[n]=(t-pt)/1e6; A[n]=(pt-lastw)/1e6; W[n]=(t-lastw)/1e6 } lastw=t; havew=1; haspulse=0; next }
/ev=JOIN/ { lastw=kv($0,"t")+0; havew=1; haspulse=0; next }
/ev=PULSE/ { haspulse=1; pt=kv($0,"t")+0; next }
END { srt(G,n); srt(A,n); srt(W,n)
  printf "pulse windows=%d | PULSE->WINDOW(roll) gap ms: p10=%.2f p50=%.2f p90=%.2f | arm->PULSE ms: p10=%.2f p50=%.2f p90=%.2f | window len ms: p10=%.2f p50=%.2f p90=%.2f\n", n, q(G,n,10),q(G,n,50),q(G,n,90), q(A,n,10),q(A,n,50),q(A,n,90), q(W,n,10),q(W,n,50),q(W,n,90) }
