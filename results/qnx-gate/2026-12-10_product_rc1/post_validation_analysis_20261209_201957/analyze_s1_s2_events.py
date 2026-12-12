#!/usr/bin/env python3
"""Offline analysis of the frozen three-run evidence (reads only; writes only to the analysis directory).
Usage: analyze_s1_s2_events.py <evidence_dir> <out_dir>
Event line: seq=N t=<CLOCK_MONOTONIC ns at emit> ev=KIND part=P pid=PID err=E a=A b=B c=C
Facts derived here (never assumptions):
  PULSE   a=consumed_ns (partition CPU used in this window when the budget pulse was handled), b=budget_ns
  WINDOW  a=consumed_ns, b=budget_ns, emitted when the window deadline timer was handled
  ENFORCE emitted after PULSE (or after the window roll) when demotion/SIGSTOP was applied
"""
import sys, os, re, math, glob, statistics as st

ev_dir, out_dir = sys.argv[1], sys.argv[2]
KV = re.compile(r'(\w+)=(\S+)')

def load(path):
    rows = []
    with open(path, errors='replace') as f:
        for line in f:
            d = dict(KV.findall(line))
            if 'seq' in d and 'ev' in d and 't' in d:
                rows.append({'seq': int(d['seq']), 't': int(d['t']), 'ev': d['ev'], 'pid': int(d.get('pid', 0)),
                             'a': int(d.get('a', 0)), 'b': int(d.get('b', 0)), 'c': int(d.get('c', 0))})
    return rows

def pct(v, p):
    if not v: return None
    s = sorted(v); i = min(len(s) - 1, max(0, int(len(s) * p / 100 + 0.5) - 1)); return s[i]

def dist(v):
    if not v: return 'n=0'
    return 'n=%d min=%.3f p50=%.3f p90=%.3f p99=%.3f max=%.3f (ms)' % (
        len(v), min(v) / 1e6, pct(v, 50) / 1e6, pct(v, 90) / 1e6, pct(v, 99) / 1e6, max(v) / 1e6)

def rayleigh(ts, lo_ms, hi_ms, step_ms):
    best = (0, 0)
    p = lo_ms
    while p <= hi_ms:
        P = p * 1e6
        c = sum(math.cos(2 * math.pi * (t % P) / P) for t in ts)
        s = sum(math.sin(2 * math.pi * (t % P) / P) for t in ts)
        R = math.hypot(c, s) / len(ts)
        if R > best[0]: best = (R, p)
        p += step_ms
    return best

out = []
def w(s=''):
    print(s); out.append(s)

SCEN = ['s1_adaptive_10ms', 's1_hard_10ms', 's1_adaptive_100ms', 's1_hard_100ms', 's2_hard', 's3_adaptive', 's3_hard',
        's10_20ms', 's10_50ms', 's10_100ms', 's10_200ms']
for run in ('run1', 'run2', 'run3'):
    base = glob.glob(os.path.join(ev_dir, run, 'suite_*'))[0]  # the harness tags every run's guest dir 'suite_run1'
    w('=' * 100)
    w('RUN ' + run)
    for sc in SCEN:
        p = os.path.join(base, sc + '.events')
        if not os.path.exists(p): continue
        rows = load(p)
        if not rows: continue
        windows = [r for r in rows if r['ev'] == 'WINDOW']
        pulses = [r for r in rows if r['ev'] == 'PULSE']
        win_ns = None
        cr = [r for r in rows if r['ev'] == 'CREATE']
        if cr: win_ns = cr[0]['b']; bud_ns = cr[0]['a'] * cr[0]['b'] // 10000
        w('--- %s window=%.0f ms budget=%.2f ms' % (sc, win_ns / 1e6, bud_ns / 1e6))
        # fraction of windows in which a pulse was handled
        late = [r['a'] - r['b'] for r in pulses]
        w('  windows=%d pulses=%d  pulses/window=%.3f' % (len(windows), len(pulses), len(pulses) / max(1, len(windows))))
        w('  pulse lateness (consumed-at-pulse minus budget): ' + dist([x for x in late]))
        w('    early pulses (consumed < budget): %d' % sum(1 for x in late if x < 0))
        ov = [max(0, r['a'] - r['b']) for r in windows]
        w('  window overshoot (consumed-at-roll minus budget): ' + dist(ov))
        # spacing between consecutive WINDOW events minus nominal window
        sp = [windows[i]['t'] - windows[i - 1]['t'] - win_ns for i in range(1, len(windows))]
        w('  WINDOW spacing minus nominal window (deadline timer lateness incl. roll drift): ' + dist([x for x in sp if x >= 0]))
        # governor processing latency: PULSE ts -> next ENFORCE ts
        lat = []
        for i, r in enumerate(rows[:-1]):
            if r['ev'] == 'PULSE' and rows[i + 1]['ev'] == 'ENFORCE':
                lat.append(rows[i + 1]['t'] - r['t'])
        if lat: w('  PULSE->ENFORCE event timestamp gap (governor processing incl. demote/stop): ' + dist(lat))
        # pulse time since previous window roll
        since = []
        last_roll = None
        for r in rows:
            if r['ev'] in ('WINDOW', 'JOIN'): last_roll = r['t']
            elif r['ev'] == 'PULSE' and last_roll is not None: since.append(r['t'] - last_roll)
        if since: w('  PULSE arrival after window start: ' + dist(since))
        if len(pulses) >= 30:
            R, P = rayleigh([r['t'] for r in pulses], 5.0, 25.0, 0.01)
            Rw, Pw = rayleigh([r['t'] for r in windows], 5.0, 25.0, 0.01) if len(windows) >= 30 else (0, 0)
            w('  periodicity of PULSE timestamps: best period %.2f ms resultant length R=%.3f (N=%d; R>%.2f is p<0.001 under uniform phase)' % (
                P, R, len(pulses), math.sqrt(-math.log(0.001) / len(pulses))))
            w('  periodicity of WINDOW timestamps: best period %.2f ms R=%.3f (N=%d)' % (Pw, Rw, len(windows)))
open(os.path.join(out_dir, '10_event_statistics.txt'), 'w').write('\n'.join(out) + '\n')
