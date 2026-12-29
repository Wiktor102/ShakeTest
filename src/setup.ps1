# `vmlab setup`: prepares this PC, then installs the Windows that every VM is copied from.

$IsoUrl = 'https://go.microsoft.com/fwlink/?linkid=2334167&clcid=0x409&culture=en-us&country=us'
$CuaVersion = '0.88.0'
$CuaSha256 = '6036137F22ABE69A80F8C7C5DD09B4E4178046F8C1B750AED4FB1200C1604E5C'

function Write-Step([string]$Text) { Write-Host "[$(Get-Date -Format HH:mm)] $Text" }

function Get-Download([string]$Url, [string]$Path) {
    if (Test-Path -LiteralPath $Path) { return }
    # curl.exe is part of Windows. It continues a download that was interrupted.
    & curl.exe --fail --location --retry 5 --continue-at - --silent --show-error --output "$Path.part" $Url
    if ($LASTEXITCODE) { throw "Could not download $Url" }
    Move-Item -LiteralPath "$Path.part" $Path
}

function New-IsoFile([string]$Folder, [string]$Path) {
    $image = New-Object -ComObject IMAPI2FS.MsftFileSystemImage
    $image.FileSystemsToCreate = 3 # ISO 9660 and Joliet
    $image.VolumeName = 'VMLAB'
    $image.Root.AddTree($Folder, $false)
    $result = $image.CreateResultImage()

    $read = [Runtime.InteropServices.ComTypes.IStream].GetMethod('Read')
    $buffer = [byte[]]::new($result.BlockSize)
    $file = [IO.File]::Create($Path)
    try {
        for ($block = 0; $block -lt $result.TotalBlocks; $block++) {
            [void]$read.Invoke($result.ImageStream, @($buffer, $buffer.Length, [IntPtr]::Zero))
            $file.Write($buffer, 0, $buffer.Length)
        }
    } finally { $file.Dispose() }
}

function Enable-HyperV {
    Write-Step 'Hyper-V needs administrator rights once. Approve the Windows prompt.'
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$PSScriptRoot\enable-hyperv.ps1`" -UserSid $sid -LabRoot `"$LabRoot`""
    $process = Start-Process powershell.exe -Verb RunAs -ArgumentList $arguments -Wait -PassThru
    if ($process.ExitCode) { throw 'Hyper-V was not set up.' }
}

# Windows already has this folder on every user's PATH, so vmlab also works in terminals that are already open.
$Launcher = "$env:LOCALAPPDATA\Microsoft\WindowsApps\vmlab"
$SkillLinks = "$HOME\.agents\skills\windows-vm-lab", "$HOME\.claude\skills\windows-vm-lab"

# Makes the `vmlab` command available and tells coding agents about it.
function Install-Command {
    Uninstall-Command
    $app = Split-Path $PSScriptRoot
    [IO.File]::WriteAllText("$Launcher.cmd", "@`"$app\bin\vmlab.cmd`" %*`r`n")
    [IO.File]::WriteAllText($Launcher, "#!/bin/sh`nexec `"$($app -replace '\\', '/')/bin/vmlab`" `"`$@`"`n")
    # PowerShell prefers a .ps1, which keeps quotes in arguments, but would refuse to run it under these policies.
    $policy = Get-ExecutionPolicy -List | Where-Object { $_.Scope -ne 'Process' -and $_.ExecutionPolicy -ne 'Undefined' } | Select-Object -First 1
    if ($policy -and $policy.ExecutionPolicy -notin 'Restricted', 'AllSigned') {
        [IO.File]::WriteAllText("$Launcher.ps1", "`$input | & '$($app -replace "'", "''")\bin\vmlab.ps1' @args`r`nexit `$LASTEXITCODE`r`n")
    }
    foreach ($link in $SkillLinks) {
        [void](New-Item -ItemType Directory (Split-Path $link) -Force)
        [void](New-Item -ItemType Junction -Path $link -Target "$app\skills\windows-vm-lab")
    }
}

function Uninstall-Command {
    Remove-Item $Launcher, "$Launcher.cmd", "$Launcher.ps1" -ErrorAction SilentlyContinue
    foreach ($link in $SkillLinks) {
        if ((Get-Item $link -ErrorAction SilentlyContinue).LinkType) { [IO.Directory]::Delete($link) } # Removes the link, not its target.
    }
}

function Remove-Base([string]$Folder) {
    Get-ChildItem $Folder -File | ForEach-Object { $_.IsReadOnly = $false; Remove-Disk $_.FullName }
    Remove-Item $Folder
}

# Also cleans up after a setup that was closed halfway.
function Remove-FailedBuild([string]$Build) {
    if (Test-Path "$Build\vm.json") {
        $machine = Read-Json "$Build\vm.json"
        try { Stop-Machine $machine } catch { }
        try { Remove-Machine $machine } catch { }
        try { Remove-Disk $machine.Disk } catch { }
        Remove-Item -LiteralPath (Split-Path $machine.Disk) -Recurse -Force -ErrorAction SilentlyContinue
    }
    Get-ChildItem $Build -Exclude lock | Remove-Item -Recurse -Force
}

function New-BaseImage([string]$Iso) {
    $build = "$Data\build"
    [void](New-Item -ItemType Directory $build -Force)
    try { $lock = [IO.File]::Open("$build\lock", 'OpenOrCreate', 'ReadWrite', 'None') } catch { throw 'Another setup is already running.' }
    Remove-FailedBuild $build
    $answers = New-Item -ItemType Directory "$build\answers\vmlab" -Force
    $base = New-Item -ItemType Directory "$Data\base\$(Get-Date -Format yyyyMMdd-HHmmss)"
    $disk = "$base\base.$DiskExtension"
    $machine = $null
    try {
        Write-Step "Downloading Cua Driver $CuaVersion..."
        $archive = "$Downloads\cua-driver-$CuaVersion.zip"
        Get-Download "https://github.com/trycua/cua/releases/download/cua-driver-rs-v$CuaVersion/cua-driver-rs-$CuaVersion-windows-x86_64.zip" $archive
        if ((Get-FileHash $archive).Hash -ne $CuaSha256) { Remove-Item $archive; throw 'The Cua Driver download is damaged. Try again.' }
        Expand-Archive $archive "$build\cua"
        Move-Item (Get-ChildItem "$build\cua")[0].FullName "$answers\cua-driver"
        Copy-Item "$PSScriptRoot\guest\autounattend.xml" "$build\answers"
        Copy-Item "$PSScriptRoot\guest\setup.ps1" $answers
        New-IsoFile "$build\answers" "$build\answers.iso"

        Write-Step 'Installing Windows. This takes 30-60 minutes...'
        New-BaseDisk $disk
        $machine = [pscustomobject](New-Machine base $build $disk @($Iso, "$build\answers.iso") $DefaultCpu 4)
        $machine | Add-Member @{ Name = 'base'; Disk = $disk }
        Write-Json "$build\vm.json" $machine
        Start-Machine $machine
        # The installer waits a few seconds for "Press any key to boot from CD or DVD". Z does nothing if it has
        # already started. Enter would press its Cancel button.
        foreach ($attempt in 1..20) { Start-Sleep -Seconds 1; try { Send-Scancodes $machine (0x2C, 0xAC) } catch { } }

        $deadline = (Get-Date).AddHours(2)
        $picture = ''
        while ($true) {
            Start-Sleep -Seconds 15
            # The installer's screen always moves. If it doesn't for 5 minutes, the VM froze during a restart.
            try { Save-Screenshot $machine "$build\screen.png"; $now = (Get-FileHash "$build\screen.png").Hash } catch { $now = '' }
            if (!$now -or $now -ne $picture) { $picture = $now; $changed = Get-Date }
            elseif ((Get-Date) -gt $changed.AddMinutes(5)) {
                Write-Step 'The VM froze. Turning it off and on...'
                Stop-Machine $machine
                Start-Machine $machine
                $changed = Get-Date
            }
            if ((Get-Date) -gt $deadline) { throw 'Windows did not finish installing within 2 hours.' }
            try { $session = Connect-Machine $machine $Credential } catch { continue }
            try { if (Invoke-Command -Session $session { Test-Path C:\vmlab\ready }) { break } } catch { } finally { Remove-PSSession $session }
        }

        Write-Step 'Windows is installed. Checking it after a restart...'
        Restart-LabMachine $machine
        $info = Invoke-Guest $machine {
            $license = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND Name LIKE 'Windows%'" | Select-Object -First 1
            $system = Get-CimInstance Win32_OperatingSystem
            @{ Windows = "$($system.Caption) $($system.Version)"; Minutes = $license.GracePeriodRemaining }
        }
        Invoke-Guest $machine { shutdown.exe /s /t 1 /f }
        for ($i = 0; $i -lt 90 -and (Get-MachineState $machine) -ne 'off'; $i++) { Start-Sleep -Seconds 1 }
        if ((Get-MachineState $machine) -ne 'off') { Stop-Machine $machine }
        Start-Sleep -Seconds 2
        Remove-Machine $machine
        $machine = $null
        Remove-Item "$build\vm.json"

        Set-ItemProperty $disk IsReadOnly $true
        Write-Json "$Data\base\base.json" @{ Disk = $disk; Windows = $info.Windows; Expires = (Get-Date).AddMinutes($info.Minutes).ToString('s') }

        # Existing VMs still need the disk they were copied from, so old ones go only when there are no VMs.
        if (!(Get-ChildItem $Vms)) {
            Get-ChildItem "$Data\base" -Directory | Where-Object FullName -ne $base.FullName | ForEach-Object { Remove-Base $_.FullName }
        }
    } catch {
        if ($machine) {
            try { Save-Screenshot $machine "$Data\setup-failed.png"; Write-Host "The installer's screen: $Data\setup-failed.png" } catch { }
        }
        Remove-FailedBuild $build
        try { Remove-Disk $disk } catch { }
        Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
        throw
    } finally {
        $lock.Dispose()
        Remove-Item -LiteralPath $build -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Install-Lab {
    $iso = Read-Option Iso
    $backend = Read-Option Backend
    $folder = Read-Option Data
    $rebuild = Read-Option Rebuild -Switch
    if ($Rest.Count) { throw "Unknown option '$($Rest[0])'. Run: vmlab help" }

    if (!$backend) {
        $isHome = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').EditionID -match '^Core'
        $backend = if ($Config) { $Config.Backend } elseif ($isHome) { 'virtualbox' } else { 'hyperv' }
    }
    if ($backend -notin 'hyperv', 'virtualbox') { throw '-Backend must be hyperv or virtualbox.' }
    $folder = if ($folder) { Resolve-OutFile $folder } elseif ($Config) { $Config.Data } else { $LabRoot }
    if ($Config -and $Config.Data -ne $folder -and (Get-ChildItem "$($Config.Data)\*\vms" -ErrorAction SilentlyContinue)) {
        throw "Remove the VMs in $($Config.Data) before moving the lab. Run: vmlab status"
    }
    $script:Config = [pscustomobject]@{ Backend = $backend; Data = $folder }
    $script:Downloads = "$folder\downloads"
    . Use-Backend
    [void](New-Item -ItemType Directory $LabRoot, $Downloads, $Vms -Force)

    $problem = Test-Backend
    if ($problem -and $backend -eq 'hyperv' -and $problem -notmatch 'Home') {
        Enable-HyperV
        if (Test-Backend) { throw 'Restart Windows, then run this command again.' }
    } elseif ($problem) { throw $problem }

    Write-Json $ConfigFile $Config
    Install-Command

    if ($rebuild -or !(Test-Path "$Data\base\base.json")) {
        if (!$iso) {
            Write-Step 'Downloading the Windows 11 Enterprise evaluation from Microsoft (7 GB)...'
            Get-Download $IsoUrl ($iso = "$Downloads\windows.iso")
        }
        New-BaseImage (Resolve-Path -LiteralPath $iso).ProviderPath
    }

    Write-Step 'Testing a VM...'
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $machine = New-LabMachine "test-$PID"
    Remove-LabMachine $machine
    Write-Step "Ready. A new VM takes about $([int]$watch.Elapsed.TotalSeconds) seconds. Next: vmlab help"
}

function Uninstall-Lab {
    if ($Config) {
        if (Get-ChildItem "$($Config.Data)\*\vms\*" -ErrorAction SilentlyContinue) { throw 'Remove the VMs first. Run: vmlab status' }
        foreach ($backend in 'hyperv', 'virtualbox') {
            $Config.Backend = $backend
            . Use-Backend
            Get-ChildItem "$Data\base" -Directory -ErrorAction SilentlyContinue | ForEach-Object { Remove-Base $_.FullName }
            Remove-Item -LiteralPath $Data -Recurse -Force -ErrorAction SilentlyContinue
        }
        Remove-Item -LiteralPath "$($Config.Data)\downloads" -Recurse -Force -ErrorAction SilentlyContinue
    }
    Uninstall-Command
    Remove-Item "$LabRoot\tpm.bin", $ConfigFile -Force -ErrorAction SilentlyContinue
    'Removed. Hyper-V or VirtualBox itself stays installed.'
}
