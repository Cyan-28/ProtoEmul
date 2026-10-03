param(
    [string]$PythonExe = '',
    [switch]$ListPorts,
    [string]$Port0 = '',
    [string]$Port1 = '',
    [int]$Baud0 = 115200,
    [int]$Baud1 = 57600,
    [int]$Rounds = 4,
    [string]$Report = ''
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
if (-not $PythonExe) {
    $PythonExe = Join-Path $root '.local-tools/oss-cad-suite/lib/python3.exe'
}
$python = (Get-Command $PythonExe -ErrorAction Stop).Source
$oldPath = $env:PATH
$oldPythonPath = $env:PYTHONPATH
try {
    $env:PATH = (Split-Path -Parent $python) + ';' + $oldPath
    $env:PYTHONPATH = (Join-Path $root '.local-tools/uart-host') + ';' + $oldPythonPath
    $cliArgs = @((Join-Path $root 'tools/host/uart_echo_check.py'))
    if ($ListPorts) {
        $cliArgs += '--list'
    } else {
        if ($Port0) { $cliArgs += @('--port0', $Port0) }
        if ($Port1) { $cliArgs += @('--port1', $Port1) }
        $cliArgs += @('--baud0', "$Baud0", '--baud1', "$Baud1", '--rounds', "$Rounds")
        if ($Report) { $cliArgs += @('--report', $Report) }
    }
    & $python @cliArgs
    $result = $LASTEXITCODE
} finally {
    $env:PATH = $oldPath
    $env:PYTHONPATH = $oldPythonPath
}
exit $result
