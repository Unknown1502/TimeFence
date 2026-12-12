# QNX_806_BASELINE_PLAN.md

P3: plan for a **separate** QNX SDP 8.0.6 baseline installation. **Nothing was installed, downloaded, registered or changed.** No licence, credential, cookie or activation state was touched; no QSC internal data was edited; no package marker was fabricated; the QSC GUI shell was not started.

## 1. Where things stand

| Fact | Source |
|---|---|
| Installed SDP: `C:\Users\prajw\qnx800`, baseline `com.qnx.qnx800 8.0.0.00141T202311271501L`, 22,856 files, 4.61 GB; profile has `qnx.autopatch=true` | `results/environment/2026-12-09_windows_qsc_install_baseline_ok.txt` |
| `patchset806` (version 8.0.6.00398T202611040724L, 261 requirements): **233/233 applicable pins already present at the exact pinned version**, every asset SHA-512 verified; 28 not applicable (27 Linux-host filters + the QSC prerequisite) | `results/environment/2026-12-09_windows_qnx_patchset806_install.txt`, `tools/verify_sdp_windows.py` output |
| Aggregate marker `patchset806`: in catalogue = yes, on disk = no, in profile = no. QSC's own install attempt reported all 233 packages "will be ignored because it is already installed" | same |
| QNX documents: "Currently, you cannot update an existing QNX SDP 8.0.x installation to QNX SDP 8.0.6 using a patch set"; install 8.0.6 "as a new baseline product ... with the conservative installation policy" | 8.0.6 release notes (`RESEARCH_SOURCES.md` F1) |
| Free space: `C:` 24.4 GB, `D:` 834.6 GB | `host_validation/host_inspection_run1.txt` |

**Consequence.** The "patchset 8.0.6 installed" item is a *registration* gap, not a content gap. It is **not forced**: the aggregate marker cannot be registered on the existing installation by any action this project may take (a marker would have to be fabricated or QSC data edited, both forbidden). The release notes' supported route is a second, separate baseline.

## 2. Is a second baseline worth doing?

| Purpose | Value |
|---|---|
| Satisfy "8.0.6 baseline installed" honestly | yes, if the user wants the item closed |
| Rebuild TimeFence and the probes with the 8.0.6 toolchain | modest; the code is unchanged and already builds with `-Werror` on 8.0.0 |
| Learn whether 8.0.6 changes the late-pulse behaviour | **no by itself.** The failing component is the guest kernel plus the hypervisor; the existing guest image is QNX 8.0.0. Testing 8.0.6 runtime behaviour needs an 8.0.6 **guest image** (built with `mkqnximage`, which the 8.0.6 notes say now works for VirtualBox on Windows 11, item 3036093) in a **new** VM. That is a second approval item. The 8.0.6 notes list no CPU-time-timer or VirtualBox timer fix, so no improvement should be assumed. |

## 3. Preconditions (all must hold; none were changed)

1. QNX Software Center >= 2.0.4 (the installed Windows QSC is 2.0.4: recorded in the earlier install record).
2. The user's own myQNX account is signed in inside QSC. **No credential is ever given to or stored by the assistant.** The command-line client needs credentials and has no dry-run; the checklist does not recommend it for 8.0.6, so the GUI is the route.
3. A licence is already present in QSC preferences (the earlier record shows a heartbeat with `activation_status=not_applicable`, status 0). **No licence change is planned or permitted.**
4. Disk: a new directory on `D:` (for example `D:\qnx806`), about 5 GB for the SDK plus QSC cache. Verify QSC's cache location before starting (it may be under the user profile on `C:`, which has 24.4 GB free).
5. The existing `C:\Users\prajw\qnx800` must not be touched, and the new installation must have a different install directory.

## 4. Steps (performed by the user in QSC; prepared, not executed)

Per the 8.0.6 release notes:

1. QSC: Add Installation, New Installation Wizard, "QNX Software Development Platform 8.0".
2. Update Policy: **Conservative**. Destination: the new empty directory (for example `D:\qnx806`).
3. Install the complete set. The notes warn: "Partial adoption of the patch set may result in incompatibilities or unsupported configurations."
4. Do **not** select the existing installation, do not use Remediate, Phantom Install or Reinstall on it.

## 5. What the assistant does afterwards (offline, read-only toward QNX data)

1. Verify the new directory with `tools/verify_sdp_windows.py` against the new profile (same method as the earlier record: catalogue entry, on-disk record, profile unit, asset SHA-512) and record the result in a **new** file under `results/environment/`.
2. Check whether the new installation carries a registered 8.0.6 aggregate marker, and record exactly what is and is not present. No marker is written by hand.
3. Build TimeFence, the probes and the C4 matrix from the unchanged sources with the new `qcc` into a **new** build directory; compare ELF and warnings with the 8.0.0 build. No overwrite of `build/`, `build_trial_*`, or any frozen output.
4. Do not run anything on a target. A target run on an 8.0.6 guest is a separate approval (guest image, VM, probes).

## 6. Risks and rollback

| Risk | Handling |
|---|---|
| Install fails on entitlement or network | record the QSC message verbatim; no retry loop; the existing installation is unaffected |
| `C:` fills up (cache on the system drive) | check cache path first; stop and report if free space drops below a safe margin |
| Mixed use of the two SDKs in one shell | `qnxsdp-env.bat` of each installation is sourced in a separate shell; the build scripts take `-SdpRoot` explicitly (`build_prepared.ps1` already does) |
| Rollback | delete only the new directory (user action in QSC: remove the installation); the original installation and every evidence file stay intact |

## 7. State

**PREPARED, AWAITING APPROVAL** (AR-9): needs the user to run the QSC wizard with their own account. The aggregate-marker item for the existing installation remains **BLOCKED, external/user-only**, and is explicitly **not being forced**.
