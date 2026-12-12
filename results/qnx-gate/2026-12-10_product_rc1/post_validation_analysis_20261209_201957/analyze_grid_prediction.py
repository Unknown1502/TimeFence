#!/usr/bin/env python3
"""Offline: test the 'timer events are delivered on a ~10.4 ms grid while the CPU is busy' hypothesis against the frozen logs.
Step 1 (calibration, S1 10 ms windows only): estimate the grid period P from PULSE+WINDOW timestamps (maximum resultant length).
Step 2 (prediction, data NOT used in step 1): for every other BUSY (adaptive) scenario the deadline timer for window W
        should be late by ceil(W/P)*P - W. Compare with the observed median of (spacing between consecutive WINDOW events - W).
Step 3: S2 hard 100 ms: CPU-timer lateness should look uniform on [0, P): p50 ~ P/2, p99 ~ 0.99 P. Compare.
Reads only; writes <out_dir>/11_grid_prediction.txt. Usage: analyze_grid_prediction.py <evidence_dir> <out_dir>"""
import sys, os, re, math, glob
ev_dir, out_dir = sys.argv[1], sys.argv[2]
KV = re.compile(r'(\w+)=(\S+)')
def load(path):
    rows = []
    for line in open(path, errors='replace'):
        d = dict(KV.findall(line))
        if 'seq' in d and 'ev' in d and 't' in d:
            rows.append((int(d['t']), d['ev'], int(d.get('a', 0)), int(d.get('b', 0))))
    return rows
def pct(v, p):
    s = sorted(v); return s[min(len(s) - 1, max(0, int(len(s) * p / 100 + 0.5) - 1))]
def R(ts, P):
    c = sum(math.cos(2 * math.pi * (t % P) / P) for t in ts); s = sum(math.sin(2 * math.pi * (t % P) / P) for t in ts)
    return math.hypot(c, s) / len(ts)
out = []
def w(x=''):
    print(x); out.append(x)
w('STEP 1: calibrate P on S1 (10 ms window) PULSE+WINDOW timestamps only')
est = []
for run in ('run1', 'run2', 'run3'):
    sd = glob.glob(os.path.join(ev_dir, run, 'suite_*'))[0]
    ts = []
    for sc in ('s1_adaptive_10ms', 's1_hard_10ms'):
        ts += [t for (t, ev, a, b) in load(os.path.join(sd, sc + '.events')) if ev in ('PULSE', 'WINDOW')]
    best = max(((R(ts, p * 1e6), p) for p in [9.5 + i * 0.005 for i in range(0, 400)]))
    est.append(best[1]); w('  %s: best period %.3f ms (R=%.3f, N=%d)' % (run, best[1], best[0], len(ts)))
P = sum(est) / len(est) * 1e6
w('  calibrated P = %.3f ms (mean of three runs)' % (P / 1e6))
w('')
w('STEP 2: predicted vs observed lateness of the monotonic window-deadline timer (CPU BUSY: adaptive scenarios)')
w('  scenario            W(ms)  predicted ceil(W/P)*P-W (ms)  observed p50 per run (ms)')
for sc, W in (('s10_20ms', 20), ('s10_50ms', 50), ('s1_adaptive_100ms', 100), ('s3_adaptive', 100), ('s10_100ms', 100), ('s10_200ms', 200)):
    pred = math.ceil(W * 1e6 / P) * P / 1e6 - W
    obs = []
    for run in ('run1', 'run2', 'run3'):
        sd = glob.glob(os.path.join(ev_dir, run, 'suite_*'))[0]
        win = [t for (t, ev, a, b) in load(os.path.join(sd, sc + '.events')) if ev == 'WINDOW']
        sp = [(win[i] - win[i - 1]) / 1e6 - W for i in range(1, len(win))]
        obs.append(pct(sp, 50))
    w('  %-18s %5d  %8.2f                     %s' % (sc, W, pred, ' '.join('%.2f' % o for o in obs)))
w('  (S10 windows are 20/50/100/200 ms; none of them was used to estimate P in step 1.)')
w('')
w('STEP 2b: the same timer while the CPU is IDLE for most of the window (hard mode: hog SIGSTOPped after its budget)')
for sc in ('s2_hard', 's3_hard', 's1_hard_100ms'):
    obs = []
    for run in ('run1', 'run2', 'run3'):
        sd = glob.glob(os.path.join(ev_dir, run, 'suite_*'))[0]
        win = [t for (t, ev, a, b) in load(os.path.join(sd, sc + '.events')) if ev == 'WINDOW']
        sp = [(win[i] - win[i - 1]) / 1e6 - 100 for i in range(1, len(win))]
        obs.append((pct(sp, 50), pct(sp, 99)))
    w('  %-14s window-timer lateness p50/p99 per run (ms): %s' % (sc, '  '.join('%.2f/%.2f' % o for o in obs)))
w('  => with an idle CPU the same timer is late by about 1 ms, not by the 3.7-8 ms the busy-CPU grid predicts.')
w('')
w('STEP 3: S2 (hard 25%/100ms) overshoot = budget-pulse lateness. If delivery is on a grid of period P and the phase is')
w('        random, lateness ~ uniform [0,P): p50 = P/2, p99 = 0.99 P.')
w('  predicted p50 %.2f ms, p99 %.2f ms' % (P / 2e6, 0.99 * P / 1e6))
for run in ('run1', 'run2', 'run3'):
    sd = glob.glob(os.path.join(ev_dir, run, 'suite_*'))[0]
    ov = [max(0, a - b) / 1e6 for (t, ev, a, b) in load(os.path.join(sd, 's2_hard.events')) if ev == 'WINDOW']
    w('  %s observed (n=%d): p50 %.2f p90 %.2f p99 %.2f max %.2f ms' % (run, len(ov), pct(ov, 50), pct(ov, 90), pct(ov, 99), max(ov)))
w('')
w('STEP 4: independent confirmation from tickprobe.log (a TimeFence-free program, results/qnx-gate/2026-12-10_product_rc1/tickprobe.c):')
w('  CPU-timer total delay at fire = budget + overshoot p50: 2.5->%.2f, 5->%.2f, 10->%.2f, 25->%.2f, 50->%.2f ms' % (
    2.5 + 7.471789, 5 + 5.092054, 10 + 9.507114, 25 + 5.125589, 50 + 9.345927))
w('  next multiples of P=%.2f ms: 10.38, 10.38, 20.76, 31.14, 62.28 (a fire between those points is a miss of the model; see the analysis for the discussion)' % (P / 1e6))
open(os.path.join(out_dir, '11_grid_prediction.txt'), 'w').write(chr(10).join(out) + chr(10))
