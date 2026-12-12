# XP1_APPROVAL_PACKET: read-only guest environment record

Written for: the TimeFence owner / engineering lead.

**Status: NOT APPROVED. Nothing here was executed.** XP-1 does not depend on AR-1-min (it deploys nothing and runs no file of ours); it only reads. It should come **before** the first AR-3 spin row because its output decides two open risks (section 4).

Shorthand: commands run in Git Bash in the `timefence` directory.

## 1. Purpose

Establish only what the next packets rely on: QNX build and architecture; the login identity; the process table and priorities (is `sshd` above the spinner's SCHED_RR 5?); which utilities exist; timer-related system facts; free space; whether `/tmp/tf-blocker` or `/dev/timefence` already exists. No hypothesis about S1/S2.

## 2. Classification of every command

All commands below are **read-only inspections** of the guest. None creates, modifies or removes a file, starts a process other than the command itself, changes a priority, loads a module or touches a device. The only guest-side effects are those of the SSH login itself (an `sshd` session and its shell process; login records such as `utmp`/`wtmp`/`lastlog` entries if this `sshd` writes them: **not checked**).

| # | Remote command | Class | Why |
|---|---|---|---|
| 1 | `uname -a` | read-only | QNX version/build, architecture, node name |
| 2 | `id` | read-only | confirms the login identity (the host config says `User root`) |
| 3 | `date` | read-only | guest clock reading, for correlating with later evidence |
| 4 | `pidin info` | read-only | CPU count, memory, kernel version |
| 5 | `pidin` | read-only | every process and thread with priority and state: shows `sshd`, `procnto`, any leftover TimeFence or probe process |
| 6 | `pidin ar` | read-only | the exact column layout that `probe_remote.sh` and `trace_wrapper.sh` parse |
| 7 | `pidin syspage=qtime` | read-only, **section name unverified** | the kernel's timer parameters (timer rate/load, cycles per second), the platform's own tick facts. If the section name is unknown the command prints an error and nothing else happens. |
| 8 | `pidin syspage=cpuinfo` | read-only, **section name unverified** | CPU model/flags as the guest sees them |
| 9 | `ls -ld /dev/timefence /tmp/tf-blocker 2>&1` | read-only (`stat`) | confirms no governor device and shows whether AR-1-min's target already exists |
| 10 | `ls -la /tmp 2>&1` | read-only | existing files in `/tmp` |
| 11 | `df -h /tmp /dev/shmem 2>&1` | read-only | free space; whether `/tmp` is on disk or RAM |
| 12 | `ls -l /proc/boot 2>&1` | read-only | the boot image contents (is the kernel `procnto-smp-instr`, which CI-1/CI-2 would need?) |
| 13 | `for c in id uname date cksum sha256sum wc head sed awk cat cp rm mkdir touch sleep tr on pidin sh ksh; do command -v $c >/dev/null 2>&1 && echo "present $c" || echo "MISSING $c"; done` | read-only (shell builtin) | which utilities the wrapper scripts need exist; whether `sha256sum` exists for a stronger copy check |
| 14 | `ls -l /system/bin/tracelogger /system/lib/libtracelog.so.1 /bin/tracelogger /usr/sbin/tracelogger /proc/boot/tracelogger 2>&1` | read-only | whether the tracer exists (CI-2 prerequisite; the tracer is **not** started) |

Excluded on purpose, because their side effects are not established or they are unrelated: `ifconfig`/`netstat` (not needed), `sysctl`, `ps` variants that touch other devices, anything with `-w` or a write flag, `slay`, `kill`, `mount`, `top`, and any command that opens `/dev/timefence`.

## 3. Exact command (copyable; run only after approval)

```
cd "/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence"
TS=$(date -u +%Y%m%d_%H%M%S)
D=results/qnx-gate/${TS}_xp1_env
[ ! -e "$D" ] && mkdir "$D" && ( PATH="/c/WINDOWS/System32/OpenSSH:$PATH" timeout 90 ssh -F "C:/tf-qnx/keys/ssh_config" -o ConnectTimeout=15 -o BatchMode=yes tf-qnx '
echo "## uname"; uname -a
echo "## id"; id
echo "## date"; date
echo "## pidin info"; pidin info
echo "## pidin"; pidin
echo "## pidin ar"; pidin ar
echo "## syspage qtime"; pidin syspage=qtime 2>&1
echo "## syspage cpuinfo"; pidin syspage=cpuinfo 2>&1
echo "## dev/timefence and tf-blocker"; ls -ld /dev/timefence /tmp/tf-blocker 2>&1
echo "## ls /tmp"; ls -la /tmp 2>&1
echo "## df"; df -h /tmp /dev/shmem 2>&1
echo "## proc/boot"; ls -l /proc/boot 2>&1
echo "## utilities"; for c in id uname date cksum sha256sum wc head sed awk cat cp rm mkdir touch sleep tr on pidin sh ksh; do command -v $c >/dev/null 2>&1 && echo "present $c" || echo "MISSING $c"; done
echo "## tracelogger"; ls -l /system/bin/tracelogger /system/lib/libtracelog.so.1 /bin/tracelogger /usr/sbin/tracelogger /proc/boot/tracelogger 2>&1
echo "## end"
' > "$D/xp1_readonly.txt" 2> "$D/xp1_stderr.txt"; echo "ssh_rc=$?" > "$D/xp1_rc.txt" ) ; ( cd "$D" && sha256sum xp1_readonly.txt xp1_stderr.txt xp1_rc.txt > SHA256SUMS ); cat "$D/xp1_rc.txt"
```
Properties: one SSH session; no pseudo-terminal; 90 s host timeout; the evidence directory is new (the command refuses to overwrite); nothing is retried. The block was extracted from this file and checked with `bash -n` (syntax only, not executed): OK; it contains exactly two single quotes (the opening and closing of the remote script). Being unexecuted, it can still fail on the guest (for example an unsupported `df -h` or `pidin` section); such a line prints an error and the rest still runs.

## 4. Decisions this output makes

| Output | Decision it enables |
|---|---|
| `pidin` priorities of `sshd` versus 5 (the spinner's SCHED_RR 5) | whether an ssh session stays responsive during AR-3 spin rows (the packets state "not checked") |
| `id` | whether the login is root (needed by CI-2; the config says root) |
| `/tmp/tf-blocker` exists? | whether AR-1-min will refuse (`AR1_TARGET_EXISTS`) |
| `ls -l /proc/boot` shows `procnto-smp-instr`? | whether CI-1 can ever answer INSTRUMENTED |
| `command -v` list | whether `on`, `pidin`, `sleep`, `cksum` exist (needed by `probe_remote.sh`); whether `sha256sum` exists |
| `pidin ar` layout | whether the wrapper's column assumption holds |
| `pidin syspage=qtime` | timer tick parameters as the guest kernel sees them (context for the 10 ms grid; not a cause by itself) |

## 5. VM and guest configuration facts that need no guest access

Already recorded read-only on the host (before this mission), `community_timer_diagnostic_20261210_144137/preflight/vm_timefence-qnx_showvminfo.txt`: `cpus=1`, `memory=1024`, `chipset="piix3"`, `hpet="off"`, `ioapic="on"`, `paravirtprovider="kvm"`, `hwvirtex="on"`, `nestedpaging="on"`, `cpuexecutioncap=100`, `nic1="nat"`, VirtualBox 7.2.22 on the Windows Hypervisor Platform backend. These are **not re-read** here. An optional host-side re-read (does not contact the guest, changes nothing) would be:

```
cd "/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence"
TS=$(date -u +%Y%m%d_%H%M%S); D=results/qnx-gate/${TS}_xp1b_vminfo; mkdir "$D" && VBoxManage showvminfo timefence-qnx --machinereadable > "$D/vm_timefence-qnx_showvminfo.txt" && VBoxManage list runningvms > "$D/runningvms.txt" && ( cd "$D" && sha256sum *.txt > SHA256SUMS )
```
This is **XP-1b**, a separate approval (host-side read of VirtualBox configuration; I have not run it and it is not needed unless you want the configuration re-confirmed after any change).

## 6. Stop conditions, cleanup, risk

* Stop: `ssh_rc` not 0 (including a host-key mismatch or timeout); no retry.
* Cleanup: none (no guest file is created; the host evidence directory stays).
* Risk: negligible. The unknowns are the two `pidin syspage=` section names (a wrong name prints an error) and the `sshd` login records.
* Not covered by this approval: AR-1-min, AR-3, CI-1, CI-2, XP-1b.
