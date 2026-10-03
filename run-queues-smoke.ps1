param([string]$IcarusBin = '', [string]$RuntimeBin = '')
$ErrorActionPreference = 'Stop'
$originalPath = $env:PATH
Push-Location $PSScriptRoot
try {
    if ($IcarusBin) { $env:PATH = (Resolve-Path -LiteralPath $IcarusBin).Path + ';' + $env:PATH }
    if ($RuntimeBin) { $env:PATH = $env:PATH + ';' + (Resolve-Path -LiteralPath $RuntimeBin).Path }
    $compiler = (Get-Command iverilog -ErrorAction Stop).Source
    $runtime = (Get-Command vvp -ErrorAction Stop).Source
    New-Item -ItemType Directory -Force build/queues-smoke | Out-Null
    function Invoke-QueueTool {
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
    foreach ($depth in @(1, 3, 4, 8)) {
        $output = "build/queues-smoke/queues_${depth}.vvp"
        Invoke-QueueTool -Executable $compiler -ToolArguments @(
            '-g2012', '-Wall', '-s', 'tb_channel_queues', "-Ptb_channel_queues.DEPTH=$depth",
            '-o', $output, '-c', 'queues.f', 'src/bench/tb_channel_queues.sv'
        ) -LogPath "build/queues-smoke/compile_${depth}.log"
        foreach ($seed in @(1, 137)) {
            $simulationLog = "build/queues-smoke/simulate_${depth}_${seed}.log"
            Invoke-QueueTool -Executable $runtime -ToolArguments @($output, "+seed=$seed") -LogPath $simulationLog
            if (!(Select-String -LiteralPath $simulationLog -SimpleMatch "PASS queues depth=$depth seed=$seed" -Quiet)) {
                throw "Simulation did not reach PASS; see $simulationLog"
            }
        }
    }
    $integrationOutput = 'build/queues-smoke/guard_queues.vvp'
    Invoke-QueueTool -Executable $compiler -ToolArguments @(
        '-g2012', '-Wall', '-s', 'tb_guard_queues', '-o', $integrationOutput,
        '-c', 'queues.f', '-c', 'guard.f', 'src/bench/tb_guard_queues.sv'
    ) -LogPath 'build/queues-smoke/compile_integration.log'
    Invoke-QueueTool -Executable $runtime -ToolArguments @($integrationOutput) `
        -LogPath 'build/queues-smoke/simulate_integration.log'
    if (!(Select-String -LiteralPath 'build/queues-smoke/simulate_integration.log' -SimpleMatch 'PASS guard_queues' -Quiet)) {
        throw 'Integration simulation did not reach PASS'
    }
} finally {
    $env:PATH = $originalPath
    Pop-Location
}
