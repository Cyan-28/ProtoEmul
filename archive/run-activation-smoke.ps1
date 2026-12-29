param([string]$IcarusBin = '', [string]$RuntimeBin = '')
$ErrorActionPreference = 'Stop'
$originalPath = $env:PATH
Push-Location $PSScriptRoot
try {
    if ($IcarusBin) { $env:PATH = (Resolve-Path -LiteralPath $IcarusBin).Path + ';' + $env:PATH }
    if ($RuntimeBin) { $env:PATH = $env:PATH + ';' + (Resolve-Path -LiteralPath $RuntimeBin).Path }
    $compiler = (Get-Command iverilog -ErrorAction Stop).Source
    $runtime = (Get-Command vvp -ErrorAction Stop).Source
    New-Item -ItemType Directory -Force build/activation | Out-Null
    function Invoke-ActivationTool {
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
    foreach ($variant in @(@(32,1), @(16,1), @(16,0))) {
        $depth, $latches = $variant
      foreach ($bench in @('activation','store_local')) {
       $seeds = @(1)
       if ($bench -eq 'store_local') { $seeds = @(1,137) }
       foreach ($seed in $seeds) {
        $tag = "${bench}_${depth}_${latches}_${seed}"
        $output = "build/activation/${tag}.vvp"
        $parameters = @("-Ptb_${bench}.DEPTH=$depth", "-Ptb_${bench}.USE_LATCHES=$latches")
        if ($bench -eq 'store_local') { $parameters += "-Ptb_${bench}.SEED=$seed" }
        $compileArguments = @(
            '-g2012', '-Wall', '-s', "tb_$bench"
        )+$parameters+@(
            '-o', $output, '-c', 'activation.f', "src/bench/tb_${bench}.sv"
        )
        Invoke-ActivationTool -Executable $compiler -ToolArguments $compileArguments -LogPath "build/activation/compile_${tag}.log"
        $simulationLog = "build/activation/simulate_${tag}.log"
        Invoke-ActivationTool -Executable $runtime -ToolArguments @($output) -LogPath $simulationLog
        if (!(Select-String -LiteralPath $simulationLog -SimpleMatch "PASS $bench DEPTH=$depth USE_LATCHES=$latches " -Quiet)) {
            throw "Simulation did not reach PASS; see $simulationLog"
        }
       }
      }
    }
} finally {
    $env:PATH = $originalPath
    Pop-Location
}
