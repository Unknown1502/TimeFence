# VirtualBox NEM-to-HM readiness and switch guide

## Safety and current findings

This is an owner-executed guide only. No Windows feature, boot setting, VM setting, or security control was changed for this task. Disabling the Windows hypervisor can disable Virtualization-Based Security (VBS), Hypervisor-Protected Code Integrity (HVCI/Memory Integrity), Credential Guard, or dependent workloads. Obtain explicit owner/security approval and an approved maintenance window before any switch.

Observed on this host:

| Check | Result |
|---|---|
| `systeminfo` | Reports that a hypervisor has been detected. |
| `Win32_DeviceGuard` CIM query | `VirtualizationBasedSecurityStatus=2`; `SecurityServicesConfigured={2}` and `SecurityServicesRunning={2}`. Service ID 2 is HVCI/Memory Integrity. |
| `Get-WindowsOptionalFeature -Online` | The read-only query returned “requires elevation”; Hyper-V, Virtual Machine Platform, and Windows Hypervisor Platform feature states are **unknown** from this session. |
| `bcdedit` | `/enum all` did not show a readable `hypervisorlaunchtype`; the attempted `{current}` query returned an invalid-entry error. The current boot setting is **not established**. |
| `VBoxManage showvminfo timefence-qnx --machinereadable` | VM is running with 1 vCPU, `hwvirtex=on`, HPET off, APIC/IOAPIC on, x2APIC off, NAT SSH forwarding `127.0.0.1:2222` to guest port 22. |
| Current `VBox.log` | `NEMR3Init: Snail execution mode is active`; GIP `u32UpdateHz=93`, `u32UpdateIntervalNS=10741500`; `fSupportsTscDeadline=false`. This is NEM/WHP, not native HM. |

These observations show that a Windows hypervisor is active and HVCI is running. They do not prove which optional Windows feature or policy started it. Run the following in an elevated PowerShell window to complete read-only inventory:

```powershell
systeminfo.exe | Select-String -Pattern 'hypervisor|Hyper-V Requirements'
bcdedit.exe /enum all
foreach ($feature in @(
  'Microsoft-Hyper-V-All',
  'VirtualMachinePlatform',
  'HypervisorPlatform'
)) {
  Get-WindowsOptionalFeature -Online -FeatureName $feature |
    Select-Object FeatureName, State
}
Get-CimInstance -ClassName Win32_DeviceGuard `
  -Namespace root\Microsoft\Windows\DeviceGuard |
  Select-Object VirtualizationBasedSecurityStatus,
    SecurityServicesConfigured, SecurityServicesRunning
```

Also check whether Device Guard/VBS is policy-managed (`gpresult /scope computer /h <approved-report-path>`) and whether Credential Guard is enabled or UEFI-locked. Do not assume disabling Windows optional features alone will stop VBS/HVCI.

The current VM/log checks can be repeated read-only with:

```powershell
& 'C:\Program Files\Oracle\VirtualBox\VBoxManage.exe' `
  showvminfo 'timefence-qnx' --machinereadable
Select-String `
  -Path 'C:\tf-qnx\vbox\local\vbox_files\timefence-qnx\Logs\VBox.log' `
  -Pattern 'NEMR3Init|Snail execution|u32UpdateIntervalNS|fSupportsTscDeadline'
```

## Owner-run switch procedure (conditional)

Proceed only if the owner accepts the security impact, policy permits disabling the hypervisor/VBS controls, no dependent VM/WSL/Docker/Android workloads are needed, and the current boot configuration has been recorded. Do not use this procedure on a managed device without the security administrator.

### 1. Save current state

In elevated PowerShell:

```powershell
$backup = Join-Path $env:USERPROFILE 'Desktop\bcd-before-vbox-hm.bak'
bcdedit.exe /export $backup
bcdedit.exe /enum all
foreach ($feature in @(
  'Microsoft-Hyper-V-All',
  'VirtualMachinePlatform',
  'HypervisorPlatform'
)) {
  Get-WindowsOptionalFeature -Online -FeatureName $feature |
    Select-Object FeatureName, State
}
```

Record which optional features were enabled and the exact `hypervisorlaunchtype` value (or absence) for the active loader. Keep the BCD export and record local.

### 2. Disable only with separate approval

If policy/security owners approve and the inventory shows these features are enabled, the following commands disable them without restarting immediately:

```powershell
Disable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -NoRestart
Disable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -NoRestart
Disable-WindowsOptionalFeature -Online -FeatureName HypervisorPlatform -NoRestart
bcdedit.exe /set '{current}' hypervisorlaunchtype off
```

If the current entry is not accepted by `bcdedit` on this installation, stop and use the exact identifier shown by the elevated `bcdedit /enum all`; do not guess an identifier. These commands do **not** disable a policy-managed VBS/HVCI or UEFI-locked Credential Guard configuration. Have the security owner handle those controls through the approved policy/UI workflow; do not use an undocumented registry workaround. If HVCI/VBS remains running after reboot, VirtualBox may remain on NEM.

Reboot only after the owner has approved the outage:

```powershell
Restart-Computer
```

After reboot, repeat the read-only inventory. Start the existing VM without changing its hardware configuration:

```powershell
& 'C:\Program Files\Oracle\VirtualBox\VBoxManage.exe' startvm 'timefence-qnx' --type headless
```

Inspect the fresh VM log and `showvminfo` output. Require affirmative HM/VT-x or AMD-V evidence and absence of NEM/Snail initialization. If `VBox.log` still reports NEM/WHP, stop: the switch did not qualify. There is no `VBoxManage modifyvm` option that forces HM while Windows withholds VT-x/AMD-V from VirtualBox.

### 3. Reversal

Restore only features that were enabled before the change, then restore the recorded boot setting. For a host whose recorded setting was `auto`:

```powershell
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart
Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -All -NoRestart
Enable-WindowsOptionalFeature -Online -FeatureName HypervisorPlatform -All -NoRestart
bcdedit.exe /set '{current}' hypervisorlaunchtype auto
Restart-Computer
```

If the boot entry had no explicit `hypervisorlaunchtype` before the experiment, restore that state instead of writing `auto`:

```powershell
bcdedit.exe /deletevalue '{current}' hypervisorlaunchtype
```

If VBS/HVCI or Credential Guard was changed through approved policy/UI controls, reverse those exact changes through the same owner-managed mechanism. The BCD export is a recovery backup, not permission to restore or alter a managed system unilaterally.

## Qualification after a backend switch

Backend change alone is not evidence of an S2 pass. On the same QNX image, CPU count, workload, and probe build:

1. Save the new `VBox.log`, `showvminfo --machinereadable`, host `systeminfo`, and Device Guard state.
2. Confirm the engine is native HM and record timer/APIC/GIP settings.
3. Repeat the same TimeFence-free timer probe and report sample count, p50, p95, p99, max, load, and measurement method.
4. Only if the diagnostic qualifies, run separately approved unchanged-threshold S1 adaptive, S1 hard, and S2 acceptance tests.

A native-HM configuration is not automatically a QNX-qualified platform. Do not claim S1/S2 acceptance from backend identification or a host-model result.
