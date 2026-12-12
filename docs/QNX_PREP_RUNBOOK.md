# QNX preparation runbook (approval-gated)

Written 2026-12-08. It turns the user's protocol into steps. It changes no gate criterion (see [GATE.md](GATE.md)) and claims no QNX result.

Markers: **[USER]** only the user can do this. **[ASK]** the assistant must ask first and wait for a yes. **[READ]** read-only, run without asking. **[STOP]** if the check fails, stop and report; do not work around it.

## Current state (read-only probe, 2026-12-08T13:25Z, raw: `results/environment/2026-12-08_wsl_kinwise-ubuntu_run4_preinstall.txt`)

| Item | State |
|---|---|
| `~/qnx800`, `/opt/qnx800`, `qnxsdp-env.sh`, `qcc`, `mkqnximage` | absent [V by execution] |
| `qemu-system-x86_64`, `qemu-img` | **Update 16:07Z: `qemu-system-x86_64` INSTALLED (QEMU 8.2.2, 25 packages, run7); `qemu-img` still absent.** History: absent [V]. **Update 13:39Z:** `apt-get update` ran (exit 0). The authorised install was attempted and **aborted at apt's confirmation prompt (exit 1)** because the assistant's shell has no interactive stdin and `-y` was ruled out. Nothing was installed (`dpkg -s qemu-system-x86` says not installed; `dpkg --audit` clean). Evidence: `results/environment/2026-12-08_wsl_kinwise-ubuntu_run5_qemu_install.txt` |
| `/dev/kvm` | present, `root:kvm 0660`, user is in group `kvm`, read+write test passed, 16 `vmx|svm` flag lines [V] |
| apt candidate `qemu-system-x86` | `1:8.2.2+ds-0ubuntu1.18`; package cache not refreshed (no `apt update` was run) [V] |
| Simulated install (`apt-get -s`, changes nothing) | default: **91** new packages (includes audio/GStreamer/JACK libraries); `--no-install-recommends`: **25** new packages, includes `qemu-system-x86`, `qemu-system-common`, `qemu-system-data`, `seabios`, `ipxe-qemu`; does **not** include `qemu-img` (`qemu-utils`) [V] |
| Whether `mkqnximage` needs `qemu-img` or other host packages | **[U]** unknown until the SDP is present; read `mkqnximage --help` first |
| Gate | **BLOCKED** (unchanged) |

## Steps

| # | Step | Marker | Pass condition and evidence |
|---|---|---|---|
| 1 | Install QNX SDP 8.0 into `~/qnx800` inside WSL `kinwise-ubuntu` (free route: `qnx.software/en/developers/get-started/qnx-everywhere`). **Detailed steps with sources: [QNX_SDP_SETUP_CHECKLIST.md](QNX_SDP_SETUP_CHECKLIST.md)** (revised 2026-12-09: SDP 8.0.6, Software Center 2.0.4+, GUI install with the Conservative policy, install folder `/home/kinwise/qnx800`; WSL2 is not an officially supported host, see `ENVIRONMENT_AUDIT.md`). Re-checked 2026-12-08T16:14Z: still absent, no installer on disk (run8) | [USER] | `~/qnx800/qnxsdp-env.sh` exists |
| 2 | `source ~/qnx800/qnxsdp-env.sh && python3 tools/environment_check.py` | [READ] | prints `qcc -Vgcc_ntox86_64 compile+link PASS`, exit 0. Save to `results/environment/<date>_run5_sdp.txt`. **[STOP]** on any failure: a program that does not compile is not a toolchain |
| 3 | `mkqnximage --help=brief` and `mkqnximage --help` | [READ] | output saved; confirms the option names for CPU/RAM, the host packages it requires, and whether it downloads anything |
| 4 | `sudo apt-get update` | [ASK] | **DONE 2026-12-08T13:38Z, exit 0** (user authorised; 13.4 MB fetched from Ubuntu and the pre-existing NodeSource repo; no sources changed) |
| 5 | `sudo apt-get install --no-install-recommends qemu-system-x86` (25 packages: 17.3 MB download, 86.8 MB on disk). Add `qemu-utils` only if step 3 shows it is required | [ASK] then [USER] | **DONE 2026-12-08T16:04Z, exit 0.** Run by the assistant under a one-time user authorisation for `-y` (spent), exactly `sudo apt-get install --no-install-recommends -y qemu-system-x86`: 25 packages, equal to the simulated plan; QEMU 8.2.2 (`1:8.2.2+ds-0ubuntu1.20`) |
| 6 | `qemu-system-x86_64 --version`, `qemu-system-x86_64 -accel help`, `test -r /dev/kvm -a -w /dev/kvm` | [READ] | **DONE 2026-12-08T16:07Z: version, accelerator list (`tcg`, `kvm`) and KVM read/write all pass** (run7 log). "QEMU and KVM available" means these three pass; it does not mean a guest runs |
| 7 | Build the guest image. If step 3 shows it fetches anything over the network or the image is large, ask before running | [ASK] if it downloads, else [READ] | `scripts/run_qemu.sh start` builds with `mkqnximage --type=qemu --arch=x86_64 ... --run=-h` (script never run against the real tool; expect to fix it) |
| 8 | Boot evidence | [READ] | all of: console log `output/qemu.out` shows the QNX boot reaching a login prompt; `mkqnximage --getip` returns an address; `ssh root@<ip> 'uname -a; pidin info'` returns an OS line naming QNX 8.0 |
| 9 | Preserve raw logs | [READ] | copy the console log, `local/options`, the ssh output and `scripts/run_qemu.sh` output to `results/qnx-gate/qemu_boot/` with a SHA-256 list; no editing |
| 10 | Update `ENVIRONMENT_AUDIT.md`, `GATE_RESULT.md`, `results/qnx-gate/README.md` | [READ] | only with the evidence from steps 2-9 |

## Note on `qemu-img`

`tools/environment_check.py` lists `qemu-img` in its tool table and will print MISSING for it. That row is informational, not a requirement. It is not installed and
will not be unless a verified QNX tool requirement (step 3) shows `mkqnximage` needs it.

## What counts as "QEMU ready"

Only step 8 passing, with the step 9 files on disk. Installed packages, a built image, or a running `qemu-system-x86_64` process are not enough. Until then every document says **QEMU readiness: NOT ESTABLISHED**.

A booted guest still does not pass the gate. The gate needs spikes A-D run on that guest with raw output under `results/qnx-gate/` (see [GATE.md](GATE.md), criteria unchanged).

## Cautions already known [A unless noted]

- The repo sits under a path with a space on OneDrive (drvfs). Build from a copy in the WSL home directory and keep the image directory on the WSL filesystem (see `ENVIRONMENT_AUDIT.md`).
- The image will run under QEMU on WSL2, so timing numbers must be labelled "QEMU on WSL2, not hardware" (risk T10).
- A security policy may deny the spikes' privileged calls. Record the exact `errno` before concluding anything (risk T19).
- Everything stays in WSL and the repo. No Windows-side or system configuration changes without a separate approval.

> **Update 2026-12-09 (run 10):** Software Center 2.0.4 is installed under `~/qnx`. The SDP is **not** installed yet: the first operation was a phantom (metadata-only) install, `~/qnx800` is empty and there is no `qnxsdp-env.sh`. Do not run the Phase-4 compiler check until a real install has produced `~/qnx800/qnxsdp-env.sh` and the 8.0.6 patchset (`com.qnx.qnx800.patchset806`, `8.0.6.00398T202611040724L`) has been verified; see `results/environment/2026-12-09_sdp_post_install_audit_phantom_install.txt`.
