param([ValidateSet(16,32)][int]$Depth=32,[ValidateSet(0,1)][int]$UseLatches=1)
$ErrorActionPreference='Stop'
$oldPath=$env:PATH
Push-Location $PSScriptRoot
try {
    $out="build/cmos5l-preflight/benchmark_${Depth}_${UseLatches}"
    New-Item -ItemType Directory -Force $out | Out-Null
    $utf8=New-Object Text.UTF8Encoding($false)
    $pdk='build/cmos5l-preflight/pdk/ihp-sg13cmos5l'
    $lib="$pdk/libs.ref/sg13cmos5l_stdcell/lib/sg13cmos5l_stdcell_typ_1p20V_25C.lib"
    $latch="$pdk/libs.tech/librelane/sg13cmos5l_stdcell/latch_map.v"
    $excluded="$pdk/libs.tech/librelane/sg13cmos5l_stdcell/synth_exclude.cells"
    $sources=@(Get-Content benchmark.f)
    $hashes=@{}
    foreach($p in ($sources+@('benchmark.f','run-cmos5l-benchmark.ps1',$lib,$latch,$excluded))){
        $hashes[$p]=(Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash
    }
    [IO.File]::WriteAllText((Join-Path $PWD "$out/input-hashes.json"),($hashes|ConvertTo-Json)+"`n",$utf8)
    $dontUse=((Get-Content $excluded | Where-Object {$_ -and !$_.StartsWith('#')}) | ForEach-Object {"-dont_use $_"}) -join ' '
    $script='read_verilog '+($sources -join ' ')+"`n"+
        "chparam -set DEPTH $Depth -set USE_LATCHES $UseLatches pe_storage_shift_benchmark`n"+
        "hierarchy -check -top pe_storage_shift_benchmark`nsynth -top pe_storage_shift_benchmark -flatten -noabc`n"+
        "techmap -map $latch`ndfflibmap -liberty $lib $dontUse`nabc -liberty $lib $dontUse`nopt_clean`n"+
        'select -assert-none t:$* t:$scopeinfo %d'+"`n"+
        "read_liberty -lib $lib`ncheck -assert`nscc -expect 0`nstat -liberty $lib`n"
    [IO.File]::WriteAllText((Join-Path $PWD "$out/map.ys"),$script,$utf8)
    $env:PATH="$PWD/.local-tools/oss-cad-suite/lib;$PWD/.local-tools/oss-cad-suite/bin;$env:SystemRoot/System32"
    $ErrorActionPreference='Continue'
    & .local-tools/oss-cad-suite/bin/yosys.exe -Q -T -s "$out/map.ys" -l "$out/map.log" *> "$out/console.log"
    $code=$LASTEXITCODE
    $ErrorActionPreference='Stop'
    if($code -ne 0){throw "Benchmark synthesis failed: $code"}
    foreach($p in $hashes.Keys){if((Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash -ne $hashes[$p]){throw "Changed input: $p"}}
    $log=Get-Content "$out/map.log" -Raw
    $match=[regex]::Match($log,'Chip area for module[^\r\n]*: ([0-9.]+)')
    if(!$match.Success){throw 'Missing area'}
    $area=[double]::Parse($match.Groups[1].Value,[Globalization.CultureInfo]::InvariantCulture)
    $summary=@{depth=$Depth;latches=$UseLatches;mapped_area_um2=$area;pinned_utilization=0.5;
        nominal_tile_equivalents=$area/15000;under_six=($area -le 90000);native_exit_code=0;
        scope='CMOS5L nominal library mapping only; no isolated benchmark physical/timing sign-off'}
    [IO.File]::WriteAllText((Join-Path $PWD "$out/summary.json"),($summary|ConvertTo-Json)+"`n",$utf8)
    Write-Output ($summary|ConvertTo-Json)
} finally {$env:PATH=$oldPath;Pop-Location}
