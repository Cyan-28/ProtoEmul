param([string]$QuartusBin = 'C:/intelFPGA_pro/23.3/quartus/bin64')
$ErrorActionPreference = 'Stop'
$originalRoot = $env:QUARTUS_ROOTDIR
$originalPath = $env:PATH
Push-Location $PSScriptRoot
try {
    # This machine also has Lite 25.1 installed. Do not load its Tcl packages
    # into the explicitly selected Pro compiler process.
    $resolvedBin = (Resolve-Path -LiteralPath $QuartusBin).Path
    $env:QUARTUS_ROOTDIR = Split-Path -Parent $resolvedBin
    $env:PATH = $resolvedBin + ';' + $env:PATH
    $quartusShell = Join-Path (Resolve-Path -LiteralPath $QuartusBin).Path 'quartus_sh.exe'
    $quartusSynth = Join-Path (Resolve-Path -LiteralPath $QuartusBin).Path 'quartus_syn.exe'
    if (!(Test-Path -LiteralPath $quartusShell) -or !(Test-Path -LiteralPath $quartusSynth)) { throw 'Quartus shell/synthesis executables not found' }
    New-Item -ItemType Directory -Force build/fpga-echo/quartus | Out-Null
    function Invoke-QuartusEcho {
        param([string]$Executable,[string[]]$ToolArguments,[string]$LogPath)
        $ErrorActionPreference = 'Continue'
        $output = @(& $Executable @ToolArguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
        [IO.File]::WriteAllLines($LogPath,[string[]]$output,(New-Object System.Text.UTF8Encoding($false)))
        $output | ForEach-Object { Write-Output $_ }
        if ($code -ne 0 -or ($output -match '^Error[ (:]+')) { throw "Quartus failed (exit $code); see $LogPath" }
    }
    $outputDir = Join-Path $PSScriptRoot 'build/fpga-echo/quartus'
    Push-Location $outputDir
    try {
        Invoke-QuartusEcho -Executable $quartusShell -ToolArguments @('-t','../../../quartus-echo-synth.tcl') -LogPath (Join-Path $outputDir 'create.log')
        Invoke-QuartusEcho -Executable $quartusSynth -ToolArguments @('pe_echo') -LogPath (Join-Path $outputDir 'synthesis.log')
        if (!(Select-String -LiteralPath pe_echo.syn.summary -SimpleMatch 'Synthesis Status : Successful' -Quiet)) { throw 'Missing successful synthesis summary' }
    } finally { Pop-Location }
} finally { $env:QUARTUS_ROOTDIR = $originalRoot; $env:PATH = $originalPath; Pop-Location }
