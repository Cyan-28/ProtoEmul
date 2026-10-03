param([string]$PythonExe = '', [string]$IcarusBin = '.local-tools/iverilog/ucrt64/bin',
      [string]$RuntimeBin = 'C:/msys64/ucrt64/bin', [switch]$Mutations)
$ErrorActionPreference = 'Stop'
$oldPath = $env:PATH
Push-Location $PSScriptRoot
try {
    if (-not $PythonExe) { $PythonExe = Join-Path $PSScriptRoot '.local-tools/oss-cad-suite/lib/python3.exe' }
    $python = (Get-Command $PythonExe -ErrorAction Stop).Source
    $outDir = Join-Path $PSScriptRoot 'build/host-activation'
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
    function Invoke-Checked([string]$exe, [string[]]$arguments, [string]$log) {
        $ErrorActionPreference = 'Continue'
        $output = @(& $exe @arguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
        [IO.File]::WriteAllLines($log, [string[]]$output, (New-Object Text.UTF8Encoding($false)))
        $output | ForEach-Object { Write-Output $_ }
        if ($code -ne 0 -or ($output -match '(?i)(^error:|^fatal:|failed to open|syntax error)')) {
            throw "Tool failure (exit ${code}): $log"
        }
    }
    $env:PATH = (Split-Path -Parent $python) + ';' + $oldPath
    Invoke-Checked $python @('tools/host/test_dev_image.py','--generate','build/host-activation') (Join-Path $outDir 'generate.log')
    $compiler = Join-Path (Resolve-Path $IcarusBin).Path 'iverilog.exe'
    $runtime = Join-Path (Resolve-Path $IcarusBin).Path 'vvp.exe'
    $env:PATH = (Resolve-Path $IcarusBin).Path + ';' + (Resolve-Path $RuntimeBin).Path + ';' + $oldPath
    foreach ($variant in @(@(32,1),@(16,1),@(16,0))) {
        $depth,$latches = $variant
        $stem = "${depth}_${latches}"
        $sim = "build/host-activation/$stem.vvp"
        Invoke-Checked $compiler @('-g2012','-Wall','-s','tb_host_activation',
            "-Ptb_host_activation.DEPTH=$depth", "-Ptb_host_activation.USE_LATCHES=$latches",
            '-o',$sim,'-c','channel.f','src/bench/pe_system_fixture.v','src/bench/tb_host_activation.sv') (Join-Path $outDir "compile_$stem.log")
        $log = Join-Path $outDir "simulate_$stem.log"
        Invoke-Checked $runtime @($sim,"+vectors=build/host-activation/${depth}_4.mem") $log
        if (!(Select-String -LiteralPath $log -SimpleMatch "PASS host_activation DEPTH=$depth USE_LATCHES=$latches " -Quiet)) {
            throw "Missing simulation PASS: $log"
        }
    }
    if ($Mutations) {
        $mutants = @(
            @{Name='fixed_config'; File='src/pe_image_store.v'; Find='config_bank[active_bank_o[channel]]'; Replace="config_bank[1'b0]"},
            @{Name='active_program_write'; File='src/pe_program_store_local.v'; Find='write_bank_q <= !active_bank_q[write_channel_i];'; Replace='write_bank_q <= active_bank_q[write_channel_i];'},
            @{Name='peer_config_write'; File='src/pe_image_store.v'; Find='write_channel_i==channel &&'; Replace=''}
        )
        foreach ($mutant in $mutants) {
            $source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot $mutant.File))
            if (-not $source.Contains($mutant.Find)) { throw "Mutation target missing: $($mutant.Name)" }
            $mutantFile = "build/host-activation/$($mutant.Name).v"
            [IO.File]::WriteAllText((Join-Path $PSScriptRoot $mutantFile), $source.Replace($mutant.Find,$mutant.Replace), (New-Object Text.UTF8Encoding($false)))
            $sources = @(Get-Content channel.f | ForEach-Object { if ($_ -eq $mutant.File) { $mutantFile } else { $_ } })
            $fileList = "build/host-activation/$($mutant.Name).f"
            [IO.File]::WriteAllLines((Join-Path $PSScriptRoot $fileList), [string[]]$sources, (New-Object Text.UTF8Encoding($false)))
            $sim = "build/host-activation/$($mutant.Name).vvp"
            Invoke-Checked $compiler @('-g2012','-Wall','-s','tb_host_activation',
                '-o',$sim,'-c',$fileList,'src/bench/pe_system_fixture.v','src/bench/tb_host_activation.sv') (Join-Path $outDir "compile_$($mutant.Name).log")
            $ErrorActionPreference = 'Continue'
            $output = @(& $runtime $sim '+vectors=build/host-activation/16_4.mem' 2>&1 | ForEach-Object { "$_" })
            $code = $LASTEXITCODE
            $ErrorActionPreference = 'Stop'
            [IO.File]::WriteAllLines((Join-Path $outDir "mutation_$($mutant.Name).log"), [string[]]$output, (New-Object Text.UTF8Encoding($false)))
            $output | ForEach-Object { Write-Output $_ }
            if ($code -eq 0 -or -not ($output -match '^FATAL:.*(atomic bank and tail promotion|resident program readback)') -or
                ($output -match '(?i)(^error:|failed to open|syntax error)')) {
                throw "Mutation was not detected by the expected assertion: $($mutant.Name)"
            }
        }
        Write-Output 'PASS host_activation mutations=3 assertion-detected'
    }
} finally { $env:PATH = $oldPath; Pop-Location }
