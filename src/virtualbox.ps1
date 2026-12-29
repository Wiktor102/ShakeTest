# VirtualBox backend. hyperv.ps1 defines the same functions.
# A machine is addressed only by the ID saved in its own vm.json, so other VMs are never touched.

$DiskExtension = 'vdi'
# VirtualBox shares the CPU with the Windows hypervisor on most PCs. With 4 CPUs, guests froze for minutes.
$DefaultCpu = 2

function Get-VBoxManage {
    $folder = $env:VBOX_MSI_INSTALL_PATH, "$env:ProgramFiles\Oracle\VirtualBox" | Where-Object { $_ -and (Test-Path "$_\VBoxManage.exe") } | Select-Object -First 1
    if ($folder) { Join-Path $folder 'VBoxManage.exe' }
}

function Invoke-VBox {
    $start = [Diagnostics.ProcessStartInfo]::new((Get-VBoxManage))
    $start.Arguments = ($args | ForEach-Object { '"' + ("$_" -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"' }) -join ' '
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $process = [Diagnostics.Process]::Start($start)
    $output = $process.StandardOutput.ReadToEndAsync()
    $errors = $process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    # A VM started by this command can keep the pipes open, so don't wait for them to close.
    [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($output, $errors), 1000)
    if ($process.ExitCode) {
        $detail = if ($errors.IsCompleted) { $errors.Result.Trim() }
        throw "VirtualBox could not run '$($args[0])'. $detail"
    }
    if ($output.IsCompleted) { $output.Result -split '\r?\n' }
}

function Test-Backend {
    if (!(Get-VBoxManage)) { return 'VirtualBox is not installed. Install it with: winget install Oracle.VirtualBox --source winget' }
}

function New-BaseDisk([string]$Path) {
    [void](Invoke-VBox createmedium disk --filename $Path --size 81920)
}

function New-ChildDisk([string]$Path, [string]$Parent) {
    [void](Invoke-VBox createmedium disk --filename $Path --diffparent $Parent)
}

function Remove-Disk([string]$Path) {
    [void](Invoke-VBox closemedium disk $Path)
    Remove-Item -LiteralPath $Path -Force
}

# Returns what the other functions need to find the machine again.
function New-Machine([string]$Name, [string]$Folder, [string]$Disk, [string[]]$Iso, [int]$Cpu, [int]$MemoryGB) {
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $port = $listener.LocalEndpoint.Port
    $listener.Stop()

    $id = [guid]::NewGuid().ToString()
    [void](Invoke-VBox createvm --name "vmlab-$Name" --uuid $id --ostype Windows11_64 --basefolder $Folder --register)
    try {
        # Windows sometimes freezes while it restarts. With the default paravirtualization, that was one in three times.
        [void](Invoke-VBox modifyvm $id --memory ($MemoryGB * 1024) --cpus $Cpu --firmware efi --tpm-type '2.0' --rtc-use-utc on --paravirt-provider minimal `
            --vram 128 --graphicscontroller vboxsvga --mouse usbtablet --usb-ohci off --usb-xhci on --audio-enabled off `
            --clipboard-mode disabled --drag-and-drop disabled --boot1 disk --boot2 dvd --boot3 none --boot4 none `
            --nic1 nat --nat-pf1 "remoting,tcp,127.0.0.1,$port,,5986")
        foreach ($step in 'inituefivarstore', 'enrollmssignatures', 'enrollorclpk') { [void](Invoke-VBox modifynvram $id $step) }
        [void](Invoke-VBox modifynvram $id secureboot --enable)
        [void](Invoke-VBox setextradata $id VBoxInternal2/EfiGraphicsResolution 1440x900)
        [void](Invoke-VBox storagectl $id --name SATA --add sata --portcount 4)
        [void](Invoke-VBox storageattach $id --storagectl SATA --port 0 --type hdd --medium $Disk --nonrotational on)
        $slot = 1
        foreach ($image in $Iso) {
            [void](Invoke-VBox storageattach $id --storagectl SATA --port $slot --type dvddrive --medium $image)
            $slot++
        }
    } catch { Remove-Machine @{ Id = $id }; throw }
    @{ Id = $id; Port = $port }
}

function Get-MachineState($Machine) {
    $state = Invoke-VBox showvminfo $Machine.Id --machinereadable | Where-Object { $_ -match '^VMState="(.+)"' } | Select-Object -First 1
    if ($state -match 'poweroff|aborted"') { 'off' } else { $state -replace '^VMState="|"$' }
}

function Start-Machine($Machine) { [void](Invoke-VBox startvm $Machine.Id --type headless) }

function Stop-Machine($Machine) {
    if ((Get-MachineState $Machine) -ne 'off') { [void](Invoke-VBox controlvm $Machine.Id poweroff) }
    Start-Sleep -Seconds 2 # VirtualBox reports "off" slightly before it unlocks the VM.
}

function Remove-Machine($Machine) {
    # Detached first: VirtualBox could otherwise delete the disk, and even the base it was made from.
    try { [void](Invoke-VBox storageattach $Machine.Id --storagectl SATA --port 0 --medium none) } catch { }
    [void](Invoke-VBox unregistervm $Machine.Id --delete)
}

function Connect-Machine($Machine, [pscredential]$Credential) {
    $options = New-PSSessionOption -SkipCACheck -SkipCNCheck -SkipRevocationCheck -OpenTimeout 20000
    New-PSSession -ComputerName 127.0.0.1 -Port $Machine.Port -UseSSL -Credential $Credential -SessionOption $options
}

function Save-Screenshot($Machine, [string]$Path) { [void](Invoke-VBox controlvm $Machine.Id screenshotpng $Path) }

function Send-Scancodes($Machine, [byte[]]$Codes) {
    $hex = $Codes | ForEach-Object { $_.ToString('x2') }
    [void](Invoke-VBox controlvm $Machine.Id keyboardputscancode @hex)
}

function Send-Text($Machine, [string]$Text) { [void](Invoke-VBox controlvm $Machine.Id keyboardputstring $Text) }

function Send-Click($Machine, [int]$X, [int]$Y) {
    # VBoxManage has no mouse command, but VirtualBox's COM interface does.
    $session = New-Object -ComObject VirtualBox.Session
    (New-Object -ComObject VirtualBox.VirtualBox).FindMachine($Machine.Id).LockMachine($session, 1)
    try {
        $mouse = $session.Console.Mouse
        # Coordinates start at 1. The last argument is the pressed button.
        $mouse.PutMouseEventAbsolute($X + 1, $Y + 1, 0, 0, 0)
        Start-Sleep -Milliseconds 100
        $mouse.PutMouseEventAbsolute($X + 1, $Y + 1, 0, 0, 1)
        Start-Sleep -Milliseconds 80
        $mouse.PutMouseEventAbsolute($X + 1, $Y + 1, 0, 0, 0)
    } finally { $session.UnlockMachine() }
}

function Open-Machine($Machine) { [void](Invoke-VBox startvm $Machine.Id --type separate) }
