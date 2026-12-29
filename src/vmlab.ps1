# The vmlab command. Works in Windows PowerShell 5.1 and PowerShell 7.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$Usage = @'
vmlab: disposable Windows 11 VMs for testing apps and installers

  vmlab setup                          Install Windows once (30-60 minutes). Safe to run again.
      -Iso <file>                      Use this Windows 11 Enterprise Evaluation ISO instead of downloading it
      -Backend hyperv|virtualbox       Default: hyperv, or virtualbox on Windows Home
      -Data <folder>                   Where to keep the VMs (about 30 GB)
      -Rebuild                         Install a fresh Windows, for example when the evaluation expires
  vmlab status                         Show the lab and its VMs
  vmlab uninstall                      Delete everything that setup made

  vmlab new [name]                     Create and start a clean VM, print its name
      -Cpu <n> -Memory <GB>
  vmlab exec <vm> <command>            Run PowerShell as administrator, off screen. Returns its exit code
  vmlab exec <vm> -File <script.ps1>   Same, from a file. Or -Stdin, to pipe the command in
  vmlab start <vm> [-Admin] <program> [arguments]
                                       Open a program on the VM's desktop, as a normal user or as administrator
  vmlab copy <from> <to>               Copy a file or folder. Write VM paths as <vm>:C:\path
  vmlab restart <vm>                   Restart Windows and wait for the desktop. Also rescues a frozen VM
  vmlab remove <vm>                    Delete the VM

  vmlab screenshot <vm> [file.png]     Save what is on the screen, print the path
  vmlab click <vm> <x> <y>             Click a point on the screenshot
  vmlab type <vm> <text>               Type text
  vmlab key <vm> <keys>                Press keys, for example: enter, alt+y, ctrl+shift+esc
  vmlab cua <vm> <tool> [json]         Run a Cua Driver tool, for example: list_windows
      -Out <file.png>                  Save the picture the tool returns
      -Stdin                           Pipe the JSON in, for shells that remove its quotes
  vmlab open <vm>                      Watch the VM in a window
'@

$LabRoot = Join-Path $env:LOCALAPPDATA 'vmlab'
$ConfigFile = Join-Path $LabRoot 'config.json'
$GuestUser = 'vmlab' # Also the password. The VM is only reachable from this PC.
$Credential = [pscredential]::new($GuestUser, (ConvertTo-SecureString $GuestUser -AsPlainText -Force))
$CuaExe = 'C:\Program Files\cua-driver\cua-driver.exe'

$Rest = [Collections.Generic.List[string]]::new()
$args | ForEach-Object { $Rest.Add("$_") }
if ([Console]::IsOutputRedirected) { try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch { } }

# Using $input here would make every command wait for standard input to close, which an agent's shell may never do.
function Read-StandardInput {
    if ($PipedInput) { $PipedInput -join "`n" } # Set by bin\vmlab.ps1.
    else { [IO.StreamReader]::new([Console]::OpenStandardInput(), [Text.Encoding]::UTF8).ReadToEnd() }
}

function Read-Next([string]$What) {
    if (!$Rest.Count) { throw "Missing $What. Run: vmlab help" }
    $value = $Rest[0]
    $Rest.RemoveAt(0)
    $value
}

# Takes "-Name value" (or just "-Name" with -Switch) out of the arguments.
function Read-Option([string]$Name, [switch]$Switch) {
    $index = $Rest.FindIndex([Predicate[string]] { param($item) $item -eq "-$Name" })
    if ($index -lt 0) { return }
    $Rest.RemoveAt($index)
    if ($Switch) { return $true }
    if ($index -ge $Rest.Count) { throw "-$Name needs a value." }
    $value = $Rest[$index]
    $Rest.RemoveAt($index)
    $value
}

function Read-Json([string]$Path) { Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json }

function Write-Json([string]$Path, $Value) { $Value | ConvertTo-Json | Set-Content -LiteralPath $Path -Encoding UTF8 }

function Resolve-OutFile([string]$Path) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path) }

# Each backend has its own base image and VMs, so switching between them keeps both.
function Use-Backend {
    $script:Data = "$($Config.Data)\$($Config.Backend)"
    $script:Vms = "$Data\vms"
    . "$PSScriptRoot\$($Config.Backend).ps1"
}

function Get-Machine([string]$Name = (Read-Next 'VM name')) {
    if ($Name -notmatch '^[\w-]+$' -or !(Test-Path "$Vms\$Name\vm.json")) { throw "There is no VM named '$Name'. Run: vmlab status" }
    Read-Json "$Vms\$Name\vm.json"
}

function Connect-Guest($Machine, [int]$Seconds = 120) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ($true) {
        try { return Connect-Machine $Machine $Credential } catch { $reason = $_ }
        if ((Get-MachineState $Machine) -eq 'off') { throw "VM '$($Machine.Name)' is off." }
        if ((Get-Date) -gt $deadline) { throw "VM '$($Machine.Name)' did not answer within $Seconds seconds. See its screen with: vmlab screenshot $($Machine.Name)`n$reason" }
        Start-Sleep -Seconds 1
    }
}

function Invoke-Guest($Machine, [scriptblock]$Script, [object[]]$Arguments = @(), [int]$Seconds = 120) {
    $session = Connect-Guest $Machine $Seconds
    try { Invoke-Command -Session $session -ScriptBlock $Script -ArgumentList $Arguments } finally { Remove-PSSession $session }
}

# Ready means signed in, with the taskbar showing and Cua Driver answering.
function Wait-Desktop($Machine, [int]$Seconds = 300) {
    $session = Connect-Guest $Machine $Seconds
    try {
        Invoke-Command -Session $session -ArgumentList $CuaExe -ScriptBlock {
            param($Cua)
            $deadline = (Get-Date).AddMinutes(3)
            while (!(Get-Process explorer -ErrorAction SilentlyContinue) -or "$(& $Cua status 2>&1)" -notmatch 'is running') {
                if ((Get-Date) -gt $deadline) { throw 'Windows started, but its desktop or Cua Driver did not.' }
                # Cua Driver starts at sign-in, but gives up if the desktop isn't there yet.
                if (Get-Process explorer -ErrorAction SilentlyContinue) { Start-ScheduledTask cua-driver-serve }
                Start-Sleep -Seconds 1
            }
        }
    } finally { Remove-PSSession $session }
}

# VirtualBox VMs sometimes freeze while Windows restarts, so this turns a VM that doesn't come back off and on.
function Restart-LabMachine($Machine) {
    $getBootTime = { (Get-CimInstance Win32_OperatingSystem).LastBootUpTime }
    $restarted = $false
    try {
        $before = Invoke-Guest $Machine $getBootTime -Seconds 15
        Invoke-Guest $Machine { shutdown.exe /r /t 0 /f }
        $deadline = (Get-Date).AddMinutes(3)
        while (!$restarted -and (Get-Date) -lt $deadline) {
            Start-Sleep -Seconds 2
            try { $restarted = ((Invoke-Guest $Machine $getBootTime -Seconds 15) - $before).TotalSeconds -gt 10 } catch { }
        }
    } catch { }
    if (!$restarted) {
        if ((Get-MachineState $Machine) -ne 'off') { Stop-Machine $Machine }
        Start-Machine $Machine
    }
    Wait-Desktop $Machine
}

function New-LabMachine([string]$Name, [int]$Cpu, [int]$MemoryGB) {
    $base = Read-Json "$Data\base\base.json"
    $days = [math]::Floor(([datetime]$base.Expires - (Get-Date)).TotalDays)
    if ($days -lt 0) { throw 'The Windows evaluation in the base image has expired. Run: vmlab setup -Rebuild' }
    if ($days -lt 7) { Write-Warning "The Windows evaluation expires in $days days. Renew it with: vmlab setup -Rebuild" }
    if ($Name -notmatch '^[\w-]{2,40}$') { throw 'A VM name needs 2 to 40 letters, digits, - or _.' }
    if (Test-Path "$Vms\$Name") { throw "A VM named '$Name' already exists." }
    if (!$Cpu) { $Cpu = $DefaultCpu }
    if (!$MemoryGB) { $MemoryGB = 4 }

    $folder = (New-Item -ItemType Directory "$Vms\$Name").FullName
    $machine = $null
    try {
        New-ChildDisk "$folder\disk.$DiskExtension" $base.Disk
        $machine = [pscustomobject](New-Machine $Name $folder "$folder\disk.$DiskExtension" @() $Cpu $MemoryGB)
        $machine | Add-Member @{ Name = $Name; Created = (Get-Date).ToString('s'); CreatedFrom = "$PWD" }
        Write-Json "$folder\vm.json" $machine
        Start-Machine $machine
        Wait-Desktop $machine
    } catch {
        # Leave a VM that did start, so that its screen can be inspected.
        if (!$machine) {
            try { Remove-Disk "$folder\disk.$DiskExtension" } catch { }
            Remove-Item -LiteralPath $folder -Recurse -Force
        }
        throw
    }
    $machine
}

function Remove-LabMachine($Machine) {
    if ((Get-MachineState $Machine) -ne 'off') { Stop-Machine $Machine }
    Remove-Machine $Machine
    Remove-Disk "$Vms\$($Machine.Name)\disk.$DiskExtension"
    Remove-Item -LiteralPath "$Vms\$($Machine.Name)" -Recurse -Force
}

# PC keyboard codes, which both hypervisors accept. 0xE0 marks the extended keys.
$Scancodes = @{
    esc = 0x01; backspace = 0x0E; tab = 0x0F; enter = 0x1C; space = 0x39; ctrl = 0x1D; shift = 0x2A; alt = 0x38
    win = 0xE0, 0x5B; up = 0xE0, 0x48; down = 0xE0, 0x50; left = 0xE0, 0x4B; right = 0xE0, 0x4D
    home = 0xE0, 0x47; end = 0xE0, 0x4F; pageup = 0xE0, 0x49; pagedown = 0xE0, 0x51; insert = 0xE0, 0x52; delete = 0xE0, 0x53
    f11 = 0x57; f12 = 0x58
}
1..10 | ForEach-Object { $Scancodes["f$_"] = 0x3A + $_ }
foreach ($row in @(0x02, '1234567890-='), @(0x10, 'qwertyuiop[]'), @(0x1E, "asdfghjkl;'"), @(0x2C, 'zxcvbnm,./')) {
    for ($i = 0; $i -lt $row[1].Length; $i++) { $Scancodes[[string]$row[1][$i]] = $row[0] + $i }
}

function ConvertTo-Scancodes([string]$Keys) {
    $down = @(); $up = @()
    foreach ($key in $Keys.ToLower() -split '\+') {
        $code = @($Scancodes[$key])
        if (!$code[0]) { throw "Unknown key '$key'. Known keys: $(($Scancodes.Keys | Sort-Object) -join ' ')" }
        $down += $code
        $released = @($code); $released[-1] = $released[-1] -bor 0x80
        $up = $released + $up
    }
    [byte[]]($down + $up)
}

# Runs PowerShell in the VM and streams its output as plain text.
function Invoke-GuestCommand($Machine, [string]$Code) {
    Invoke-Guest $Machine {
        param($Code)
        $ProgressPreference = 'SilentlyContinue'
        # Programs only print UTF-8 with a console, which a remote session lacks. PowerShell can make a hidden one.
        [psobject].Assembly.GetType('System.Management.Automation.ConsoleVisibility').GetMethod('AllocateHiddenConsole', [Reflection.BindingFlags]'Static,Public,NonPublic').Invoke($null, $null) | Out-Null
        $OutputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
        # Remoting brings the language of the host's user along.
        [Threading.Thread]::CurrentThread.CurrentCulture = [Threading.Thread]::CurrentThread.CurrentUICulture = 'en-US'
        $global:LASTEXITCODE = 0
        $failed = $false
        # Only a script file passes on the code of "exit 3".
        $file = "$env:TEMP\vmlab-$([guid]::NewGuid()).ps1"
        [IO.File]::WriteAllText($file, $Code, [Text.Encoding]::UTF8)
        try {
            & $file 2>&1 |
                ForEach-Object { if ("$($_.FullyQualifiedErrorId)" -like 'NativeCommandError*') { "$_" } else { $_ } } |
                Out-String -Stream -Width 300
        } catch { ($_ | Out-String).TrimEnd(); $failed = $true }
        Remove-Item $file
        [pscustomobject]@{ VmlabExitCode = if ($LASTEXITCODE) { $LASTEXITCODE } else { [int]$failed } }
    } $Code | ForEach-Object {
        if ($_ -is [string]) { $_ } else { $script:ExitCode = $_.VmlabExitCode }
    }
}

function Start-GuestProgram($Machine, [string]$Program, [string]$Arguments, [bool]$Admin) {
    Invoke-Guest $Machine {
        param($Program, $Arguments, $Admin)
        # Only a scheduled task can open a window on the signed-in desktop from here.
        # ShellExec_RunDLL behaves like a double-click: it opens documents and shows UAC prompts.
        $action = New-ScheduledTaskAction -Execute rundll32.exe -Argument "shell32.dll,ShellExec_RunDLL `"$Program`" $Arguments" -WorkingDirectory $env:PUBLIC
        $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel $(if ($Admin) { 'Highest' } else { 'Limited' })
        # The default task priority is below normal, which made apps look slow.
        $settings = New-ScheduledTaskSettingsSet -Priority 4 -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit 0
        $task = Register-ScheduledTask -TaskName "vmlab-$([guid]::NewGuid())" -Action $action -Principal $principal -Settings $settings
        $task | Start-ScheduledTask
        do { Start-Sleep -Milliseconds 200 } while (($task | Get-ScheduledTask).State -ne 'Ready')
        $task | Unregister-ScheduledTask -Confirm:$false
    } $Program, $Arguments, $Admin
}

function Copy-LabItem([string]$From, [string]$To) {
    $pattern = '^([\w-]{2,}):(.+)$' # Two or more letters, so C:\ is not taken for a VM.
    $toGuest = $To -match $pattern
    if (!$toGuest -and $From -notmatch $pattern) { throw 'One side must be a VM path, for example: vmlab copy app.zip myvm:C:\test\app.zip' }
    $name, $guestPath = $Matches[1, 2]
    $session = Connect-Guest (Get-Machine $name)
    try {
        if ($toGuest) {
            $From = (Resolve-Path -LiteralPath $From).ProviderPath
            Invoke-Command -Session $session -ArgumentList $guestPath { param($Path) [void][IO.Directory]::CreateDirectory(($Path -replace '[^\\/]+$')) } # Works for C:\app.exe and C:\test\ too.
            Copy-Item -LiteralPath $From -Destination $guestPath -ToSession $session -Recurse -Force
        } else {
            Copy-Item -LiteralPath $guestPath -Destination (Resolve-OutFile $To) -FromSession $session -Recurse -Force
        }
    } finally { Remove-PSSession $session }
}

function Invoke-Cua($Machine, [string[]]$Arguments, [string]$Json, [string]$OutFile) {
    if ($Json) {
        try { $values = $Json | ConvertFrom-Json } catch { throw "This is not valid JSON: $Json`nIf your shell removed the quotes, pipe the JSON in and use -Stdin." }
        # Cua Driver only remembers the controls it listed for calls with the same session name.
        if ($values.pid -and !$values.session) { $values | Add-Member session vmlab -Force; $Json = $values | ConvertTo-Json -Depth 20 -Compress }
    }
    $session = Connect-Guest $Machine
    try {
        $result = $null
        Invoke-Command -Session $session -ArgumentList $CuaExe, $Arguments, $Json, ([bool]$OutFile) {
            param($Cua, $Arguments, $Json, $SavePicture)
            # As in Invoke-GuestCommand.
            [psobject].Assembly.GetType('System.Management.Automation.ConsoleVisibility').GetMethod('AllocateHiddenConsole', [Reflection.BindingFlags]'Static,Public,NonPublic').Invoke($null, $null) | Out-Null
            $OutputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
            $picture = "$env:TEMP\vmlab-cua.png"
            Remove-Item $picture -ErrorAction SilentlyContinue
            if ($SavePicture) { $Arguments += '--screenshot-out-file', $picture }
            # Windows PowerShell removes quotes from arguments, so JSON goes through standard input.
            $ErrorActionPreference = 'Continue'
            if ($Json) { $Json | & $Cua $Arguments 2>&1 | ForEach-Object { "$_" } } else { & $Cua $Arguments 2>&1 | ForEach-Object { "$_" } }
            [pscustomobject]@{ VmlabExitCode = $LASTEXITCODE; Picture = $picture; Saved = Test-Path $picture }
        } | ForEach-Object { if ($_ -is [string]) { $_ } else { $result = $_ } }
        $script:ExitCode = $result.VmlabExitCode
        if ($result.Saved) { Copy-Item $result.Picture $OutFile -FromSession $session; "Picture: $OutFile" }
    } finally { Remove-PSSession $session }
}

function Read-Code {
    $file = if ($Rest.Count -and $Rest[0] -eq '-File') { Read-Option File }
    if ($file) { return Get-Content -LiteralPath $file -Raw -Encoding UTF8 }
    if ($Rest.Count -eq 1 -and $Rest[0] -eq '-Stdin') { return Read-StandardInput }
    if (!$Rest.Count) { throw 'Missing the command to run. Run: vmlab help' }
    $Rest -join ' '
}

function Show-Status {
    if (!$Config) { return 'The lab is not set up. Run: vmlab setup' }
    "Backend:  $($Config.Backend)"
    "Data:     $($Config.Data)"
    if (Test-Path "$Data\base\base.json") {
        $base = Read-Json "$Data\base\base.json"
        "Windows:  $($base.Windows), evaluation expires $(([datetime]$base.Expires).ToString('yyyy-MM-dd'))"
    } else { 'Windows:  not installed yet. Run: vmlab setup' }
    $all = @(Get-ChildItem "$Vms\*\vm.json" -ErrorAction SilentlyContinue | ForEach-Object { Read-Json $_.FullName })
    if (!$all.Count) { return 'VMs:      none' }
    'VMs:'
    foreach ($machine in $all) {
        $state = try { Get-MachineState $machine } catch { 'missing' }
        "  $($machine.Name)  $state  created $($machine.Created) from $($machine.CreatedFrom)"
    }
}

function Invoke-Main {
    $command = if ($Rest.Count) { Read-Next command } else { 'help' }
    if ($command -in 'help', '-h', '--help', '-?', '/?') { return $Usage }

    $script:Config = if (Test-Path $ConfigFile) { Read-Json $ConfigFile }
    if ($command -in 'setup', 'uninstall') {
        . "$PSScriptRoot\setup.ps1"
        if ($command -eq 'setup') { return Install-Lab } else { return Uninstall-Lab }
    }
    if ($Config) { . Use-Backend }
    if ($command -eq 'status') { return Show-Status }
    if (!$Config -or !(Test-Path "$Data\base\base.json")) { throw 'The lab is not set up. Run: vmlab setup' }

    switch ($command) {
        new {
            $cpu = Read-Option Cpu; $memory = Read-Option Memory
            $name = if ($Rest.Count) { Read-Next name } else { "vm-$([guid]::NewGuid().ToString('N').Substring(0, 6))" }
            (New-LabMachine $name $cpu $memory).Name
        }
        exec { Invoke-GuestCommand (Get-Machine) (Read-Code) }
        start {
            $machine = Get-Machine
            $admin = $Rest.Count -and $Rest[0] -eq '-Admin'
            if ($admin) { $Rest.RemoveAt(0) }
            $program = Read-Next program
            $arguments = ($Rest | ForEach-Object { if ($_ -match '\s' -and $_ -notmatch '"') { "`"$_`"" } else { $_ } }) -join ' '
            Start-GuestProgram $machine $program $arguments $admin
        }
        copy { Copy-LabItem (Read-Next 'source path') (Read-Next 'destination path') }
        restart { Restart-LabMachine (Get-Machine) }
        remove { Remove-LabMachine (Get-Machine) }
        screenshot {
            $machine = Get-Machine
            $path = Resolve-OutFile $(if ($Rest.Count) { Read-Next file } else { "$($machine.Name).png" })
            Save-Screenshot $machine $path
            $path
        }
        click { Send-Click (Get-Machine) (Read-Next x) (Read-Next y) }
        type { Send-Text (Get-Machine) ($Rest -join ' ') }
        key { Send-Scancodes (Get-Machine) (ConvertTo-Scancodes (Read-Next keys)) }
        cua {
            $machine = Get-Machine
            $out = Read-Option Out
            if ($out) { $out = Resolve-OutFile $out }
            if (Read-Option Stdin -Switch) { $json = Read-StandardInput }
            elseif ($Rest.Count -gt 1 -and $Rest[$Rest.Count - 1] -match '^\s*\{') {
                $json = $Rest[$Rest.Count - 1]
                $Rest.RemoveAt($Rest.Count - 1)
            }
            Invoke-Cua $machine $Rest.ToArray() $json $out
        }
        open { Open-Machine (Get-Machine) }
        default { throw "Unknown command '$command'. Run: vmlab help" }
    }
}

$ExitCode = 0
try { Invoke-Main } catch {
    [Console]::Error.WriteLine("vmlab: $($_.Exception.Message)")
    if ($env:VMLAB_DEBUG) { [Console]::Error.WriteLine($_.ScriptStackTrace) }
    $ExitCode = 1
}
exit $ExitCode
