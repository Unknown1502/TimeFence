# results/

Raw evidence. Nothing here is edited by hand or regenerated to look better.

| Folder | Contents | Source |
|---|---|---|
| `environment/` | Output of `tools/environment_check.py` per machine and date | host probe |
| `host/` | `validation_summary.md` + raw logs of the host regression (`scripts/validate_host.sh`) | host only, never QNX |
| `qnx-gate/` | Raw evidence of the feasibility gate: source hash, build command and output, target identity, run output, exit status, errors | **QNX target** (none yet; folder holds only a README) |
| `scenarios/` | Raw CSV per scenario run S1–S10 | **QNX target** (none yet) |

Rules:
- Failed runs are kept. A rerun gets a new file, and the old one stays.
- Every target file name carries the date, the scenario or spike, and a run number, e.g. `gate/2026-12-09_spike_timer_run1.txt`.
- Each run records the QNX version (`uname`), clock resolution, CPU count and QEMU configuration (`ENV,` lines).
- Host-side files (unit tests, visualisations) are labelled **host**. They are never presented as QNX measurements.
- Only measurements of our own software are published (QNX licence terms).
