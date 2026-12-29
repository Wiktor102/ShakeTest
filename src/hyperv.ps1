# Hyper-V backend. virtualbox.ps1 defines the same functions.
# A machine is addressed only by the ID saved in its own vm.json, so other VMs are never touched.

$DiskExtension = 'vhdx'
$DefaultCpu = 4

function Test-Backend {
    if ((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').EditionID -match '^Core') {
        return 'Windows Home has no Hyper-V. Use: vmlab setup -Backend virtualbox'
    }
    if (!(Get-Command Get-VM -ErrorAction SilentlyContinue) -or !(Get-Service vmms -ErrorAction SilentlyContinue)) { return 'Hyper-V is not enabled.' }
    try { [void](Get-VM -ErrorAction Stop) } catch { return "Your account can't manage Hyper-V yet." }
    if (!(Test-Path "$LabRoot\tpm.bin")) { return 'The virtual TPM key is missing.' }
}

function New-BaseDisk([string]$Path) { [void](New-VHD -Path $Path -SizeBytes 80GB -Dynamic) }

function New-ChildDisk([string]$Path, [string]$Parent) { [void](New-VHD -Path $Path -ParentPath $Parent -Differencing) }

function Remove-Disk([string]$Path) { Remove-Item -LiteralPath $Path -Force }

# Returns what the other functions need to find the machine again.
function New-Machine([string]$Name, [string]$Folder, [string]$Disk, [string[]]$Iso, [int]$Cpu, [int]$MemoryGB) {
    $vm = New-VM -Name "vmlab-$Name" -Generation 2 -Path $Folder -VHDPath $Disk -MemoryStartupBytes ($MemoryGB * 1GB) -SwitchName 'Default Switch'
    try {
        Set-VM -VM $vm -ProcessorCount $Cpu -StaticMemory -AutomaticCheckpointsEnabled $false -CheckpointType Disabled -AutomaticStartAction Nothing -AutomaticStopAction TurnOff
        Set-VMKeyProtector -VM $vm -KeyProtector ([IO.File]::ReadAllBytes("$LabRoot\tpm.bin"))
        Enable-VMTPM -VM $vm
        Set-VMVideo -VM $vm -ResolutionType Single -HorizontalResolution 1440 -VerticalResolution 900
        foreach ($image in $Iso) { Add-VMDvdDrive -VM $vm -Path $image }
        Set-VMFirmware -VM $vm -BootOrder (@(Get-VMHardDiskDrive -VM $vm) + @(Get-VMDvdDrive -VM $vm))
    } catch { Remove-VM -VM $vm -Force; throw }
    @{ Id = $vm.Id.ToString() }
}

function Get-MachineState($Machine) { "$((Get-VM -Id $Machine.Id).State)".ToLower() }

function Start-Machine($Machine) { Start-VM -VM (Get-VM -Id $Machine.Id) }

function Stop-Machine($Machine) { Stop-VM -VM (Get-VM -Id $Machine.Id) -TurnOff -Force -WarningAction SilentlyContinue }

function Remove-Machine($Machine) { Remove-VM -VM (Get-VM -Id $Machine.Id) -Force }

function Connect-Machine($Machine, [pscredential]$Credential) { New-PSSession -VMId $Machine.Id -Credential $Credential }

# The virtual keyboard, mouse and screen are only available through WMI.
function Get-Device($Machine, [string]$Class) {
    Get-CimInstance -Namespace root\virtualization\v2 -ClassName $Class -Filter "SystemName='$($Machine.Id)'" | Select-Object -First 1
}

function Save-Screenshot($Machine, [string]$Path) {
    $screen = Get-Device $Machine Msvm_VideoHead
    $width = [uint16]$screen.CurrentHorizontalResolution
    $height = [uint16]$screen.CurrentVerticalResolution
    if (!$width) { throw 'The VM has no picture yet.' }
    $settings = Get-CimInstance -Namespace root\virtualization\v2 -ClassName Msvm_VirtualSystemSettingData -Filter "InstanceID='Microsoft:$($Machine.Id)'"
    $image = Get-CimInstance -Namespace root\virtualization\v2 -ClassName Msvm_VirtualSystemManagementService |
        Invoke-CimMethod -MethodName GetVirtualSystemThumbnailImage -Arguments @{ TargetSystem = $settings; WidthPixels = $width; HeightPixels = $height }
    # The size is wrong for a moment when the resolution changes. Copying too much data would crash PowerShell.
    if ($image.ImageData.Count -ne 2 * $width * $height) { throw 'The VM is changing its screen. Try again.' }

    Add-Type -AssemblyName System.Drawing
    $format = [Drawing.Imaging.PixelFormat]::Format16bppRgb565
    $bitmap = [Drawing.Bitmap]::new([int]$width, [int]$height, $format)
    $data = $bitmap.LockBits([Drawing.Rectangle]::new(0, 0, $width, $height), 'WriteOnly', $format)
    [Runtime.InteropServices.Marshal]::Copy([byte[]]$image.ImageData, 0, $data.Scan0, $image.ImageData.Count)
    $bitmap.UnlockBits($data)
    $bitmap.Save($Path, [Drawing.Imaging.ImageFormat]::Png)
    $bitmap.Dispose()
}

function Send-Scancodes($Machine, [byte[]]$Codes) {
    [void](Get-Device $Machine Msvm_Keyboard | Invoke-CimMethod -MethodName TypeScancodes -Arguments @{ Scancodes = $Codes })
}

function Send-Text($Machine, [string]$Text) {
    [void](Get-Device $Machine Msvm_Keyboard | Invoke-CimMethod -MethodName TypeText -Arguments @{ asciiText = $Text })
}

function Send-Click($Machine, [int]$X, [int]$Y) {
    $mouse = Get-Device $Machine Msvm_SyntheticMouse
    [void]($mouse | Invoke-CimMethod -MethodName SetAbsolutePosition -Arguments @{ horizontalPosition = $X; verticalPosition = $Y })
    [void]($mouse | Invoke-CimMethod -MethodName ClickButton -Arguments @{ buttonIndex = [uint32]1 })
}

function Open-Machine($Machine) { Start-Process vmconnect.exe -ArgumentList 'localhost', '-G', $Machine.Id }
