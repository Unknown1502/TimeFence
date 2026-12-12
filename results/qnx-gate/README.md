# results/qnx-gate/

**This folder contains no measurements.** As of 2026-12-08 no QNX SDP, QEMU or QNX guest exists on the development machine
(`results/environment/2026-12-08_wsl_kinwise-ubuntu_run3.txt`). Gate status: **BLOCKED — QNX execution evidence unavailable**
(`docs/GATE_RESULT.md`).

Rules for anything placed here:
- Only verbatim captures from a real QNX 8.0 build or target. No simulated, Linux-emulated, estimated or hand-edited output.
- One file per run, named `<date>_<spike>_run<n>.txt`. Failed runs are kept; a rerun gets a new number.
- Each run records: source file and its SHA-256, the exact build command and the full compiler output (warnings included), `uname -a` of the target,
  `clock_getres`, CPU count, the QEMU command line, the run output, the exit status, any error, a one-line result, and the known limitations.
- Results measured under QEMU are labelled "QEMU on WSL2/KVM, not hardware".
