# Tests every vmlab command in a real VM. Run `vmlab setup` first. Takes a few minutes.
$ErrorActionPreference = 'Stop'
$vm = "smoke-$PID"
$work = Join-Path $env:TEMP $vm
$script:Failed = 0

function vmlab { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\..\src\vmlab.ps1" @args }

function Test([string]$Name, [scriptblock]$Check) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $problem = try { if (!(& $Check)) { 'unexpected result' } } catch { "$_" }
    if ($problem) { $script:Failed++ }
    '{0}  {1} ({2:n1} s) {3}' -f $(if ($problem) { 'FAIL' } else { 'ok  ' }), $Name, $watch.Elapsed.TotalSeconds, $problem
}

# Retries until the check passes, because windows need a moment to open.
function Wait([scriptblock]$Check) {
    foreach ($attempt in 1..20) { $result = & $Check; if ($result) { return $result }; Start-Sleep -Seconds 1 }
}

function Get-Window([string]$Title) {
    ((vmlab cua $vm list_windows) -join "`n" | ConvertFrom-Json).windows | Where-Object title -Like $Title | Select-Object -First 1
}

[void](New-Item -ItemType Directory "$work\folder" -Force)
Set-Content "$work\folder\a.txt" 'hello'
Set-Content "$work\script.ps1" "'from a file'; exit 3"
try {
    Test 'new' { (vmlab new $vm) -eq $vm }
    Test 'status lists the VM' { (vmlab status) -match $vm }
    Test 'exec prints output' { (vmlab exec $vm '''one two''; whoami') -join '|' -eq 'one two|vmlab-pc\vmlab' }
    Test 'exec has administrator rights' { [int](vmlab exec $vm '(whoami /groups | Select-String S-1-16-12288).Count') -eq 1 }
    Test 'exec returns exit codes' { [void](vmlab exec $vm 'cmd /c exit 7'); $LASTEXITCODE -eq 7 }
    Test 'exec reports errors' { $text = vmlab exec $vm 'throw "broken"'; $LASTEXITCODE -eq 1 -and "$text" -match 'broken' }
    Test 'exec reads standard input' { ("'piped in'" | powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\..\src\vmlab.ps1" exec $vm -Stdin) -eq 'piped in' }
    Test 'exec runs a file' { (vmlab exec $vm -File "$work\script.ps1") -eq 'from a file' -and $LASTEXITCODE -eq 3 }

    Test 'copy a folder in' { vmlab copy "$work\folder" "${vm}:C:\test\folder"; (vmlab exec $vm 'Get-Content C:\test\folder\a.txt') -eq 'hello' }
    Test 'copy a file into C:\ and a new folder' {
        vmlab copy "$work\folder\a.txt" "${vm}:C:\root.txt"
        vmlab copy "$work\folder\a.txt" "${vm}:C:\new\"
        (vmlab exec $vm 'Get-Content C:\root.txt, C:\new\a.txt') -join '|' -eq 'hello|hello'
    }
    Test 'copy a file out' { vmlab copy "${vm}:C:\test\folder\a.txt" "$work\back.txt"; (Get-Content "$work\back.txt") -eq 'hello' }

    Test 'start opens a window as a normal user' {
        vmlab start $vm powershell -NoExit -Command '$host.UI.RawUI.WindowTitle = ''smoke''; whoami /groups > C:\Users\Public\groups.txt'
        (Wait { Get-Window '*smoke*' }) -and (vmlab exec $vm 'Get-Content C:\Users\Public\groups.txt') -match 'S-1-16-8192'
    }
    Test 'cua saves a picture of a window' {
        $window = Get-Window '*smoke*'
        [void](vmlab cua $vm get_window_state "{'pid':$($window.pid),'window_id':$($window.window_id)}".Replace("'", '\"') -Out "$work\window.png")
        (Get-Item "$work\window.png").Length -gt 1000
    }
    Test 'cua reads and clicks a control' {
        vmlab start $vm calc
        $window = Wait { Get-Window 'Calculator' }
        $target = "\`"pid\`":$($window.pid),\`"window_id\`":$($window.window_id)"
        $state = Wait { $found = (vmlab cua $vm get_window_state "{$target}") -join "`n" | ConvertFrom-Json; if ($found.tree_markdown -match 'Seven') { $found } }
        [void]($state.tree_markdown -match '\[(\d+)\] Button "Seven"')
        [void](vmlab cua $vm click "{$target,\`"element_token\`":\`"$($state.snapshot_id):$($Matches[1])\`"}")
        Wait { "$(vmlab cua $vm get_window_state "{$target}")" -match 'Display is 7' }
    }
    Test 'type and key reach the desktop' {
        vmlab start $vm powershell -NoExit -Command '$host.UI.RawUI.WindowTitle = ''typing'''
        $window = Wait { Get-Window '*typing*' }
        [void](vmlab cua $vm bring_to_front "{\`"pid\`":$($window.pid),\`"window_id\`":$($window.window_id)}")
        vmlab type $vm "'typed' > C:\Users\Public\typed.txt"
        vmlab key $vm enter
        Wait { (vmlab exec $vm 'Get-Content C:\Users\Public\typed.txt -ErrorAction SilentlyContinue') -eq 'typed' }
    }
    Test 'click hits a point on the screenshot' {
        $window = Get-Window 'Calculator'
        $target = "\`"pid\`":$($window.pid),\`"window_id\`":$($window.window_id)"
        [void](vmlab cua $vm bring_to_front "{$target}")
        vmlab click $vm ($window.bounds.x + 122) ($window.bounds.y + 344) # The 8
        [void](vmlab screenshot $vm "$work\clicked.png")
        (Test-Path "$work\clicked.png") -and (Wait { "$(vmlab cua $vm get_window_state "{$target}")" -match 'Display is 78' })
    }
    Test 'key approves a UAC prompt' {
        vmlab start $vm powershell -Command "Start-Process cmd '/c whoami /groups > C:\uac.txt' -Verb RunAs"
        [void](Wait { (vmlab exec $vm '(Get-Process consent -ErrorAction SilentlyContinue).Count') -eq '1' })
        Start-Sleep -Seconds 2
        [void](vmlab screenshot $vm "$work\uac.png")
        vmlab key $vm alt+y
        Wait { (vmlab exec $vm 'Get-Content C:\uac.txt -ErrorAction SilentlyContinue') -match 'S-1-16-12288' }
    }
    Test 'restart' { vmlab restart $vm; (vmlab exec $vm '(Get-CimInstance Win32_OperatingSystem).LastBootUpTime -gt (Get-Date).AddMinutes(-3)') -eq 'True' }
} finally {
    Test 'remove' { vmlab remove $vm; !((vmlab status) -match $vm) }
}
"Pictures: $work"
exit $Failed
