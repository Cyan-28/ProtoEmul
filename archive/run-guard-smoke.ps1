param([string]$IcarusBin = '', [string]$RuntimeBin = '')
$ErrorActionPreference = 'Stop'
$originalPath = $env:PATH
Push-Location $PSScriptRoot
try {
    if ($IcarusBin) { $env:PATH = (Resolve-Path -LiteralPath $IcarusBin).Path + ';' + $env:PATH }
    if ($RuntimeBin) { $env:PATH = $env:PATH + ';' + (Resolve-Path -LiteralPath $RuntimeBin).Path }
    $compiler = (Get-Command iverilog -ErrorAction Stop).Source
    $runtime = (Get-Command vvp -ErrorAction Stop).Source
    New-Item -ItemType Directory -Force build/guard-smoke | Out-Null
    function Invoke-GuardTool {
        param([string]$Executable, [string[]]$ToolArguments, [string]$LogPath)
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
    foreach ($width in @(1, 8, 16)) {
        $output = "build/guard-smoke/guard_${width}.vvp"
        Invoke-GuardTool -Executable $compiler -ToolArguments @(
            '-g2012', '-Wall', '-s', 'tb_safe_drain', "-Ptb_safe_drain.WATCHDOG_WIDTH=$width",
            '-o', $output, '-c', 'guard.f', 'src/bench/tb_safe_drain.sv'
        ) -LogPath "build/guard-smoke/compile_${width}.log"
        $simulationLog = "build/guard-smoke/simulate_${width}.log"
        Invoke-GuardTool -Executable $runtime -ToolArguments @($output) -LogPath $simulationLog
        if (!(Select-String -LiteralPath $simulationLog -SimpleMatch "PASS guard width=$width" -Quiet)) {
            throw "Simulation did not reach PASS; see $simulationLog"
        }
    }
} finally {
    $env:PATH = $originalPath
    Pop-Location
}
