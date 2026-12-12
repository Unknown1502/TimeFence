#!/usr/bin/env python3
import csv
import pathlib
import sys


ROOT = pathlib.Path(__file__).resolve().parents[1]
REPO = ROOT.parent
LEDGER = REPO / "results/qnx-gate/2026-12-10_product_rc1/timefence_root_cause_resolution/PER_WINDOW_EVENT_LEDGER.csv"
PROBE = REPO / "results/qnx-gate/2026-12-10_product_rc1/controlled_timer_isolation_20261211/timer_rearm_probe_raw_v3.log"


def nearest_rank(values, percentile):
    ordered = sorted(values)
    index = max(0, (len(ordered) * percentile + 99) // 100 - 1)
    return ordered[index]


def load_late_rearm_samples():
    rearm_budgets = {}
    late_excess = {}
    with PROBE.open(newline="", encoding="utf-8") as source:
        for fields in csv.reader(source):
            if fields and fields[0] == "SAMPLE" and len(fields) > 5 and fields[5] == "1":
                key = (fields[1], fields[2], fields[4])
                rearm_budgets[key] = int(fields[3]) * 1_000_000
            elif fields and fields[0] == "EVENT" and len(fields) > 10 \
                    and fields[1] == "EXPSTATUS_PRE_REARM" \
                    and fields[8] == "-1" and int(fields[10]) > 0:
                key = (fields[2], fields[3], fields[4])
                late_excess[key] = int(fields[10])
    late = [
        (excess, rearm_budgets[key])
        for key, excess in late_excess.items()
        if key in rearm_budgets
    ]
    return len(rearm_budgets), late


def main():
    with LEDGER.open(newline="", encoding="utf-8") as source:
        ledger = list(csv.DictReader(source))
    no_pulse = [r for r in ledger if r["classification"] == "NO_PULSE_NO_ENFORCE"]
    total = len(ledger)

    rearm_count, late = load_late_rearm_samples()
    if rearm_count != 240 or len(late) != 107:
        raise SystemExit(
            "frozen probe shape mismatch: expected 240 rearm rows and 107 late/not-expired rows; "
            f"got {rearm_count} and {len(late)}"
        )

    late_excess = [excess for excess, _budget in late]
    postponement = [excess + budget for excess, budget in late]

    incidence = len(late_excess) / rearm_count
    illustrative_recovered = round(len(no_pulse) * incidence)
    illustrative_remaining = len(no_pulse) - illustrative_recovered

    print("HOST REPLAY ONLY — not a QNX acceptance run.")
    print(f"Frozen rearm probe: {len(late_excess)}/{rearm_count} late-clock + not-expired cases "
          f"({incidence * 100:.2f}%).")
    print("Candidate policy replay: preserve the existing absolute process-CPU deadline when a "
          "roll requests a later one.")
    print(f"Counterfactual branch replay: {len(late)} measured later-deadline moves would be "
          "skipped by the candidate invariant;")
    print(f"  relative rearm would move the requested expiry later by "
          f"p50={nearest_rank(postponement, 50) / 1e6:.3f} ms, "
          f"p95={nearest_rank(postponement, 95) / 1e6:.3f} ms, "
          f"max={max(postponement) / 1e6:.3f} ms; candidate preserves the existing deadline.")
    print(f"Mechanical result: {len(late)} measured deadline postponements avoided; "
          "0/107 candidate deadlines moved later.")
    print("CPU-clock excess past the prior deadline in those trials: "
          f"p50={nearest_rank(late_excess, 50) / 1e6:.3f} ms, "
          f"p95={nearest_rank(late_excess, 95) / 1e6:.3f} ms, "
          f"max={max(late_excess) / 1e6:.3f} ms.")
    print(f"Frozen event ledger: {len(no_pulse)}/{total} windows have no PULSE and no ENFORCE "
          f"({len(no_pulse) * 1000 / total:.1f} per-mille of ledger windows).")
    print("Exact recovered ledger windows and official S1 victim-miss permille are NOT "
          "identifiable: the frozen ledger has no arm deadline, expiry-status, or timer-generation "
          "fields to join against the 107 probe cases.")
    print("Assumption-only illustration (not a replay result): if the probe's 107/240 incidence "
          "were representative of all no-pulse windows, about "
          f"{illustrative_recovered}/{len(no_pulse)} ({illustrative_recovered * 1000 / total:.1f} "
          "ledger permille) would be eligible; the residual would be "
          f"{illustrative_remaining}/{total} ({illustrative_remaining * 1000 / total:.1f} "
          "ledger permille). This does not predict actual pulse delivery or S1 victim misses.")
    print("Official frozen S1 remains adaptive 884–904 permille and hard 881–897 permille; "
          "candidate impact is unmeasured.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError) as error:
        print(f"replay error: {error}", file=sys.stderr)
        raise SystemExit(1)
