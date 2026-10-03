param(
    [string]$IcarusBin = '',
    [string]$RuntimeBin = ''
)
$ErrorActionPreference = 'Stop'
$originalPath = $env:PATH
Push-Location $PSScriptRoot
try {
    if ($IcarusBin) {
        $IcarusBin = (Resolve-Path -LiteralPath $IcarusBin).Path
        $env:PATH = $IcarusBin + ';' + $env:PATH
    }
    if ($RuntimeBin) {
        $RuntimeBin = (Resolve-Path -LiteralPath $RuntimeBin).Path
        $env:PATH = $env:PATH + ';' + $RuntimeBin
    }
    $compiler = (Get-Command iverilog -ErrorAction Stop).Source
    $runtime = (Get-Command vvp -ErrorAction Stop).Source
    New-Item -ItemType Directory -Force build/smoke | Out-Null
    function Invoke-SmokeTool {
        param([string]$Executable, [string[]]$ToolArguments, [string]$LogPath)
        # Some native tools print an error but return zero. Treat their error
        # diagnostics as failures too; preserve both output streams in the log.
        $ErrorActionPreference = 'Continue'
        $toolOutput = @(& $Executable @ToolArguments 2>&1 | ForEach-Object { "$_" })
        $toolExit = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
        $encoding = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllLines((Join-Path (Get-Location) $LogPath), [string[]]$toolOutput, $encoding)
        $toolOutput | ForEach-Object { Write-Output $_ }
        if ($toolExit -ne 0 -or ($toolOutput -match '(?i)(^error:|^fatal:|failed to open|syntax error)')) {
            throw "Tool failed (exit $toolExit); see $LogPath"
        }
    }
    foreach ($variant in @(@(32, 1), @(16, 1), @(16, 0))) {
        $depth = $variant[0]
        $latches = $variant[1]
        $output = "build/smoke/storage_${depth}_${latches}.vvp"
        Invoke-SmokeTool -Executable $compiler -ToolArguments @(
            '-g2012', '-Wall', '-s', 'tb_storage_shift',
            "-Ptb_storage_shift.DEPTH=$depth", "-Ptb_storage_shift.USE_LATCHES=$latches",
            '-o', $output, '-c', 'benchmark.f', 'src/bench/tb_storage_shift.sv'
        ) -LogPath "build/smoke/compile_${depth}_${latches}.log"
        $simulationLog = "build/smoke/simulate_${depth}_${latches}.log"
        Invoke-SmokeTool -Executable $runtime -ToolArguments @($output) -LogPath $simulationLog
        if (!(Select-String -LiteralPath $simulationLog -SimpleMatch "PASS depth=$depth latches=$latches" -Quiet)) {
            throw "Simulation did not reach PASS; see $simulationLog"
        }
    }
} finally {
    $env:PATH = $originalPath
    Pop-Location
}
