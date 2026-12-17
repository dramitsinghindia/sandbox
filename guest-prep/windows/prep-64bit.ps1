<#
.SYNOPSIS
  Prepares a Windows 10/11 guest for CAPEv2 (64-bit agent support).
  Run from the CAPEGUEST CD in an elevated PowerShell:
    powershell -ExecutionPolicy Bypass -File D:\prep-64bit.ps1 -AutoLogonPassword 'P@ss'

  BEFORE running: turn OFF Tamper Protection in Windows Security, otherwise the
  Defender settings below are silently reverted.

  Uses guest-settings.json (written by install-offline.sh) from the same folder.
  For analysis VMs ONLY: this deliberately removes Windows security protections.

  REQUIRES: CAPE agent with 64-bit Python support (CAPE v2.5+)
#>
param(
  [string]$AgentDir = 'C:\cape',
  [string]$PythonDir = 'C:\Python3',
  [string]$AutoLogonUser = $env:USERNAME,
  [string]$AutoLogonPassword = ''
)
$ErrorActionPreference = 'Stop'
$src = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfg = Get-Content (Join-Path $src 'guest-settings.json') -Raw | ConvertFrom-Json

function Step($m) { Write-Host "[+] $m" -ForegroundColor Green }
function Try-Step($m, [scriptblock]$b) {
  try { & $b | Out-Null; Step $m } catch { Write-Warning "$m failed: $($_.Exception.Message)" }
}
function Set-Reg($path, $name, $value, $type = 'DWord') {
  if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
  New-ItemProperty -Path $path -Name $name -Value $value -PropertyType $type -Force | Out-Null
}

# --- 1. Static IP on the isolated network --------------------------------------
$nic = Get-NetAdapter | Where-Object Status -eq 'Up' | Select-Object -First 1
if (-not $nic) { throw 'No connected network adapter found.' }
Set-NetIPInterface -InterfaceIndex $nic.ifIndex -Dhcp Disabled
Get-NetIPAddress -InterfaceIndex $nic.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
  Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
Get-NetRoute -InterfaceIndex $nic.ifIndex -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
  Remove-NetRoute -Confirm:$false -ErrorAction SilentlyContinue
New-NetIPAddress -InterfaceIndex $nic.ifIndex -IPAddress $cfg.VmIp -PrefixLength $cfg.PrefixLength `
  -DefaultGateway $cfg.Gateway | Out-Null
Set-DnsClientServerAddress -InterfaceIndex $nic.ifIndex -ServerAddresses $cfg.Dns
Try-Step 'IPv6 disabled on adapter' { Disable-NetAdapterBinding -Name $nic.Name -ComponentID ms_tcpip6 }
Step "Network: $($cfg.VmIp)/$($cfg.PrefixLength) gw/dns $($cfg.Gateway) on '$($nic.Name)'"

# --- 2. Firewall, UAC, SmartScreen ---------------------------------------------
Try-Step 'Firewall disabled' { Set-NetFirewallProfile -Profile Domain, Public, Private -Enabled False }
Try-Step 'UAC disabled' {
  $p = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
  Set-Reg $p EnableLUA 0; Set-Reg $p ConsentPromptBehaviorAdmin 0; Set-Reg $p PromptOnSecureDesktop 0
}
Try-Step 'SmartScreen disabled' {
  Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' EnableSmartScreen 0
  Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer' SmartScreenEnabled 'Off' 'String'
}

# --- 3. Microsoft Defender -----------------------------------------------------
Try-Step 'Defender preferences' {
  Set-MpPreference -DisableRealtimeMonitoring $true -DisableBehaviorMonitoring $true `
    -DisableIOAVProtection $true -DisableScriptScanning $true -DisableBlockAtFirstSeen $true `
    -MAPSReporting 0 -SubmitSamplesConsent 2
}
Try-Step 'Defender policies' {
  $d = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'
  Set-Reg $d DisableAntiSpyware 1
  Set-Reg "$d\Real-Time Protection" DisableRealtimeMonitoring 1
  Set-Reg "$d\Real-Time Protection" DisableBehaviorMonitoring 1
  Set-Reg "$d\Real-Time Protection" DisableOnAccessProtection 1
  Set-Reg "$d\Spynet" SpynetReporting 0
  Set-Reg "$d\Spynet" SubmitSamplesConsent 2
}

# --- 4. Windows Update and noisy services --------------------------------------
Try-Step 'Windows Update policy' {
  $au = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
  Set-Reg $au NoAutoUpdate 1; Set-Reg $au AUOptions 1
}
foreach ($svc in 'wuauserv', 'UsoSvc', 'DiagTrack', 'WSearch') {
  Try-Step "Service $svc disabled" { Stop-Service $svc -Force -ErrorAction SilentlyContinue; Set-Service $svc -StartupType Disabled }
}
Try-Step 'Telemetry minimised' { Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' AllowTelemetry 0 }

# --- 5. Power / screen ---------------------------------------------------------
Try-Step 'Sleep, hibernation and screen timeout disabled' {
  powercfg /hibernate off
  powercfg /change standby-timeout-ac 0
  powercfg /change monitor-timeout-ac 0
  Set-Reg 'HKCU:\Control Panel\Desktop' ScreenSaveActive '0' 'String'
}

# --- 6. Python (64-bit) + wheels -----------------------------------------------
# CAPE v2.5+ supports 64-bit Python. Use the system Python 3.11+ from the Windows Store or python.org
$installer = Get-ChildItem $src -Filter 'python-*.exe' | Select-Object -First 1
if (-not $installer) { throw 'Python installer not found on the guest-tools CD.' }
if (-not (Test-Path "$PythonDir\python.exe")) {
  Step "Installing $($installer.Name) to $PythonDir (64-bit)"
  $p = Start-Process $installer.FullName -Wait -PassThru -ArgumentList `
    "/quiet InstallAllUsers=1 PrependPath=1 Include_test=0 Include_launcher=1 TargetDir=$PythonDir"
  if ($p.ExitCode -ne 0) { throw "Python installer exited with $($p.ExitCode)" }
}
$bits = & "$PythonDir\python.exe" -c "import struct;print(struct.calcsize('P')*8)"
if ($bits -ne '64') { Write-Warning "Python is $bits-bit; expected 64-bit for modern CAPE agent." }

# Install wheels (pillow for screenshots, etc.)
$wheels = Join-Path $src 'wheels'
$whl = @(Get-ChildItem $wheels -Filter *.whl -ErrorAction SilentlyContinue)
if ($whl.Count -gt 0) {
  & "$PythonDir\python.exe" -m pip install --no-index --find-links $wheels @($whl.FullName)
  Step "Installed wheels: $($whl.Name -join ', ')"
}

# --- 7. CAPE agent at logon ----------------------------------------------------
# Use pythonw.exe for background execution (no console window)
New-Item -ItemType Directory -Path $AgentDir -Force | Out-Null
Copy-Item (Join-Path $src 'agent.py') (Join-Path $AgentDir 'agent.pyw') -Force
$action    = New-ScheduledTaskAction -Execute "$PythonDir\pythonw.exe" -Argument "`"$AgentDir\agent.pyw`"" -WorkingDirectory $AgentDir
$trigger   = New-ScheduledTaskTrigger -AtLogOn -User $AutoLogonUser
$principal = New-ScheduledTaskPrincipal -UserId $AutoLogonUser -LogonType Interactive -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
               -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -StartWhenAvailable
Register-ScheduledTask -TaskName 'CapeAgent' -Action $action -Trigger $trigger -Principal $principal `
  -Settings $settings -Force | Out-Null
Step "Agent task registered ($AgentDir\agent.pyw, port $($cfg.AgentPort))"

# --- 8. Auto-logon -------------------------------------------------------------
if ($AutoLogonPassword) {
  $w = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
  Set-Reg $w AutoAdminLogon '1' 'String'
  Set-Reg $w DefaultUserName $AutoLogonUser 'String'
  Set-Reg $w DefaultPassword $AutoLogonPassword 'String'
  Set-Reg $w DefaultDomainName $env:COMPUTERNAME 'String'
  Step "Auto-logon enabled for $AutoLogonUser"
} else {
  Write-Warning 'No -AutoLogonPassword given: auto-logon NOT configured; the agent only starts after a manual logon.'
}

Write-Host ''
Step "Done. Reboot, let it log on, wait ~1 minute, then on the host run: sudo ./install-offline.sh snapshot"