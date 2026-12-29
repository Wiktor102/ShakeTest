# PowerShell prefers this file over vmlab.cmd, which would break quotes inside arguments.
$PipedInput = @($input)
& "$PSScriptRoot\..\src\vmlab.ps1" @args
exit $LASTEXITCODE
