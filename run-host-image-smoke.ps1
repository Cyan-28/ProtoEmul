param([string]$PythonExe = '', [string]$IcarusBin = '.local-tools/iverilog/ucrt64/bin',
      [string]$RuntimeBin = 'C:/msys64/ucrt64/bin', [switch]$Mutations)
$ErrorActionPreference = 'Stop'
$oldPath = $env:PATH
Push-Location $PSScriptRoot
try {
    if (-not $PythonExe) { $PythonExe = Join-Path $PSScriptRoot '.local-tools/oss-cad-suite/lib/python3.exe' }
    $python = (Get-Command $PythonExe -ErrorAction Stop).Source
    $outDir = Join-Path $PSScriptRoot 'build/host-image'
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
    Invoke-Checked $python @('-m','unittest','discover','-s','tools/host','-p','test_dev_image.py','-v') (Join-Path $outDir 'python.log')
    Invoke-Checked $python @('tools/host/test_dev_image.py','--generate','build/host-image') (Join-Path $outDir 'generate.log')
    # Keep the CAD suite DLLs out of the Icarus process environment.
    $compiler = Join-Path (Resolve-Path $IcarusBin).Path 'iverilog.exe'
    $runtime = Join-Path (Resolve-Path $IcarusBin).Path 'vvp.exe'
    $env:PATH = (Resolve-Path $IcarusBin).Path + ';' + (Resolve-Path $RuntimeBin).Path + ';' + $oldPath
    foreach ($depth in @(16,32)) { foreach ($config in @(0,4)) {
        $stem = "${depth}_${config}"
        $sim = "build/host-image/$stem.vvp"
        Invoke-Checked $compiler @('-g2012','-Wall','-s','tb_host_image',
            "-Ptb_host_image.DEPTH=$depth", "-Ptb_host_image.CONFIG_WORDS=$config",
            '-o',$sim,'src/pe_image_loader.v','src/bench/tb_host_image.sv') (Join-Path $outDir "compile_$stem.log")
        $log = Join-Path $outDir "simulate_$stem.log"
        Invoke-Checked $runtime @($sim,"+vectors=build/host-image/$stem.mem") $log
        if (!(Select-String -LiteralPath $log -SimpleMatch "PASS host_image DEPTH=$depth CONFIG_WORDS=$config " -Quiet)) {
            throw "Missing simulation PASS: $log"
        }
    } }
    if ($Mutations) {
        function Invoke-ExpectedFailure([string[]]$arguments, [string]$log) {
            $ErrorActionPreference = 'Continue'
            $output = @(& $runtime @arguments 2>&1 | ForEach-Object { "$_" })
            $code = $LASTEXITCODE
            $ErrorActionPreference = 'Stop'
            [IO.File]::WriteAllLines($log, [string[]]$output, (New-Object Text.UTF8Encoding($false)))
            $output | ForEach-Object { Write-Output $_ }
            if ($code -eq 0 -or -not ($output -match '^FATAL:') -or
                ($output -match '(?i)(^error:|failed to open|syntax error)')) {
                throw "Mutation was not assertion-detected: $log"
            }
        }
        $source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'src/pe_image_loader.v'))
        if (-not $source.Contains('crc_q == expected_crc_q')) { throw 'Mutation target not found' }
        [IO.File]::WriteAllText((Join-Path $outDir 'skip_crc.v'),
            $source.Replace('crc_q == expected_crc_q', "1'b1"), (New-Object Text.UTF8Encoding($false)))
        Invoke-Checked $compiler @('-g2012','-Wall','-s','tb_host_image',
            '-o','build/host-image/skip_crc.vvp','build/host-image/skip_crc.v',
            'src/bench/tb_host_image.sv') (Join-Path $outDir 'compile_skip_crc.log')
        Invoke-ExpectedFailure @('build/host-image/skip_crc.vvp','+vectors=build/host-image/16_4.mem') (Join-Path $outDir 'mutation_skip_crc.log')
        $words = @(Get-Content build/host-image/16_4.mem)
        for ($i=3; $i -lt $words.Count; $i+=24) {
            $value = [Convert]::ToInt32($words[$i],16)
            $words[$i] = '{0:x4}' -f ((($value -band 255) -shl 8) -bor ($value -shr 8))
        }
        [IO.File]::WriteAllLines((Join-Path $outDir 'swapped_crc.mem'), [string[]]$words, (New-Object Text.UTF8Encoding($false)))
        Invoke-ExpectedFailure @('build/host-image/16_4.vvp','+vectors=build/host-image/swapped_crc.mem') (Join-Path $outDir 'mutation_swapped_crc.log')
        Write-Output 'PASS host_image mutations=2 assertion-detected'
    }
} finally { $env:PATH = $oldPath; Pop-Location }
