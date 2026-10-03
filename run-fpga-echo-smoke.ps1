param([string]$IcarusBin = '', [string]$RuntimeBin = '')
$ErrorActionPreference = 'Stop'
$originalPath = $env:PATH
Push-Location $PSScriptRoot
try {
    if ($IcarusBin) { $env:PATH = (Resolve-Path -LiteralPath $IcarusBin).Path + ';' + $env:PATH }
    if ($RuntimeBin) { $env:PATH = $env:PATH + ';' + (Resolve-Path -LiteralPath $RuntimeBin).Path }
    $compiler = (Get-Command iverilog -ErrorAction Stop).Source
    $runtime = (Get-Command vvp -ErrorAction Stop).Source
    New-Item -ItemType Directory -Force build/fpga-echo | Out-Null
    function Invoke-EchoTool {
        param([string]$Executable, [string[]]$ToolArguments, [string]$LogPath)
        $ErrorActionPreference = 'Continue'
        $output = @(& $Executable @ToolArguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
        [IO.File]::WriteAllLines((Join-Path (Get-Location) $LogPath),[string[]]$output,(New-Object System.Text.UTF8Encoding($false)))
        $output | ForEach-Object { Write-Output $_ }
        if ($code -ne 0 -or ($output -match '(?i)(^error:|^fatal:|failed to open|syntax error)')) { throw "Tool failed (exit $code); see $LogPath" }
    }
    foreach ($depth in @(1,3,4)) {
        $output = "build/fpga-echo/echo_${depth}.vvp"
        Invoke-EchoTool -Executable $compiler -ToolArguments @(
            '-g2012','-Wall','-s','tb_fpga_echo',"-Ptb_fpga_echo.FIFO_DEPTH=$depth",'-o',$output,
            '-c','fpga-echo.f','src/bench/tb_fpga_echo.sv'
        ) -LogPath "build/fpga-echo/compile_${depth}.log"
        $log = "build/fpga-echo/simulate_${depth}.log"
        Invoke-EchoTool -Executable $runtime -ToolArguments @($output) -LogPath $log
        if (!(Select-String -LiteralPath $log -SimpleMatch "PASS fpga_echo DEPTH=$depth " -Quiet)) { throw "Missing PASS: $log" }
    }
} finally { $env:PATH = $originalPath; Pop-Location }
