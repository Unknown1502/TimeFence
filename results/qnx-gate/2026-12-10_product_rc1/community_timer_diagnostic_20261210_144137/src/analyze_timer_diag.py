#!/usr/bin/env python3
"""Offline analysis of timer_diag raw logs (idle vs busy). Pure standard library. Run with: python -I analyze_timer_diag.py <runs_dir> <out_dir>

Metrics (each in its own clock domain; nothing is mixed):
  nanosleep_*   : mono_elapsed (CLOCK_MONOTONIC) and lateness = mono_elapsed - requested
  mono_pulse_*  : lateness = receipt_mono - target_mono   (absolute CLOCK_MONOTONIC expiry; SIGEV_PULSE)
  cpu_pulse_*   : cpu_overshoot = cpu_elapsed - budget  (process CPU clock, as in tickprobe.c); also mono_elapsed - budget
Statistics use the nearest-rank rule index = min(n-1, n*p//100), identical to the guest-side D lines (cross-checked).
Grid check (descriptive, NOT an acceptance criterion): per series, Rayleigh test of the receipt times modulo a trial period P in
[10.0, 10.8] ms; Bonferroni-style correction M = number of independent periods scanned = (0.8 ms)/(P^2/T). Only a result that is
consistent ACROSS series with different timer intervals is a grid fingerprint; one series alone can be a chain artifact
(each sample is armed right after the previous receipt, so an exact timer gives a periodic receipt train of period interval+latency).
"""
import json, math, os, re, sys

runs_dir, out_dir = sys.argv[1], sys.argv[2]
os.makedirs(out_dir, exist_ok=True)

def pct(v, p):
    s = sorted(v)
    return s[min(len(s) - 1, len(s) * p // 100)]

def stats(v):
    if not v:
        return None
    s = sorted(v)
    n = len(s)
    return {"n": n, "min": s[0], "p50": s[n // 2], "p95": s[min(n - 1, n * 95 // 100)], "p99": s[min(n - 1, n * 99 // 100)],
            "max": s[-1], "mean": sum(s) / n}

def parse(path):
    hdr, S, D = {}, [], {}
    for line in open(path, encoding="utf-8", errors="replace"):
        line = line.rstrip("\n")
        if line.startswith("# "):
            for kv in re.findall(r"(\w+)=(\S+)", line):
                hdr[kv[0]] = kv[1]
            if line.startswith("# ABORT") or "NOT_APPLICABLE" in line:
                hdr.setdefault("notes", []).append(line[2:])
        elif line.startswith("S "):
            f = line.split()
            S.append({"test": f[1], "idx": int(f[2]), "req": int(f[3]), "target": int(f[4]), "rx": int(f[5]),
                      "mono_el": int(f[6]), "cpu_el": int(f[7]), "status": f[8]})
        elif line.startswith("D "):
            m = re.match(r"D (\S+) n=(\d+)(?: min=(-?\d+) p50=(-?\d+) p95=(-?\d+) p99=(-?\d+) max=(-?\d+))? missed=(\d+)", line)
            if m:
                D[m.group(1)] = {"n": int(m.group(2)), "min": m.group(3), "p50": m.group(4), "p95": m.group(5), "p99": m.group(6),
                                 "max": m.group(7), "missed": int(m.group(8))}
    return hdr, S, D

def metric_series(S):
    """-> {series_name: {metric_name: [values]}} plus raw rows by series"""
    out, rows = {}, {}
    for r in S:
        if r["status"] != "OK":
            continue
        t = r["test"]
        rows.setdefault(t, []).append(r)
        m = out.setdefault(t, {})
        if t.startswith("nanosleep"):
            m.setdefault("mono_elapsed", []).append(r["mono_el"])
            m.setdefault("lateness", []).append(r["mono_el"] - r["req"])
        elif t.startswith("mono_pulse"):
            m.setdefault("lateness", []).append(r["rx"] - r["target"])
        elif t.startswith("cpu_pulse"):
            m.setdefault("cpu_overshoot", []).append(r["cpu_el"] - r["req"])
            m.setdefault("mono_elapsed_minus_budget", []).append(r["mono_el"] - r["req"])
    return out, rows

def guest_metric_for_D(t, m):
    """the metric the guest-side D line summarises"""
    if t.startswith("nanosleep"):
        return "mono_elapsed", t + "_mono_elapsed"
    if t.startswith("mono_pulse"):
        return "lateness", t + "_lateness_receipt_minus_target"
    return "cpu_overshoot", t + "_cpu_overshoot_cpuelapsed_minus_budget"

def rayleigh_scan(times_ms, lo=10.0, hi=10.8, step=0.001):
    n = len(times_ms)
    if n < 10:
        return None
    T = times_ms[-1] - times_ms[0]
    best = (0.0, lo, 0.0)
    P = lo
    while P <= hi + 1e-9:
        c = s = 0.0
        w = 2 * math.pi / P
        for t in times_ms:
            a = w * t
            c += math.cos(a)
            s += math.sin(a)
        R = math.hypot(c, s) / n
        if R > best[0]:
            best = (R, P, math.atan2(s, c))
        P += step
    R, P, ph = best
    width = P * P / T if T > 0 else 1.0
    M = max(1.0, (hi - lo) / width)
    p_raw = math.exp(-n * R * R)
    return {"N": n, "T_ms": round(T, 1), "best_P_ms": round(P, 4), "R": round(R, 4), "p_corrected": min(1.0, p_raw * M), "M": round(M, 1),
            "phase_rad": ph}

def grid_residual(rows, P, phase_rad, tol_ms=0.2):
    """for mono_pulse/nanosleep series: is the receipt the first fitted grid point at/after target? (in-sample)"""
    ok = tot = 0
    for r in rows:
        t_rx = r["rx"] / 1e6
        t_tg = r["target"] / 1e6
        phi = phase_rad / (2 * math.pi) * P  # grid points at t = phi + kP
        k = math.ceil((t_tg - phi) / P)
        g = phi + k * P
        tot += 1
        if abs(t_rx - g) <= tol_ms:
            ok += 1
    return ok / tot if tot else None

runs = sorted(d for d in os.listdir(runs_dir) if os.path.isfile(os.path.join(runs_dir, d, d + ".raw.txt")))
res = {"runs": {}, "conditions": {}}
mismatch = []
for name in runs:
    hdr, S, D = parse(os.path.join(runs_dir, name, name + ".raw.txt"))
    ser, rows = metric_series(S)
    r = {"header": hdr, "series": {}, "grid": {}}
    for t, mets in ser.items():
        r["series"][t] = {k: stats(v) for k, v in mets.items()}
        mk, dname = guest_metric_for_D(t, mets)
        g = D.get(dname)
        a = r["series"][t].get(mk)
        if g and a:
            for key in ("min", "p50", "p95", "p99", "max"):
                if int(g[key]) != a[key]:
                    mismatch.append((name, t, key, g[key], a[key]))
        else:
            mismatch.append((name, t, "missing D or series", bool(g), bool(a)))
    for t, rs in rows.items():
        if t.startswith("cpu_pulse") and False:
            continue
        times = [x["rx"] / 1e6 for x in rs]
        gf = rayleigh_scan(times)
        if gf:
            gf["grid_hit_fraction_in_sample"] = grid_residual(rs, gf["best_P_ms"], gf["phase_rad"]) if not t.startswith("cpu_pulse") else None
            r["grid"][t] = gf
    r["harness_overhead"] = {k: D[k] for k in D if k.startswith("harness_overhead")}
    res["runs"][name] = r

def cond(name):
    return "idle" if name.startswith("idle") else "busy"

# pooled per condition
for c in ("idle", "busy"):
    pooled = {}
    for name in runs:
        if cond(name) != c:
            continue
        hdr, S, D = parse(os.path.join(runs_dir, name, name + ".raw.txt"))
        ser, _ = metric_series(S)
        for t, mets in ser.items():
            for k, v in mets.items():
                pooled.setdefault(t, {}).setdefault(k, []).extend(v)
    cuts = {}
    res["conditions"][c] = {"pooled": {}, "descriptive_cut_shares": {}}
    for t, mets in pooled.items():
        res["conditions"][c]["pooled"][t] = {k: stats(v) for k, v in mets.items()}
        key = "lateness" if "lateness" in mets else "cpu_overshoot"
        v = mets[key]
        res["conditions"][c]["descriptive_cut_shares"][t] = {
            "metric": key, "n": len(v),
            "ge_1.5ms": round(sum(1 for x in v if x >= 1.5e6) / len(v), 4),
            "ge_5ms": round(sum(1 for x in v if x >= 5e6) / len(v), 4),
            "ge_9ms": round(sum(1 for x in v if x >= 9e6) / len(v), 4)}
res["guest_vs_offline_stat_mismatches"] = mismatch
json.dump(res, open(os.path.join(out_dir, "results.json"), "w"), indent=1, default=str)

def ms(x):
    return "%8.3f" % (x / 1e6)

L = []
L.append("# timer_diag statistics (ms). Source: raw guest logs, recomputed offline. Cross-check vs guest D lines mismatches: %d" % len(mismatch))
for m in mismatch[:10]:
    L.append("  MISMATCH %s" % (m,))
L.append("")
for c in ("idle", "busy"):
    L.append("## Condition %s: pooled over 3 repetitions" % c.upper())
    L.append("%-34s %-28s %5s %8s %8s %8s %8s %8s" % ("series", "metric", "n", "min", "p50", "p95", "p99", "max"))
    for t in sorted(res["conditions"][c]["pooled"], key=lambda x: (x.split("_")[0] != "nanosleep", x.split("_")[0], int(re.search(r"(\d+)us", x).group(1)))):
        for k, s in res["conditions"][c]["pooled"][t].items():
            if k in ("mono_elapsed",) and t.startswith("nanosleep"):
                pass
            L.append("%-34s %-28s %5d %s %s %s %s %s" % (t, k, s["n"], ms(s["min"]), ms(s["p50"]), ms(s["p95"]), ms(s["p99"]), ms(s["max"])))
    L.append("")
L.append("## Per-repetition p50 / p99 / max of the primary metric (ms)")
L.append("%-34s %-10s %s" % ("series", "condition", "rep1 p50/p99/max | rep2 | rep3"))
allseries = sorted({t for n in runs for t in res["runs"][n]["series"]}, key=lambda x: (x.split("_")[0] != "nanosleep", x.split("_")[0], int(re.search(r"(\d+)us", x).group(1))))
for t in allseries:
    for c in ("idle", "busy"):
        cells = []
        for rep in (1, 2, 3):
            nm = "%s_rep%d" % (c, rep)
            s = res["runs"].get(nm, {}).get("series", {}).get(t)
            if not s:
                cells.append("n/a")
                continue
            k = "lateness" if "lateness" in s else "cpu_overshoot"
            x = s[k]
            cells.append("%.2f/%.2f/%.2f" % (x["p50"] / 1e6, x["p99"] / 1e6, x["max"] / 1e6))
        L.append("%-34s %-10s %s" % (t, c, " | ".join(cells)))
L.append("")
L.append("## Descriptive cut shares (NOT acceptance criteria): share of samples with lateness >= 1.5 / 5 / 9 ms")
for c in ("idle", "busy"):
    for t, d in res["conditions"][c]["descriptive_cut_shares"].items():
        L.append("%-6s %-34s n=%4d  >=1.5ms %.3f  >=5ms %.3f  >=9ms %.3f  (%s)" % (c, t, d["n"], d["ge_1.5ms"], d["ge_5ms"], d["ge_9ms"], d["metric"]))
L.append("")
L.append("## Harness overhead (back-to-back clock reads, ns)")
for name in runs:
    for k, d in res["runs"][name]["harness_overhead"].items():
        L.append("%-10s %-40s n=%s p50=%s p99=%s max=%s" % (name, k, d["n"], d["p50"], d["p99"], d["max"]))
open(os.path.join(out_dir, "statistics.txt"), "w").write("\n".join(L) + "\n")

G = ["# Grid check per series (Rayleigh, P in [10.0, 10.8] ms). R = mean resultant length of receipt phases; p is Bonferroni-style corrected.",
     "# Descriptive only. A grid fingerprint needs a consistent best P across series with DIFFERENT intervals; a single series can be a chain artifact.",
     "%-10s %-24s %4s %7s %9s %7s %10s %10s" % ("run", "series", "N", "T_ms", "best_P_ms", "R", "p_corr", "hit_frac")]
for name in runs:
    for t in sorted(res["runs"][name]["grid"], key=lambda x: (x.split("_")[0], int(re.search(r"(\d+)us", x).group(1)))):
        g = res["runs"][name]["grid"][t]
        hf = g.get("grid_hit_fraction_in_sample")
        G.append("%-10s %-24s %4d %7.0f %9.4f %7.4f %10.2e %10s" % (name, t, g["N"], g["T_ms"], g["best_P_ms"], g["R"], g["p_corrected"], ("%.3f" % hf) if hf is not None else "n/a"))
open(os.path.join(out_dir, "grid_check.txt"), "w").write("\n".join(G) + "\n")
print("OK runs=%d mismatches=%d" % (len(runs), len(mismatch)))
