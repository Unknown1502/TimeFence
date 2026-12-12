# Environment audit (Phase D)

Re-inspection of QNX readiness on 2026-12-08, 09:46 UTC. Raw output:
[`results/environment/2026-12-08_wsl_kinwise-ubuntu_run3.txt`](../results/environment/2026-12-08_wsl_kinwise-ubuntu_run3.txt)
(command: `python3 -I tools/environment_check.py` in WSL2 `kinwise-ubuntu`, exit code **2**).
Nothing was installed, downloaded, or reconfigured. The probe is read-only and left no temp files [V].

## Result: **HOST-ONLY. QNX gate stays BLOCKED.**

| Check | Result | Evidence |
|---|---|---|
| SDP directory `~/qnx800` | **MISSING** | probe: `none of: /home/kinwise/qnx800, /opt/qnx800, /home/kinwise/qnxprojects` |
| `~/qnx800/qnxsdp-env.sh` | **MISSING** | probe row `~/qnx800/qnxsdp-env.sh MISSING` |
| `QNX_HOST`, `QNX_TARGET` | unset | probe |
| `qcc` on PATH or under `$QNX_HOST/usr/bin` | **MISSING** | probe |
| `qcc -Vgcc_ntox86_64` compile+link of a `sys/neutrino.h` program | **not possible** (no qcc); never run | probe `RESULT: HOST-ONLY` |
| QNX target headers (`neutrino.h`, `procmgr.h`, `procfs.h`, `debug.h`) | not checkable (no `QNX_TARGET`) | probe |
| `mkqnximage` | **MISSING** | probe |
| `qemu-system-x86_64`, `qemu-img` | **MISSING** | probe (apt candidate `qemu-system-x86 1:8.2.2+ds-0ubuntu1.18`, from the Phase-0 run; not installed) |
| `/dev/kvm` | present, read/write | probe `PASS` |
| QNX image | none exists | no image directory; `--image` not given |
| Guest boot / networking / ssh to a guest | **NOT TESTED** | the probe never starts a guest |
| Host OS suitability | Ubuntu 24.04.5 in WSL2, 8 CPUs, gcc 13.3, make, python 3.12, git, OpenSSH 9.6 | probe |

Host suitability is a documentation fact, not a proof: the `mkqnximage` reference lists QEMU images on **Ubuntu hosts**
([D], page updated 2026-11-05). A third-party hackathon submission reports building and booting QNX 8.0 x86_64 images with QEMU 8.2.2 + KVM in WSL2
Ubuntu 24.04 on Windows 11 (the same stack as this machine). That is a third-party claim, not something verified here.
*Updated 2026-12-09:* the official support position is stricter than this paragraph first implied; see the section "Checklist audit against current official documentation" at the end of this file.

## Exact missing items, and the commands the user has to run

These need the user's account, licence acceptance and a large download, so they were **not** done by the assistant.

| # | Missing | Who / how |
|---|---|---|
| 1 | QNX account + licence for SDP 8.0 | the user. The official rules ([D] https://qnx.devpost.com/rules) state: "Free access to QNX SDP 8.0 is available at https://qnx.software/en/developers/get-started/qnx-everywhere". The licence terms apply to the user, so the assistant does not accept them. |
| 2 | QNX Software Center + SDP 8.0 in WSL Ubuntu at `~/qnx800` | the user, via the Software Center installer (large download; the size was not verified) |
| 3 | `qemu-system-x86` | `sudo apt install qemu-system-x86` (passwordless sudo is available; **needs the user's go-ahead**) |
| 4 | a QNX 8.0 x86_64 QEMU image | `source ~/qnx800/qnxsdp-env.sh && TF_IMAGE_DIR=~/timefence-qemu scripts/run_qemu.sh start` (builds with `mkqnximage --type=qemu --arch=x86_64 --run=-h`; the first build may download or generate large files, size unknown) |

Order of verification once those exist (each step must be recorded in `results/qnx-gate/`, none may be skipped):

```sh
source ~/qnx800/qnxsdp-env.sh
python3 tools/environment_check.py          # must say: qcc -Vgcc_ntox86_64 compile+link PASS, exit 0
mkqnximage --help=brief                     # confirm the CPU/RAM option names before using TF_MKQNX_OPTS
scripts/run_qemu.sh start                   # an IP is printed or it fails with a pointer to output/qemu.out
scripts/run_qemu.sh log                     # boot console (headless runs only)
scripts/build_qnx.sh                        # warnings are counted, never hidden
TF_TARGET=root@<ip> scripts/deploy_qemu.sh build/qnx/x86_64/spike_*
ssh root@<ip> 'uname -a; /tmp/timefence/spike_hog --threads 1 --seconds 1; echo exit=$?'   # prove a binary executes on the guest
```

## Things to know before the first run [A unless noted]

- **Path with spaces.** The project sits under `.../QNX GLOBAL/...` on OneDrive, reached from WSL as `/mnt/c/...`. The SDP tools were not checked for
  space handling, and `/mnt/c` is drvfs (all files appear mode 0777, slower I/O). Build from a copy in the WSL home directory
  (`rsync -a --exclude build --exclude .git "<repo>/" ~/timefence/`) and keep `TF_IMAGE_DIR` on the WSL filesystem.
- **Security policy.** One submission needed QNX security-policy work (`secpol`) and reported `EPERM` on registration under an enforced policy. Whether a plain
  `mkqnximage` image enforces a policy is unknown. If a spike gets `EPERM` as root, record the exact `errno` and the abilities before concluding the API is unusable.
- **Timing in a VM.** The same submission reports vCPU delays of several milliseconds under QEMU in WSL2, and QNX 8.0 is tickless with a 1 ms default timer alignment
  (`procnto -C` sets it at boot; `ClockPeriod()` can no longer set it) [D, QNX staff forum post]. Spike B6 overshoot numbers must be labelled
  "QEMU on WSL2, not hardware" (risk T10).
- **Timer-event cap and one-timer-per-clock** are documented limits (risks T3, T11), unchanged.

## Update 2026-12-08T13:25Z (probe run 4, read-only)

Re-probed after the user's go-ahead for QNX preparation. The SDP is **still absent** (`~/qnx800`, `qnxsdp-env.sh`, `qcc`, `mkqnximage`), and QEMU is not installed.
KVM is usable (`/dev/kvm` read+write for the user, group `kvm`). A simulated `apt-get -s install` (changes nothing) shows 91 new packages by default and 25 with
`--no-install-recommends`. Raw output: `results/environment/2026-12-08_wsl_kinwise-ubuntu_run4_preinstall.txt`. The approval-gated procedure is in
[QNX_PREP_RUNBOOK.md](QNX_PREP_RUNBOOK.md). QEMU readiness stays **NOT ESTABLISHED** until a QNX guest has booted (console log, address, `uname -a` over ssh).

## Update 2026-12-08T13:39Z (run 5: authorised QEMU install attempt)

Pre-checks passed: Ubuntu 24.04.5 LTS, passwordless sudo, `/dev/kvm` read+write for the user, 945 GB free, no QEMU, no QNX files.
- `sudo apt-get update`: **exit 0**. No repository or source was changed (Ubuntu archive and security, plus the pre-existing NodeSource repo).
- `sudo apt-get install --no-install-recommends qemu-system-x86`: **NOT COMPLETED, exit 1.** apt listed exactly the 25 packages from the simulation (17.3 MB download, 86.8 MB on disk), then stopped at
  `Do you want to continue? [Y/n] Abort.` because the assistant's shell has no interactive input and `-y` is not allowed. This is not a package failure.
- State afterwards [V]: `qemu-system-x86` not installed, no `qemu-system-x86_64` on PATH, `dpkg --audit` clean. So the only system change in run 5 is the refreshed package index.
- KVM access: **PASS** (a permission check only; no guest has run).
- Script checks that need no SDK (see the evidence file, section 5): `bash -n` OK on all 8 shell scripts, `ast.parse` OK on `tools/environment_check.py`, 40 stub-based checks pass (stubbed ssh/scp/mkqnximage/qcc, not QNX evidence), `environment_check.py` exit 2 HOST-ONLY.
  `run_qemu.sh` and `deploy_qemu.sh` never call `qemu-system-x86_64` themselves; they rely on `mkqnximage` to start QEMU. **That `mkqnximage` works with the Ubuntu `qemu-system-x86` 8.2.2 package is [U] until the SDP exists.**
- **QEMU installation: PENDING the user's interactive confirmation. QEMU guest readiness: NOT ESTABLISHED. No QNX guest was started, no QNX execution evidence exists.**
- Raw log: `results/environment/2026-12-08_wsl_kinwise-ubuntu_run5_qemu_install.txt`.

## Update 2026-12-08T14:13Z (run 6)

QEMU is still not installed. The assistant's shell has no tty (fd 0/1/2 are not ttys), so apt's `[Y/n]` prompt cannot be answered without `-y` or piped input, which the user ruled out; the install was not re-run (it already aborted identically in run 5). Status: **BLOCKED on an interactive terminal operated by the user.** `dpkg --audit` clean, KVM PASS, no apt/dpkg process. Raw: `results/environment/2026-12-08_wsl_kinwise-ubuntu_run6_install_attempt.txt`. The package-set comparison against the 25 simulated packages is still to be done after the install.

## Update 2026-12-08T16:08Z (run 7): QEMU INSTALLED

After the user's one-time `-y` authorisation the assistant ran `sudo apt-get install --no-install-recommends -y qemu-system-x86` once (exit 0).
- **QEMU installed: YES.** `qemu-system-x86` `1:8.2.2+ds-0ubuntu1.20` (`QEMU emulator version 8.2.2 (Debian 1:8.2.2+ds-0ubuntu1.20)`), `/usr/bin/qemu-system-x86_64`, accelerators `tcg` and `kvm` [V by execution].
- 25 packages, all configured (`ii`); the set equals the 25-package simulation exactly (0 unexpected, 0 missing). Count 603 to 628. `dpkg --audit` clean. KVM access PASS. `qemu-utils` and `qemu-img` absent.
- Limitations: the first simulation had `...ubuntu1.18` for QEMU; versions moved to `...ubuntu1.20` after `apt-get update` (same package names). A full before/after snapshot diff was lost with WSL `/tmp`, so the comparison used the recorded plan, `dpkg.log`, `apt/history.log` and package counts. dpkg.log's 5 upgrades today (git, git-man, tzdata, libxtst6, python3-jwt) were done by `unattended-upgrade` at 09:29-09:30 UTC, before this install.
- **Not established:** that `mkqnximage` works with this QEMU (needs the SDP), any QNX image, any guest boot. **QEMU guest readiness: NOT ESTABLISHED. QNX SDP: not installed.** Gate: BLOCKED.
- Raw: `results/environment/2026-12-08_wsl_kinwise-ubuntu_run7_qemu_install_authorised_y.txt`.

## Update 2026-12-08T16:14Z (run 8): QNX SDP state, read-only

Searched for the SDP and for any official installer or archive. Nothing found [V by execution]:
- WSL: no `~/qnx800`, `~/qnx`, `~/.qnx`, `/opt/qnx*`, `/usr/local/qnx`, `qnxsdp-env.sh`; none of `qcc`, `q++`, `mkqnximage`, `mkifs`, `mkxfs`, `mkefs`, `qconfig`, `qnxsoftwarecenter(_clt)` on PATH; a `find /` (depth 6, excluding `/mnt`) for `qcc`, `mkqnximage`, `qnxsdp-env.sh` and QNX installer/archive names returned nothing.
- Windows: `C:\`, `D:\`, Downloads, Desktop and the user profile (depth 3) hold only this project's folders and the hackathon report; nothing under Program Files; `QNX_HOST`/`QNX_TARGET` unset.
- `https://www.qnx.com` and `https://qnx.software` answer HTTP 301 from WSL (HEAD only, no login, nothing downloaded), so the download site is reachable; the download itself needs the user's myQNX login.
- **QNX SDP 8.0: MISSING. Environment initialization, `qcc` compile/link, image build, guest boot: BLOCKED on it.** The user checklist, with sources, is [QNX_SDP_SETUP_CHECKLIST.md](QNX_SDP_SETUP_CHECKLIST.md).
- Raw: `results/environment/2026-12-08_wsl_kinwise-ubuntu_run8_sdp_state.txt`.
- Work that did not need the SDK was done instead: a desk review of the spike sources against `GATE.md` (three spikes found weaker than their criteria and fixed before any run: risk T24; host-tested only, not compiled with `qcc`).

## What the assistant will not do without authorisation

Install packages, fetch an SDK or image, change WSL settings, write outside the repository and the scratchpad. The previous probe runs and this
one only read state.

## Run 9: SDP arrival check (Phase 4 resumption, 2026-12-08T20:36Z on the WSL clock)

Read-only probe of everything an SDP could leave behind. Raw: `results/environment/2026-12-08_wsl_kinwise-ubuntu_run9_sdp_arrival_check.txt`.

| Check | Result |
|---|---|
| `~/qnx800`, `~/qnx`, `~/qnx/qnxsoftwarecenter`, `/opt/qnx800`, `/opt/qnx`, `/usr/local/qnx` in `kinwise-ubuntu` | all absent |
| `~/qnx800/qnxsdp-env.sh` | missing |
| `qcc`, `q++`, `mkqnximage`, `mkifs`, `mkimage`, `ntox86_64-gcc`, `x86_64-pc-nto-qnx8.0.0-gcc` on PATH | all missing |
| QNX installer or archive (`qnx-setup*`, `qnxsoftwarecenter*`, `qnx800*`, `qnx*sdp*`) in WSL home, `/tmp`, `/opt`, Windows Downloads, Desktop, Documents | none |
| Other WSL distros | only `docker-desktop` (stopped); no QNX install looked for or touched there |
| Windows-side install locations (`C:\QNX`, `C:\Program Files\QNX Software Systems`, `~/qnx*`, `AppData/Local/QNX`) | all absent |
| Already satisfied prerequisites | QEMU 8.2.2, `/dev/kvm` (group `kvm`), Python 3.12.3 |

**Conclusion: SDP ABSENT.** Nothing was installed, downloaded or executed; no code was modified. All QNX milestones remain BLOCKED.

## Checklist audit against current official documentation (2026-12-09)

Documentation-only audit before the user installs the SDP. Nothing was downloaded or installed, no account or licence was touched, no code changed. Evidence with URLs, page dates and short verbatim excerpts: `results/environment/2026-12-09_official_qnx_docs_audit.txt`. Tags: **[D]** official product documentation, **[B]** QNX-published developer blog, **[U]** unknown, **[J]** judgement.

### Officially verified installation requirements

| Requirement | Finding | Source |
|---|---|---|
| SDP 8.0.6 exists | Release notes, edition **2026-11-12**, page updated 2026-12-07 | [D] |
| Software Center version | **2.0.4 or later**; the public download page lists 2.0.4 (Linux `.run` about 100 MB, Windows `.exe`) | [D] |
| Installation type | Installed **as a new baseline product**; an existing 8.0.x installation **cannot** be updated to 8.0.6 with a patch set; deploy the **complete** 8.0.6 patch set | [D] |
| Update policy | **Conservative**, chosen on the wizard's Installation Properties page (policies: Liberal, Conservative, Ultraconservative) | [D] |
| Supported SDP 8.0.6 hosts | **Windows 11; Ubuntu Desktop 24.04 or 22.04 LTS; RHEL 9**; not ARM, not macOS | [D] |
| Supported Software Center hosts | Windows 11 or 10; Ubuntu Desktop 24.04, 22.04 or 20.04; RHEL 9 | [D] |
| Licence | myQNX account with a valid SDP 8 licence **deployed** to it; for a free/own licence: accept it in myQNX License Manager, then deploy it to yourself as a user; the Software Center normally downloads the deployed key itself; a failed activation can be completed manually | [D] |
| Linux installer rules | **verify the posted checksum (required)**; **no `sudo`**; same user account for install and use; default directory `~/qnx`; may ask for administrator credentials; no shortcuts created | [D] |
| Memory | at least 4 GB; one installation at a time | [D] |
| Entitlement of the free licence to 8.0.6 | the free-licence page says "QNX SDP 8.0"; 8.0.6 entitlement is not stated | **[U]** |
| Default SDP installation folder | not stated on the pages read; the wizard has an explicit "installation folder" field | **[U]** |
| Checksum algorithm on the QNX site | not visible without login | **[U]** |

### WSL2 compatibility conclusion

| Question | Documented support? | Evidence |
|---|---|---|
| Software Center on WSL2 | **No.** Not named in the 8.0.6 release notes or the Software Center installation notes; both list Ubuntu **Desktop**, Windows and RHEL 9 | [D] 0 hits for "WSL" in the 8.0.6 notes and the `mkqnximage` reference. A QNX-published blog shows the setup in an Ubuntu-based WSL2 [B] |
| SDP 8.0.6 under WSL2 | **Unverified [U].** The blog says "SDP 8" and does not mention 8.0.6 or the Conservative policy | [B] |
| `qcc` (Linux toolchain) under WSL2 | **Blog only [B]**: after `source ~/qnx800/qnxsdp-env.sh`, `qcc` should print `cc: no files to process`. Not a support statement | [B] |
| QEMU guest execution under WSL2 | **No.** The `mkqnximage` table lists QEMU for **Ubuntu** hosts and VMware/VirtualBox for Windows; WSL2 and KVM are not mentioned; no QEMU host packages are listed. The blog calls QEMU optional and installs `qemu-system-x86 bridge-utils net-tools libvirt-*` | [D], [B] |
| Community / third-party | A third-party hackathon submission reports QEMU 8.2.2 + KVM in WSL2 Ubuntu 24.04; not verified here. A QNX Everywhere note records a Raspberry Pi 5 BSP build failure under WSL (not our target) | third-party, [D] tangential |

**Ubuntu 24.04 in WSL2 is not the same thing as Ubuntu Desktop 24.04:** it is an Ubuntu user space on Microsoft's kernel, without the desktop environment the supported-host list names. Whether that difference matters for the Software Center, `qcc` or `mkqnximage` is **unknown**; the only way to find out is to try, and a failure would not be covered by QNX's support statement. Facts verified on *this* machine by execution (run 8, run 9): `/dev/kvm` is present and writable, QEMU 8.2.2 runs, the user is in `kvm`.

### Host comparison for TimeFence

| | Ubuntu Desktop 24.04 (native or VM) | Windows 11 native | Existing WSL2 |
|---|---|---|---|
| Official host for SDP 8.0.6 | **yes** | **yes** | **no (not listed)** |
| Official QEMU pairing in `mkqnximage` | **yes (Ubuntu)** | no (VMware, VirtualBox) | not mentioned |
| Project Bash scripts (`build_qnx.sh`, `run_qemu.sh`, `deploy_qemu.sh`, `tools/environment_check.py`) | run unchanged | **need rewriting** (cmd/PowerShell or Git Bash, `qnxsdp-env.bat`, different VM tool) | run unchanged, already tested with stubs |
| `qcc` environment | `source ~/qnx800/qnxsdp-env.sh` | `qnxsdp-env.bat` in a cmd window | `source ~/qnx800/qnxsdp-env.sh` |
| QEMU with KVM | yes on bare metal; in a VM only with nested virtualisation, else slow emulation | not the documented VM tool | works today (KVM verified); timing jitter in a VM (risk T10) |
| Cost now | new machine or VM, copy the project | redesign of the run path | none |
| Risk | setup time | breaks pre-registered run procedure | unsupported host if something fails |

**Recommendation [J]: attempt the existing WSL2 first (time-boxed), fall back to Ubuntu Desktop 24.04.** Reasoning and the fallback triggers are in `QNX_SDP_SETUP_CHECKLIST.md`. Windows 11 native is not recommended: it would force changes to the scripts that carry the gate procedure. The pre-registered gate criteria are unaffected by the choice of host; only the label on the timing results changes.

### Changes made to the checklist

See the revision list at the end of `QNX_SDP_SETUP_CHECKLIST.md`: SDP 8.0.6 and Software Center 2.0.4 or later named; new-baseline and Conservative policy; GUI route first; checksum step added; no-`sudo` rule now documented; explicit install folder; WSL2 support finding and fallback; blog classed as [B]; documented gaps for QEMU host packages and the default install folder.

**Status: SDP still ABSENT; the feasibility gate remains BLOCKED.**

## Run 10: WSL2 attempt, Software Center and phantom-install finding (2026-12-09)

Experimental, unsupported-host attempt on the existing WSL2 (see `QNX_SDP_SETUP_CHECKLIST.md`, "Observed on this machine"). Software Center 2.0.4 installs and runs under WSLg (bundled Java 17, SWT/GTK3; only cosmetic GTK warnings); it reaches `qnx.com` and a myQNX sign-in worked. The first SDP operation was a **phantom install** (the Install dialog's "Phantom Install" box was ticked): a profile `com.qnx.qnx800_1` with `installFolder=/home/kinwise/qnx800` and the Conservative policy was created, 231 package descriptors were fetched, but no file was downloaded or extracted and `~/qnx800` is empty. Evidence: `results/environment/2026-12-09_sdp_post_install_audit_phantom_install.txt`. This is a user-interface setting, not evidence of a WSL2 incompatibility; the WSL2 verdict stays "unsupported, unproven".
