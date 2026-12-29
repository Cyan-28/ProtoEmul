param([string]$IcarusBin = '', [string]$RuntimeBin = '')
$ErrorActionPreference = 'Stop'
$originalPath = $env:PATH
Push-Location $PSScriptRoot
try {
    if ($IcarusBin) { $env:PATH = (Resolve-Path -LiteralPath $IcarusBin).Path + ';' + $env:PATH }
    if ($RuntimeBin) { $env:PATH = $env:PATH + ';' + (Resolve-Path -LiteralPath $RuntimeBin).Path }
    $compiler = (Get-Command iverilog -ErrorAction Stop).Source
    $runtime = (Get-Command vvp -ErrorAction Stop).Source
    New-Item -ItemType Directory -Force build/config-image | Out-Null
    function Invoke-ConfigTool {
        param([string]$Executable, [string[]]$ToolArguments, [string]$LogPath)
        $ErrorActionPreference = 'Continue'
        $output = @(& $Executable @ToolArguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
        [System.IO.File]::WriteAllLines((Join-Path (Get-Location) $LogPath), [string[]]$output, (New-Object System.Text.UTF8Encoding($false)))
        $output | ForEach-Object { Write-Output $_ }
        if ($code -ne 0 -or ($output -match '(?i)(^error:|^fatal:|failed to open|syntax error)')) { throw "Tool failed (exit $code); see $LogPath" }
    }
    foreach ($variant in @(@(32,1),@(16,1),@(16,0))) {
        $depth,$latches = $variant
        $tag = "${depth}_${latches}"
        $output = "build/config-image/${tag}.vvp"
        Invoke-ConfigTool -Executable $compiler -ToolArguments @(
            '-g2012','-Wall','-s','tb_configured_image',"-Ptb_configured_image.DEPTH=$depth",
            "-Ptb_configured_image.USE_LATCHES=$latches",'-o',$output,'-c','channel.f',
            'src/bench/pe_system_fixture.v','src/bench/tb_configured_image.sv'
        ) -LogPath "build/config-image/compile_${tag}.log"
        $log = "build/config-image/simulate_${tag}.log"
        Invoke-ConfigTool -Executable $runtime -ToolArguments @($output) -LogPath $log
        if (!(Select-String -LiteralPath $log -SimpleMatch "PASS configured_image DEPTH=$depth USE_LATCHES=$latches " -Quiet)) { throw "Missing PASS: $log" }
    }
} finally { $env:PATH = $originalPath; Pop-Location }
