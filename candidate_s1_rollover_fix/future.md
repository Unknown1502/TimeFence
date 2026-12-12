# Future Plan & Handoff Notes (`future.md`)

## Current Hold State (12 December, 02:15)
- VirtualBox backend remains in **NEM/WHP ("Snail")** mode (~10.7415 ms GIP) with host VBS/HVCI active.
- No changes made to host configuration, BCD, VM state, frozen production binaries, frozen baseline evidence, or `docs/STARTUP_REPORT.md`.
- No active workload is running on the QNX guest; nothing starts without explicit go-ahead.

## Planned Sequence (When Elevated Host Access & Reboot Are Ready)
1. **Baseline Host Capture (Read-Only):** Run `candidate_s1_rollover_fix/diagnostics/host_switch_to_hm.ps1` (no switch) from elevated PowerShell to export BCD and record feature states, `bcdedit /enum '{current}'`, and VBS state to the Desktop.
2. **Apply Host Switch:** Re-run `candidate_s1_rollover_fix/diagnostics/host_switch_to_hm.ps1 -Apply` to disable currently enabled hypervisor features and set `hypervisorlaunchtype off` (no automatic reboot).
3. **Core Isolation & UEFI Check:** Turn **Memory Integrity** off in Windows Security -> Device security -> Core isolation; note if greyed out or reverted after reboot (potential UEFI lock).
4. **Clean Guest Shutdown:** Shut down the QNX guest cleanly (`shutdown` over SSH); if `showvminfo` still shows `running` after guest halt, confirm before any `VBoxManage controlvm poweroff`.
5. **Cold Boot:** Perform a full shutdown (power off completely, not Restart). Note that WSL2 (`kinwise-ubuntu`, `docker-desktop`) stays broken until reversed.
6. **Post-Boot Verification:** Start `timefence-qnx`, run `verify_hm_backend.ps1`, and record exact exit code (`0` required) and output.

## Post-HM Qualification Guardrails
- Keep `docs/STARTUP_REPORT.md` approval and frozen thresholds intact:
  - Adaptive S1 overrun <= 10.0 permille
  - Hard S1 overrun <= 10.0 permille
  - S2 p99 overshoot <= 2.00 ms
- Run a governor-free probe of the CPU-timer path under HM first, then run controlled S1/S2 validation once approved.
