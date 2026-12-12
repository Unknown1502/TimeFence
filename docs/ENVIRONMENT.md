# Environment report

Every entry below was produced by running a command on this machine on 2026-12-08.
Nothing is inferred from environment variables alone.
Raw probe output: [`results/environment/2026-12-08_wsl_kinwise-ubuntu.txt`](../results/environment/2026-12-08_wsl_kinwise-ubuntu.txt),
re-run any time with `python3 tools/environment_check.py` (exit 0 = QNX build possible, 2 = host-only).

> **Update 2026-12-08 (Phase 2):** re-checked in [ENVIRONMENT_AUDIT.md](ENVIRONMENT_AUDIT.md) (probe run 3): still host-only. The older text below is unchanged.

## Verdict

**QNX SDP 8.0 is not installed. No `qcc` exists on this machine.** Nothing QNX-specific
has been compiled or executed. All QNX target code in this repo is *unbuilt* until the SDP
is installed. Host-only components (pure-C accounting core + unit tests) build and run on
the WSL2 Ubuntu host; that proves nothing about QNX behaviour.

## Windows host

| Item | Result | How verified |
|---|---|---|
| OS | Windows 11 Home Single Language 10.0.26300 | `systeminfo` / session env |
| CPU | Intel Core i5-1135G7, 8 logical CPUs | `Get-CimInstance Win32_Processor` |
| Python | 3.11 (`C:\Program Files\Python311`) | `python --version` |
| qcc / gcc / cmake / make / qemu | **not found** | `Get-Command` |
| `QNX_HOST`, `QNX_TARGET` | unset | `$env:` |
| QNX install folders on C:, D:, user home | none found | directory search |
| WSL distros | `kinwise-ubuntu` (WSL 2, default), `docker-desktop` | `wsl -l -v` |
| WSL warning | "Failed to configure network (networkingMode Nat), falling back to networkingMode VirtioProxy" | printed by every `wsl.exe` call |

## WSL2 `kinwise-ubuntu` (the intended build host)

| Item | Result |
|---|---|
| Distro / kernel | Ubuntu 24.04.5 LTS, `6.6.87.2-microsoft-standard-WSL2`, x86_64, 8 CPUs |
| gcc | 13.3.0 (`/usr/bin/gcc`) |
| make | GNU Make 4.3 |
| python3 | 3.12.3 |
| git / ssh / scp | 2.43.0 / OpenSSH 9.6p1 / present |
| cmake, clang, ninja | **missing** |
| qemu-system-x86_64, qemu-img | **missing** (apt candidate `qemu-system-x86 1:8.2.2+ds-0ubuntu1.18`) |
| `/dev/kvm` | present, read/write OK for user (user is in group `kvm`) |
| sudo | passwordless (`sudo -n true` succeeds) |
| QNX SDP / qcc | **missing**: not on PATH, `QNX_HOST` unset, no `~/qnx800`, `/opt/qnx800`, and `find / -maxdepth 4 -name qcc` found nothing |
| Free disk | 946 GB on `/` |

Ubuntu 24.04 is on the QNX-supported host list for SDP 8.0 and the QSTI QEMU target, so
this host is suitable once the SDP is installed.

## Blocking action (user, cannot be automated)

1. Obtain a QNX Everywhere (non-commercial) licence and myQNX login at qnx.com.
2. In WSL Ubuntu, install QNX Software Center → SDP 8.0 into `~/qnx800`.
3. `source ~/qnx800/qnxsdp-env.sh`, then `python3 tools/environment_check.py`
   must print `qcc -Vgcc_ntox86_64 compile+link PASS`.
4. Build a QNX 8.0 x86_64 QEMU image (QNX's QSTI/`mkqnximage` flow) and install
   `qemu-system-x86` (`sudo apt install qemu-system-x86`).
5. Run `scripts/build_qnx.sh` then the spikes (see [GATE.md](GATE.md)).

## Not yet verified (needs the SDP)

- `qcc -V`, target headers (`sys/neutrino.h`, `sys/procmgr.h`, `sys/procfs.h`, `sys/debug.h`), libc
- QEMU image boot, file transfer to target, execution on target
- `procnto` tick (`clock_getres`) and the `-P` unprivileged-priority ceiling on the image
