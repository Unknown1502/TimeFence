# QNX SDP 8.0 setup checklist (user actions)

Written 2026-12-08, **revised 2026-12-09 after an audit against the current official QNX documentation** (the revision list is at the end; the evidence is
[`results/environment/2026-12-09_official_qnx_docs_audit.txt`](../results/environment/2026-12-09_official_qnx_docs_audit.txt)).
Nothing in this list has been run by the assistant: it needs your myQNX account and licence, which the assistant must never see.
**Do not paste a password, licence key or token into the chat.** Type them yourself, in the QNX Software Center window or your own terminal.

Source tags: **[D]** official QNX product documentation (SDP 8.0.6 release notes, Quickstart, QNX Software Center guide and installation notes, `mkqnximage` reference).
**[B]** QNX-published developer blog: useful guidance, **not** a support statement. **[U]** not documented in what was read, unknown. **[J]** my judgement.

## What you are installing

- **QNX SDP 8.0.6** (release notes edition of 2026-11-12, page updated 2026-12-07) [D]. It needs **QNX Software Center 2.0.4 or later** [D].
- SDP 8.0.6 is installed **as a new baseline product with the Conservative update policy selected**. You cannot update an existing 8.0.x installation to 8.0.6 with a patch set, and the complete 8.0.6 patch set must be deployed, not a part of it [D].
- Whether your free non-commercial licence entitles 8.0.6 is **[U]**: the licence page says "QNX SDP 8.0". The Software Center decides what you are entitled to at the "Choose a license key" and package-selection steps. If 8.0.6 is not offered, stop and tell the assistant what the wizard shows.

## Which host (decision for you, with the evidence)

| Host | Documented support | Fit for this project |
|---|---|---|
| **Existing WSL2 Ubuntu 24.04** (`kinwise-ubuntu`) | **Not listed** in the 8.0.6 release notes, the Software Center installation notes or the `mkqnximage` reference. QNX published a developer blog showing the setup [B]. Whether it works for 8.0.6 is **[U]** | Everything is already here and verified: QEMU 8.2.2, `/dev/kvm`, all project scripts, all evidence. Zero migration |
| **Ubuntu Desktop 24.04** (native, or a VM with nested virtualisation) | **Supported** host for SDP 8.0.6 [D]. The only host the `mkqnximage` table pairs with QEMU ("QEMU / Ubuntu / x86-64, AArch64") [D] | Scripts run unchanged. Needs a machine or VM and a copy of the project. In a VM without nested KVM, QEMU falls back to slow emulation and timing results become meaningless [J] |
| **Windows 11 native** | **Supported** host [D]. `mkqnximage` runs there, but its supported VM platforms on Windows are VMware and VirtualBox, **not QEMU** [D] | Would need new Windows/VMware/VirtualBox scripts and a different environment script (`qnxsdp-env.bat`). That is a redesign of the project's run path; not recommended [J] |

**Recommendation [J]: try the existing WSL2 first, as a short time-boxed attempt, and fall back to Ubuntu Desktop 24.04 if it fails.** The reasons: QNX itself documents the WSL2 route, the first failure points show up early (steps 5-9 below; the download and install are the long part, the checks are quick), and everything else is already in place.
Be clear that **WSL2 is not an officially supported host**; if something fails, QNX support would point you to the supported list. Fall back if any of these happens: the Software Center will not start or log in; `qcc` fails for a reason that is not TimeFence source; `mkqnximage --type=qemu` cannot build or boot the guest. Suggested decision date **2026-12-11** (the deadline is 2026-12-15 14:00 ET and the spike runs need time) [J].
Whatever host is used, every timing number must be labelled "QEMU on a VM host, not hardware" (risk T10).

## Already in place (verified by execution, see `results/environment/`)

Ubuntu 24.04.5 in WSL `kinwise-ubuntu`, passwordless sudo, user in group `kvm`, `/dev/kvm` read+write, QEMU 8.2.2 (`qemu-system-x86`, 25 packages), 945 GB free, Python 3.12.3. No QNX software is installed (run 9).

## Steps (GUI route; the documented one for 8.0.6)

| # | Who | Step | Done when |
|---|---|---|---|
| 1 | you | **Get the free licence.** Create or log in to a myQNX account, open `https://www.qnx.com/products/everywhere/` (also reachable from `https://qnx.software/en/developers/get-started/qnx-everywhere`), accept the non-commercial terms. Then open the myQNX License Manager (`https://www.qnx.com/account/dashboard`), **accept** the licence into your account and **deploy** it to your own account as a user [D] | the licence shows as deployed to your account |
| 2 | you | **Download the QNX Software Center installer for Linux hosts**, version **2.0.4 or later**: log in at `qnx.com`, Developers tab, "QNX Software Center" link, "installer link for your host OS" [D]. The public page lists `qnx-setup-2.0.4-...-linux.run` (about 100 MB). Without a deployed licence the download is refused [D]. Use a Windows browser and save to `C:\Users\<you>\Downloads` | the `.run` file is on disk |
| 3 | you | **Verify the installer checksum** against the checksum posted on the QNX website. QNX marks this step as **required** for the Linux installer [D]. Which algorithm the page posts is **[U]**: use the one it states (`sha256sum` or `md5sum` in WSL, or `Get-FileHash` in Windows) | the values match. If they do not, **stop** and do not run the file |
| 4 | you, in WSL | `cd $HOME && cp /mnt/c/Users/<you>/Downloads/<installer>.run . && chmod +x <installer>.run && ./<installer>.run` (use the exact file name you downloaded; QNX's own pages show both `-lin.run` and `-linux.run`). Accept the development licence agreement and **accept the default directory** (`qnx` in your home) [D]. **Do not use `sudo`**, and install with the same user account you will run it with [D]. The installer may ask for administrator credentials: type them yourself, the assistant never sees them [D] | `$HOME/qnx/qnxsoftwarecenter/qnxsoftwarecenter` exists |
| 5 | you + assistant approval | The Software Center is a Java GUI. In WSL it may need `sudo apt install -y default-jre libswt-gtk-4-java` [B]. **Ask the assistant for approval first; it will not install anything unasked.** Then start it: `$HOME/qnx/qnxsoftwarecenter/qnxsoftwarecenter &` (needs WSLg; the installer does not create shortcuts [D]). Log in with your myQNX account **in the window** | the Welcome screen appears |
| 6 | you, in the GUI | **Add Installation** [D]: (a) Welcome screen, **Add Installation**. (b) Expand **QNX Software Development Platform 8.0**, select **QNX Software Development Platform 8.0**. To confirm the release, right-click it, Properties, Release Notes: it should be **8.0.6**. **Next**. (c) **Choose a license key**: pick your deployed free licence. **Next**. (d) **Installation Properties**: **Installation folder = `/home/kinwise/qnx800`** (type the absolute path; do not rely on `~` or on a default), Name `qnx800`, **Update Policy = Conservative**, leave the other properties as they are. **Next**. (e) Let it calculate; keep the item checked. **Next**. (f) Review the package list, **Finish**. The system needs at least 4 GB of memory [D] | the progress dialog starts |
| 7 | you | **Wait until it finishes.** Do not start a second installation and do not close the Software Center while the progress indicator runs [D]. If it warns "couldn't activate your product", activate manually as the Software Center guide describes (type any credentials yourself) [D]. If it warns about disk space, click Back, free space, retry (945 GB are free here) | the installation shows in the Installed tab |
| 8 | you, in WSL | `ls -l ~/qnx800/qnxsdp-env.sh` then `source ~/qnx800/qnxsdp-env.sh && qcc`. QNX's blog says the output `cc: no files to process` means the SDP works [B] | the file exists and that exact output appears |
| 9 | you, then the assistant | Tell the assistant "SDP installed". It then runs, read-only first: `cd "/mnt/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence" && source ~/qnx800/qnxsdp-env.sh && python3 tools/environment_check.py`, which must print `qcc -Vgcc_ntox86_64 compile+link PASS` and exit 0 | environment check exit 0 |

## Where the SDP goes and how to use it

- **Installation directory = the folder you type in step 6(d)**: `/home/kinwise/qnx800` (= `~/qnx800` in WSL). The Software Center's pages do not state a default SDP folder **[U]**, so always set it explicitly. The default for the Software Center *itself* is `~/qnx` [D].
- **Environment script: `~/qnx800/qnxsdp-env.sh`**, created in the base directory of the installation (Windows equivalent: `qnxsdp-env.bat` there [D]). It must be **sourced** in every new shell: `source ~/qnx800/qnxsdp-env.sh`. The QNX pages read here do not list what it sets; the project's tooling expects it to put `qcc` on `PATH` and define `QNX_HOST` and `QNX_TARGET` **[J]**.
- Install into the **WSL filesystem**, not under `/mnt/c`: the project scripts and `tools/environment_check.py` look in `~/qnx800`.
- If the installation lands elsewhere by mistake, tell the assistant the real path; **do not** move the folder by hand: the Software Center keeps one directory per installation and deletes it when you remove the installation [D], so remove and reinstall instead **[J]**.

## Cautions

- **Credentials.** The GUI avoids putting a password on a command line. The blog's command-line example does `-myqnx.password "<password>"`, which is visible in the process list and your shell history [B]. Do not give the assistant the password or the key.
- **Command-line route is not recommended for 8.0.6 [J].** The blog's `qnxsoftwarecenter_clt ... -cleanInstall -mirrorBaseline qnx800 -installBaseline com.qnx.qnx800 -destination ~/qnx800` example shows **no update-policy option**, and the release notes only document choosing **Conservative** in the wizard. Whether the CLI applies Conservative is **[U]**. If you still use it, first run `qnxsoftwarecenter_clt -help` (read-only) and tell the assistant what it says about update policy. Whether `-addLicenseKey` is needed when the licence is already deployed is **[U]**; the guide says the Software Center normally downloads the deployed key itself [D].
- **Not needed [J]:** QNX Momentics IDE or the VS Code toolkit. The Quickstart lists "install the IDE or QNX Toolkit" as the normal third step [D], but TimeFence only needs `qcc`, `mkqnximage` and the target libraries, and the blog's own check uses only `qcc` [B]. Skipping the IDE saves time before 2026-12-15 14:00 ET. If `mkqnximage` later turns out to need it, the assistant will say so.
- **Size and time.** The SDP download size is **[U]**; the disk has 945 GB free.
- **Extra QEMU packages.** The blog installs QEMU with `bridge-utils net-tools libvirt-clients libvirt-daemon-system` [B]. The `mkqnximage` reference lists **no** QEMU host package requirements at all [D]. TimeFence has only the minimal 25-package set. Whether guest networking needs the extras is **[U]** until the guest is built; the assistant will ask before installing anything.
- **`kvm` group.** The blog says to add your user to `kvm` if SSH misbehaves [B]. You are already in it.
- **Do not combine installers and settings.** One installation at a time, default Software Center directory, no `sudo` for the installer.

## What the assistant does after step 9 (and nothing before)

1. Record the SDP state, the installed release (expected 8.0.6) and `qcc -V` output under `results/environment/`.
2. Read `mkqnximage --help` to learn the real option names and host requirements, then ask before any apt install or large download.
3. Build the spikes with `scripts/build_qnx.sh` (cross-compile only), then the QEMU image, boot it, and run the spikes with raw logs in `results/qnx-gate/`. Host tests and cross-compilation are never described as target execution.

## What changed in this revision (2026-12-09)

1. Target release made explicit: SDP 8.0.6 with Software Center 2.0.4 or later; new-baseline install with the **Conservative** policy; no patch-set update of an older 8.0.x; complete patch set [D].
2. The **GUI route is now the primary one**, because it is the only route the 8.0.6 release notes document; the command-line route is demoted to "not recommended" with the reason.
3. Added the **required installer checksum verification** step [D], which the first version missed.
4. "Run without `sudo`" is now [D], not [J]; added "same user account" and "may ask for administrator credentials".
5. Installer file names: QNX's pages use both `-lin.run` and `-linux.run`; use the file you actually downloaded.
6. Install directory: explicit absolute path in the wizard; the default SDP folder is **[U]**; environment script location stated.
7. Added the licence-key and manual-activation steps from the Software Center guide, the 4 GB memory requirement and the "one installation at a time" rule.
8. Added the **host comparison and the WSL2 support finding**: WSL2 is not an officially supported host; the QNX material on it is a blog [B]. Added the fallback rule and a decision date.
9. Source tags split: the WSL2 blog is now **[B]**, not [D].
10. The `mkqnximage` reference lists QEMU only for Ubuntu hosts and gives no QEMU host-package list; recorded as a documented gap.
11. The Quickstart's IDE step is acknowledged; skipping it stays a judgement call.

---

## Observed on this machine, 2026-12-09 (run 10, WSL2 `kinwise-ubuntu`)

These are observations from the actual attempt, not documentation claims. Evidence: `results/environment/2026-12-09_wsl_kinwise-ubuntu_run10_*`.

- The installer file name on the download page is `qnx-setup-2.0.4-202501021438-linux.run` (the installation note says `-lin.run`). QNX publishes `cksum` `3909697355 104701288` and MD5 `bca161a97ab3e14189cf8e7c8227fb7d`; both matched (also size 104,701,288 bytes).
- The `.run` file needs a **real terminal**: it starts with a text-mode licence agreement in `less` and then asks `Specify installation path (default: /home/kinwise/qnx):`. Run without a terminal, the pager looped and wrote a 111 MB log. Run it in an interactive console window (normal user, no `sudo`).
- It installed into `/home/kinwise/qnx/qnxsoftwarecenter` and user configuration into `/home/kinwise/.qnx`. The installer's own auto-launch did not survive the end of its console; start the GUI with `~/qnx/qnxsoftwarecenter/qnxsoftwarecenter`.
- The Software Center bundles Java 17.0.12 and SWT 3.115 (GTK3). It started under WSLg with only cosmetic `Gtk-CRITICAL` scrollbar warnings. Whether the apt packages `default-jre` and `libswt-gtk-4-java` (step 5) were needed is **untested**; GTK3 libraries were already present.
- Software Center directory (`~/qnx`) and SDP directory (`~/qnx800`) are two separate directories; never point the Software Center at `~/qnx800`.
- **Phantom Install (observed 2026-12-09):** the Install dialog has a **Phantom Install** checkbox ("will install package meta-data but will not download and extract actual files"). With it ticked, the operation reports success and package counts while `~/qnx800` stays empty. Leave it **unticked** for a real install, and always verify `~/qnx800/qnxsdp-env.sh` exists afterwards. Verify 8.0.6 by the package `com.qnx.qnx800.patchset806` / `8.0.6.00398T202611040724L` in the installed set, not by the wizard row (the base row reads "8.0 ... Build 141").

---

## Recovery from the phantom install: the real 8.0.6 procedure (2026-12-09, run 10)

Evidence: `results/environment/2026-12-09_patchset806_vs_phantom_plan_comparison.txt`, `..._verify_sdp_806_negative_run_phantom_state.txt`.

**State found:** the Software Center shows *Active Installation: No Installations*; on disk a leftover p2 profile `com.qnx.qnx800_1` (status `new`, 0 units, not deleted) and an empty `/home/kinwise/qnx800`.

**Which workflow (decided from QNX's 8.0.6 release notes and the local catalogue, not from labels):**
- QNX's documented procedure for 8.0.6 is **Add Installation** -> in the New Installation Wizard expand *QNX Software Development Platform 8.0* and select *QNX Software Development Platform 8.0* -> on the Installation Properties page set **Update Policy = Conservative** -> finish the wizard. There is no separate "install the patchset" step, and an existing 8.0.x installation cannot be patched up to 8.0.6.
- **"Install Patchset" on the Welcome screen is NOT the route:** in the user guide it imports a patch-set *recipe file* that a team exported; it does not select `com.qnx.qnx800.patchset806`.
- `com.qnx.qnx800.patchset806` (8.0.6.00398T202611040724L) is a catalogue package of `type: patchset` that pins 260 packages to exact versions. The 231 packages the phantom run planned for this Linux host are **identical in id and version** to its pins; the other 29 pins are Windows-host packages (filter `osgi.os=win32`). So the Conservative baseline resolves to the 8.0.6 content. Typing `patchset806` in the Install dialog's filter lists nothing, so it is not selectable there either.
- **Consequence for verification:** do not require `patchset806` to appear as an installed item (unknown whether it will). Verify instead that the installed packages equal its pins: `python3 -I tools/verify_sdp_806.py` (read-only; NOT VERIFIED on the phantom state, exit 1; its VERIFIED path has not yet been exercised on a real install and the profile unit format is assumed, in which case it exits 2 INCONCLUSIVE and the installed set must be compared by hand).

**Required settings in the wizard:** name `qnx800`; folder `/home/kinwise/qnx800`; Update Policy Conservative; Target Architectures x86_64 only; Install experimental packages OFF (QNX documents that this flag resets to ON after a baseline install, so recheck it afterwards); Install debug symbols ON; **Phantom Install UNCHECKED** wherever it appears.

**Pre-flight (checked 2026-12-09):** all 231 package descriptors returned HTTP 200 (no sign of licence blocking at descriptor level; this does not prove the artifact downloads are entitled); all 231 are `stable`; 944 GB free; about 6.5 GB RAM available (guide minimum 4 GB). Expected download and disk size is **unknown from local metadata** (size fields are 0): read it from the wizard's Review Packages page and stop if it warns about disk space. Expected plan: 231 packages, 0 removed, 0 updated, including `host.linux.x86_64.qcc` and `host.mkqnximage`.

**If the leftover profile blocks the new installation** (an error about an existing profile or folder): do not delete anything yourself blindly. The documented removal (Advanced tab -> Remove Installation) needs an active installation, which does not exist, so the fix would be manual removal of the profile directory `~/.qnx/swupdate/swupdate_profiles/org.eclipse.equinox.p2.engine/profileRegistry/com.qnx.qnx800_1.profile` while the Software Center is closed. That is not documented by QNX; ask first.

### QSC command line on this machine (2.0.4) - observed 2026-12-09

- Binary: `~/qnx/qnxsoftwarecenter/qnxsoftwarecenter_clt`. Local, read-only options work without credentials (`-version`, `-listProfiles`, `-listInstalled`, `-listInstallationProperties`, `-testConnections`, and `-offline -listAccessible` over the cached mirrors).
- **Remote operations need authentication that the GUI session does not provide:** `-mirrorBaseline qnx800` without credentials fails with "Request requires authorization". The only documented credential options are `-myqnx.user`/`-myqnx.password` on the command line. Do not run remote CLI commands "to test" without credentials: the failed `-mirrorBaseline` left the catalogue repositories disabled in the Software Center's p2 settings until the next successful sync from the GUI (Welcome screen **Refresh**).
- This version has no `-setDebugSymbolsEnabled` option and no dry-run; `-installBaseline com.qnx.qnx800 -destination /home/kinwise/qnx800 -setPolicy conservative` would start installing immediately (untested). `-cleanInstall` and `-uninstallBaseline` delete installation files: never without explicit approval.
- Baseline package for 8.0.6 is `com.qnx.qnx800` (8.0.0.00141T202311271501L) with the Conservative policy; `com.qnx.qnx800.patchset806` is a pin-list package that names `com.qnx.qnx800` as its root.

## 2026-12-09 - Windows host: patchset 8.0.6 state and VirtualBox target (measured)
- QSC Available > Minor Release > Patchset shows `patchset806 8.0.6.00398T202611040724L`. Its Install dialog reports "Cannot complete the request" because all 233 applicable pinned packages are already installed; the aggregate is not offered as an item to install.
- Check with `python -I tools/verify_sdp_windows.py --sdp <root> --descriptor <patchset ResourceDescriptor.afd> --profile <profile.gz> --catalogue <cache>/metadata/.packages/metadata --out <dir>` (read-only; ~3 min with hashing).
  Windows stores QNX symlinks as copies: compare a link's content to its final target's digest, not to its own descriptor entry.
- The documented command-line route for a patchset is `qnxsoftwarecenter_clt -installPackage com.qnx.qnx800.patchset806/8.0.6.00398T202611040724L` (needs myQNX credentials; not run: credentials are the user's, and the GUI plan was already empty).
- Windows VirtualBox target: `mkqnximage --type=vbox --arch=x86_64 --hostname=timefence-qnx --ssh-ident=<pub key> --noprompt --build`; in a .bat use `call` or the script ends after mkqnximage; VirtualBox must be on PATH or in the default folder.
- If the host-only NIC fails with `VERR_INTNET_FLT_IF_NOT_FOUND`: `VBoxManage modifyvm <vm> --nic1 nat --natpf1 "ssh,tcp,127.0.0.1,2222,,22"`. OpenSSH client needs `Ciphers aes128-ctr` and `MACs hmac-sha2-256` for the guest sshd.
- With VirtualBox on the NEM/WHP backend, use `--cpus 1`; with 2 vCPUs timer wake-ups stalled while the other CPU was busy. Keep `paravirt kvm` (QNX does not boot with `none`).
- Repo paths with spaces break `cc1`; `scripts/windows/build_qnx.ps1` compiles in a space-free staging directory.

## 2026-12-10 - Status addendum (post-validation)
- Two separate facts, never to be merged: **content verification** of the `patchset806` pins (233/233 applicable pins verified against on-disk SHA-512; 28 N/A) is PASS; **aggregate registration** of `com.qnx.qnx800.patchset806` in the QNX Software Center is **not done** and is a **user-only** action (needs your myQNX credentials in the Command Line Tools `-installPackage` route). The assistant did not request or store credentials, did not alter any QSC database, did not create any package marker and attempted no unsupported install.
- The 233/233 result is a statement about files on disk. It is not a registration and does not make the installation officially patched.
- The Windows SDP at `%USERPROFILE%\qnx800` compiled the product, the harness workloads (including `tf_ipc`) and the target unit tests with `qcc -Werror` (0 warnings) on 2026-12-10. That was a compile only; nothing was run on the guest.
- The Linux/WSL route was not provisioned at the last check (2026-12-09: the WSL SDP directory was empty; not re-checked in this mission). It is not needed for the Windows/VirtualBox flow used for the evidence.
- Product status: **NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS.** Results apply only to VirtualBox 7.2.22 (NEM/WHP), QNX 8.0.0, 1 vCPU; no native-hardware or multicore claim.
