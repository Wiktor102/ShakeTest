# Runs once inside the new Windows, elevated, at the first sign-in.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$lab = 'C:\vmlab'
New-Item -ItemType Directory $lab -Force | Out-Null
Start-Transcript "$lab\setup.log" | Out-Null
# Keeps an error on the screen, where `vmlab setup` takes a picture of it when it gives up.
trap { Write-Host "vmlab setup failed: $_" -ForegroundColor Red; Start-Sleep -Seconds 86400 }

function Set-Reg([string]$Key, [string]$Name, $Value, [string]$Type = 'DWord') {
    if (!(Test-Path $Key)) { New-Item $Key -Force | Out-Null }
    New-ItemProperty $Key $Name -Value $Value -PropertyType $Type -Force | Out-Null
}

# Always sign in to the desktop, with a password that never expires.
Set-LocalUser vmlab -PasswordNeverExpires $true
$winlogon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
Set-Reg $winlogon AutoAdminLogon '1' String
Set-Reg $winlogon DefaultUserName 'vmlab' String
Set-Reg $winlogon DefaultPassword 'vmlab' String
Remove-ItemProperty $winlogon AutoLogonCount -ErrorAction SilentlyContinue

# Never sleep, lock or blank the screen.
powercfg /change standby-timeout-ac 0
powercfg /change monitor-timeout-ac 0
powercfg /hibernate off
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization' NoLockScreen 1

# Every VM starts from the same old base, so background updates would slow down each one.
$policies = 'HKLM:\SOFTWARE\Policies\Microsoft'
Set-Reg "$policies\Windows\WindowsUpdate\AU" NoAutoUpdate 1
Set-Reg "$policies\WindowsStore" AutoDownload 2
Set-Reg "$policies\EdgeUpdate" UpdateDefault 0
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Schedule\Maintenance' MaintenanceDisabled 1

# No first-run pages, tips or suggested apps on top of the app being tested.
Set-Reg "$policies\Edge" HideFirstRunExperience 1
Set-Reg "$policies\Windows\CloudContent" DisableWindowsConsumerFeatures 1
Set-Reg "$policies\Windows\CloudContent" DisableSoftLanding 1
Set-Reg 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\UserProfileEngagement' ScoobeSystemSettingEnabled 0
Set-Reg 'HKCU:\Control Panel\Desktop' ForegroundLockTimeout 0 # Let started apps open in front.
Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Network\NewNetworkWindowOff' Off 1
Remove-ItemProperty 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' OneDrive* -ErrorAction SilentlyContinue

# PowerShell remoting over HTTPS. VirtualBox VMs are reached this way; Hyper-V has its own channel.
Enable-PSRemoting -SkipNetworkProfileCheck -Force | Out-Null
sc.exe config WinRM start= auto | Out-Null # Otherwise it starts two minutes after Windows.
$certificate = New-SelfSignedCertificate -DnsName vmlab -CertStoreLocation Cert:\LocalMachine\My -NotAfter (Get-Date).AddYears(5)
New-Item WSMan:\localhost\Listener -Transport HTTPS -Address * -CertificateThumbPrint $certificate.Thumbprint -Force | Out-Null
# Antivirus on the host may inspect the connection. By default, Windows then refuses the login.
Set-Item WSMan:\localhost\Service\Auth\CbtHardeningLevel None
New-NetFirewallRule -DisplayName 'vmlab remoting' -Direction Inbound -Protocol TCP -LocalPort 5986 -Action Allow | Out-Null
Set-ExecutionPolicy Bypass -Scope LocalMachine -Force

# Cua Driver sees and clicks the desktop. Its logon task runs elevated, so it can also drive installers.
$cua = "$env:ProgramFiles\cua-driver"
Copy-Item "$PSScriptRoot\cua-driver" $cua -Recurse -Force
Get-ChildItem $cua -File | ForEach-Object { $_.IsReadOnly = $false }
[Environment]::SetEnvironmentVariable('CUA_DRIVER_RS_TELEMETRY_ENABLED', '0', 'Machine')
[Environment]::SetEnvironmentVariable('Path', [Environment]::GetEnvironmentVariable('Path', 'Machine') + ";$cua", 'Machine')
$env:CUA_DRIVER_RS_TELEMETRY_ENABLED = '0'
& "$cua\cua-driver.exe" autostart enable
if ($LASTEXITCODE) { throw 'Cua Driver could not register its logon task.' }
# It gives up if the desktop isn't ready yet, so try again every minute. This does nothing while it runs.
$task = Get-ScheduledTask cua-driver-serve
$task.Triggers[0].Repetition = (New-ScheduledTaskTrigger -Once -At 0:00 -RepetitionInterval (New-TimeSpan -Minutes 1)).Repetition
$task | Set-ScheduledTask | Out-Null

# Finish .NET compilation now instead of in every new VM.
Get-ChildItem "$env:windir\Microsoft.NET\Framework*\v4*\ngen.exe" | ForEach-Object { & $_.FullName executeQueuedItems /nologo /silent }

Stop-Transcript | Out-Null
New-Item "$lab\ready" -Force | Out-Null
