param([string]$IcarusBin = '', [string]$RuntimeBin = '')
$ErrorActionPreference = 'Stop'
$originalPath = $env:PATH
Push-Location $PSScriptRoot
try {
    if ($IcarusBin) { $env:PATH = (Resolve-Path -LiteralPath $IcarusBin).Path + ';' + $env:PATH }
    if ($RuntimeBin) { $env:PATH = $env:PATH + ';' + (Resolve-Path -LiteralPath $RuntimeBin).Path }
    $compiler = (Get-Command iverilog -ErrorAction Stop).Source
    $runtime = (Get-Command vvp -ErrorAction Stop).Source
    New-Item -ItemType Directory -Force build/input | Out-Null
    function Invoke-InputTool {
        param([string]$Executable, [string[]]$ToolArguments, [string]$LogPath)
        $ErrorActionPreference = 'Continue'
        $output = @(& $Executable @ToolArguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
        [System.IO.File]::WriteAllLines((Join-Path (Get-Location) $LogPath), [string[]]$output, (New-Object System.Text.UTF8Encoding($false)))
        $output | ForEach-Object { Write-Output $_ }
        if ($code -ne 0 -or ($output -match '(?i)(^error:|^fatal:|failed to open|syntax error)')) { throw "Tool failed (exit $code); see $LogPath" }
    }
    foreach ($pins in @(1,4,8)) {
        $output = "build/input/unit_${pins}.vvp"
        Invoke-InputTool -Executable $compiler -ToolArguments @(
            '-g2012','-Wall','-s','tb_input_sync',"-Ptb_input_sync.PINS=$pins",'-o',$output,
            'src/pe_input_sync.v','src/pe_edge.v','src/bench/tb_input_sync.sv'
        ) -LogPath "build/input/compile_unit_${pins}.log"
        $log = "build/input/simulate_unit_${pins}.log"
        Invoke-InputTool -Executable $runtime -ToolArguments @($output) -LogPath $log
        if (!(Select-String -LiteralPath $log -SimpleMatch "PASS input_sync PINS=$pins " -Quiet)) { throw "Missing PASS: $log" }
    }
    foreach ($variant in @(@(32,1),@(16,1),@(16,0))) {
        $depth,$latches = $variant
        $tag = "${depth}_${latches}"
        $output = "build/input/system_${tag}.vvp"
        Invoke-InputTool -Executable $compiler -ToolArguments @(
            '-g2012','-Wall','-s','tb_configured_image',"-Ptb_configured_image.DEPTH=$depth",
            "-Ptb_configured_image.USE_LATCHES=$latches",'-Ptb_configured_image.INPUT_SYNC=1',
            '-o',$output,'-c','channel.f','src/bench/pe_system_fixture.v','src/bench/tb_configured_image.sv'
        ) -LogPath "build/input/compile_system_${tag}.log"
        $log = "build/input/simulate_system_${tag}.log"
        Invoke-InputTool -Executable $runtime -ToolArguments @($output) -LogPath $log
        if (!(Select-String -LiteralPath $log -SimpleMatch "PASS configured_inputs DEPTH=$depth USE_LATCHES=$latches " -Quiet)) { throw "Missing PASS: $log" }
    }
} finally { $env:PATH = $originalPath; Pop-Location }
