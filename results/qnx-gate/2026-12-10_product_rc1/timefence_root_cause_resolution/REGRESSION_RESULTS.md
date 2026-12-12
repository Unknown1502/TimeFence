# Regression and mutation results

## This investigation

No production or test source was changed, so no new candidate regression suite, strict compile, mutation run, or acceptance run was performed. This is intentional: no specific source defect has been established, and the task forbids guest acceptance testing. The generated `PER_WINDOW_EVENT_LEDGER.csv` is a read-only derivative of frozen event logs; it does not alter them.

## Existing baseline evidence (inherited, not rerun here)

The prior host validation record reports:

| Validation | Recorded result | Scope |
|---|---|---|
| `make test` | 58,903,147 checks, zero failures | Host tests against the existing source |
| Governor mutation check | 44 mutants; 42 killed, 2 equivalent, 0 survived, 0 invalid | Existing governor logic |
| Host model self-test | 20 checks, zero failures | Deterministic host model, not QNX/VirtualBox |
| Host model mutation check | 10 mutants; 9 killed, 1 expected survivor | Model, not product acceptance |
| Core/model comparison | Exact on M0/M4/M6; M5 S2 within 70 us | Host simulation cross-validation |

Source of these records: [HOST_VALIDATION.md](./HOST_VALIDATION.md), [MODEL_RESULTS.md](./MODEL_RESULTS.md). They are cited as historical baseline evidence only; no command was run in this task to refresh them.

## Acceptance evidence (frozen, still failing)

| Criterion | Frozen measurement | Threshold | Result |
|---|---:|---:|---|
| Adaptive S1 | 884, 902, 904 permille | <=10 | FAIL all three |
| Hard S1 | 895, 881, 897 permille | <=10 | FAIL all three |
| S2 p99 | 10.26, 9.66, 9.56 ms | <=2 ms | FAIL all three |

These values remain unchanged. AR-3 is a standalone timer diagnostic and is not an S1/S2 acceptance rerun.

## Next regression package if a defect is proven

The first candidate must have:

- a failing-before/passing-after unit regression for the exact timer-state transition;
- mutations that remove the state guard, reorder arm generations, ignore `timer_settime()` failure, omit expired-status checks, or drop a received pulse record;
- strict compiler warnings enabled;
- host model comparison against the frozen baseline, without treating model success as target acceptance;
- separate target authorization before any target run.

No such candidate or result exists yet.
