param([string]$IcarusBin = '', [string]$RuntimeBin = '', [switch]$Trace)
$ErrorActionPreference = 'Stop'
$originalPath = $env:PATH
Push-Location $PSScriptRoot
try {
    if ($IcarusBin) { $env:PATH = (Resolve-Path -LiteralPath $IcarusBin).Path + ';' + $env:PATH }
    if ($RuntimeBin) { $env:PATH = $env:PATH + ';' + (Resolve-Path -LiteralPath $RuntimeBin).Path }
    $compiler = (Get-Command iverilog -ErrorAction Stop).Source
    $runtime = (Get-Command vvp -ErrorAction Stop).Source
    New-Item -ItemType Directory -Force build/uart-demo | Out-Null
    function Invoke-UartTool {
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
    foreach ($bench in @('pin_bank','uart_tx_demo')) {
        $output = "build/uart-demo/${bench}.vvp"
        Invoke-UartTool -Executable $compiler -ToolArguments @(
            '-g2012', '-Wall', '-s', "tb_$bench", '-o', $output,
            '-c', 'uart-demo.f', "src/bench/tb_${bench}.sv"
        ) -LogPath "build/uart-demo/compile_${bench}.log"
        $simulationLog = "build/uart-demo/simulate_${bench}.log"
        $runtimeArguments = @($output)
        if ($Trace -and $bench -eq 'uart_tx_demo') { $runtimeArguments += '+vcd=build/uart-demo/uart_tx.vcd' }
        Invoke-UartTool -Executable $runtime -ToolArguments $runtimeArguments -LogPath $simulationLog
        if (!(Select-String -LiteralPath $simulationLog -SimpleMatch "PASS $bench " -Quiet)) {
            throw "Simulation did not reach PASS; see $simulationLog"
        }
    }
} finally {
    $env:PATH = $originalPath
    Pop-Location
}
