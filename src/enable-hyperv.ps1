# The only part of vmlab that needs administrator rights. `vmlab setup` runs it once, or again after the restart
# if Hyper-V was off, because the TPM commands come with Hyper-V.
param([Parameter(Mandatory)][string]$UserSid, [Parameter(Mandatory)][string]$LabRoot)
$ErrorActionPreference = 'Stop'
try {
    if ((Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All).State -ne 'Enabled') {
        Write-Host 'Enabling Hyper-V...'
        [void](Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart)
    }

    # Members of this built-in group can manage VMs without an administrator prompt.
    if (!(Get-LocalGroupMember -SID S-1-5-32-578 | Where-Object { $_.SID.Value -eq $UserSid })) {
        Write-Host 'Adding your account to Hyper-V Administrators...'
        Add-LocalGroupMember -SID S-1-5-32-578 -Member $UserSid
    }

    # Windows 11 needs a virtual TPM. Its key can only be created by an administrator, then reused.
    if (!(Test-Path "$LabRoot\tpm.bin") -and (Get-Command New-HgsKeyProtector -ErrorAction SilentlyContinue)) {
        Write-Host 'Creating the virtual TPM key...'
        $owner = Get-HgsGuardian | Where-Object Name -eq UntrustedGuardian
        if (!$owner) { $owner = New-HgsGuardian -Name UntrustedGuardian -GenerateCertificates }
        [IO.File]::WriteAllBytes("$LabRoot\tpm.bin", (New-HgsKeyProtector -Owner $owner -AllowUntrustedRoot).RawData)
    }
} catch {
    Write-Host $_ -ForegroundColor Red
    [void](Read-Host 'Press Enter to close')
    exit 1
}
