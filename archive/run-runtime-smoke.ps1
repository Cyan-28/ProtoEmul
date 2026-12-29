param([string]$IcarusBin = '', [string]$RuntimeBin = '')
$ErrorActionPreference = 'Stop'
$originalPath = $env:PATH
Push-Location $PSScriptRoot
try {
    if ($IcarusBin) { $env:PATH = (Resolve-Path -LiteralPath $IcarusBin).Path + ';' + $env:PATH }
    if ($RuntimeBin) { $env:PATH = $env:PATH + ';' + (Resolve-Path -LiteralPath $RuntimeBin).Path }
    $compiler = (Get-Command iverilog -ErrorAction Stop).Source
    $runtime = (Get-Command vvp -ErrorAction Stop).Source
    New-Item -ItemType Directory -Force build/runtime | Out-Null
    function Invoke-RuntimeTool {
        param([string]$Executable, [string[]]$ToolArguments, [string]$LogPath)
        $ErrorActionPreference = 'Continue'
        $output = @(& $Executable @ToolArguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
        [System.IO.File]::WriteAllLines((Join-Path (Get-Location) $LogPath), [string[]]$output, (New-Object System.Text.UTF8Encoding($false)))
        $output | ForEach-Object { Write-Output $_ }
        if ($code -ne 0 -or ($output -match '(?i)(^error:|^fatal:|failed to open|syntax error)')) {
            throw "Tool failed (exit $code); see $LogPath"
        }
    }
    foreach ($bench in @('transfer_engine','runtime_activation')) {
        $output = "build/runtime/${bench}.vvp"
        Invoke-RuntimeTool -Executable $compiler -ToolArguments @(
            '-g2012', '-Wall', '-s', "tb_$bench", '-o', $output,
            '-c', 'runtime.f', 'src/bench/pe_runtime_fixture.v', "src/bench/tb_${bench}.sv"
        ) -LogPath "build/runtime/compile_${bench}.log"
        $log = "build/runtime/simulate_${bench}.log"
        Invoke-RuntimeTool -Executable $runtime -ToolArguments @($output) -LogPath $log
        if (!(Select-String -LiteralPath $log -SimpleMatch "PASS $bench " -Quiet)) { throw "Missing PASS: $log" }
    }
} finally { $env:PATH = $originalPath; Pop-Location }
