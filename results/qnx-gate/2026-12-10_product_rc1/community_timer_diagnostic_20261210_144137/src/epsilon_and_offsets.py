#!/usr/bin/env python3
"""epsilon = (t0 of sample i+1) - (receipt of sample i) for chained mono_pulse series, where t0 = target - interval.
It includes the per-sample printf/write and loop overhead of timer_diag (arming phase shift versus tickprobe.c).
Also lists guest-vs-host wall-clock offsets per run. Run: python -I epsilon_and_offsets.py <runs_dir> <out_file>"""
import os, re, sys, datetime
runs, out = sys.argv[1], sys.argv[2]
L = []
def med(v): s = sorted(v); return s[len(s)//2]
for name in sorted(os.listdir(runs)):
    p = os.path.join(runs, name, name + ".raw.txt")
    if not os.path.isfile(p): continue
    prev = {}
    eps = {}
    start_guest = None
    for line in open(p):
        if line.startswith("# start_realtime="):
            start_guest = re.search(r"start_realtime=(\S+)", line).group(1)
        if line.startswith("S mono_pulse"):
            f = line.split(); t, req, tgt, rx = f[1], int(f[3]), int(f[4]), int(f[5])
            if t in prev:
                eps.setdefault(t, []).append((tgt - req) - prev[t])
            prev[t] = rx
    hd = open(os.path.join(runs, name, "host_driver.txt")).read()
    hs = re.search(r"host_start_utc=(\S+)", hd).group(1)
    g = datetime.datetime.strptime(start_guest, "%Y-%m-%dT%H:%M:%S.%fZ")
    h = datetime.datetime.strptime(hs, "%Y-%m-%dT%H:%M:%SZ")
    off = (g - h).total_seconds()
    L.append("%-10s guest_start=%s host_driver_start=%s  guest_minus_host_s=%.1f (includes ssh connect latency of a few s)" % (name, start_guest, hs, off))
    for t, v in sorted(eps.items(), key=lambda kv: int(re.search(r"(\d+)us", kv[0]).group(1))):
        L.append("    %-20s epsilon_us  n=%d  min=%.0f  p50=%.0f  max=%.0f" % (t, len(v), min(v)/1e3, med(v)/1e3, max(v)/1e3))
open(out, "w").write("\n".join(L) + "\n")
print("\n".join(L[:14]))
