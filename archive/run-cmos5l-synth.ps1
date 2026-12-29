param([string]$PdkRoot='build/cmos5l-preflight/pdk',
      [string]$YosysExe='.local-tools/oss-cad-suite/bin/yosys.exe')
$ErrorActionPreference='Stop'
$oldPath=$env:PATH
Push-Location $PSScriptRoot
try {
    $out=Join-Path $PSScriptRoot 'build/cmos5l-preflight/synth'
    New-Item -ItemType Directory -Force $out | Out-Null
    $utf8=New-Object Text.UTF8Encoding($false)
    $pdk=(Resolve-Path $PdkRoot).Path.Replace('\','/')+'/ihp-sg13cmos5l'
    $lib="$pdk/libs.ref/sg13cmos5l_stdcell/lib/sg13cmos5l_stdcell_typ_1p20V_25C.lib"
    $latch="$pdk/libs.tech/librelane/sg13cmos5l_stdcell/latch_map.v"
    $excluded="$pdk/libs.tech/librelane/sg13cmos5l_stdcell/synth_exclude.cells"
    $sources=@(Get-Content programmable-proto.f)+@('src/prototype/pe_spi_transport.v',
        'src/prototype/pe_spi_host.v','src/prototype/pe_spi_programmable_proto.v',
        'src/tt_um_hsyad_protocol_emulator.v')
    $before=@{}
    foreach($source in ($sources+@($lib,$latch,$excluded,'run-cmos5l-synth.ps1','info.yaml'))){
        $before[$source]=(Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
    }
    [IO.File]::WriteAllText((Join-Path $out 'input-hashes.json'),($before|ConvertTo-Json)+"`n",$utf8)
    $yosys=(Resolve-Path $YosysExe).Path
    $env:PATH=(Join-Path (Split-Path (Split-Path $yosys)) 'lib')+';'+(Split-Path $yosys)+';'+(Join-Path $env:SystemRoot 'System32')
    $dontUse=((Get-Content $excluded | Where-Object {$_ -and !($_.StartsWith('#'))}) | ForEach-Object {"-dont_use $_"}) -join ' '
    $script='read_verilog -sv -DSYNTHESIS '+($sources -join ' ')+"`n"+
        'hierarchy -check -top tt_um_hsyad_protocol_emulator'+"`n"+
        'synth -top tt_um_hsyad_protocol_emulator -flatten -noabc'+"`n"+
        "techmap -map `"$latch`"`n"+
        "dfflibmap -liberty `"$lib`" $dontUse`n"+
        "abc -liberty `"$lib`" $dontUse`nopt_clean`n"+
        'select -assert-none t:$* t:$scopeinfo %d'+"`n"+
        "read_liberty -lib `"$lib`"`ncheck -assert`nscc -expect 0`n"+
        "stat -liberty `"$lib`"`n"+
        'write_json build/cmos5l-preflight/synth/mapped.json'+"`n"+
        'write_verilog -noattr -noexpr build/cmos5l-preflight/synth/mapped.v'+"`n"
    [IO.File]::WriteAllText((Join-Path $out 'map.ys'),$script,$utf8)
    $ErrorActionPreference='Continue'
    & $yosys -Q -T -s (Join-Path $out 'map.ys') -l (Join-Path $out 'map.log') *> (Join-Path $out 'console.log')
    $code=$LASTEXITCODE
    $ErrorActionPreference='Stop'
    if($code -ne 0){throw "CMOS5L mapping failed, native exit $code; see build/cmos5l-preflight/synth/map.log"}
    foreach($source in $before.Keys){
        if((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ne $before[$source]){throw "Source changed: $source"}
    }
    $area=Select-String -LiteralPath (Join-Path $out 'map.log') -Pattern 'Chip area for module'
    if(!$area){throw 'Missing mapped area'}
    $area | ForEach-Object {Write-Output $_.Line}
    Write-Output 'PASS CMOS5L library mapping and source hashes; not a timing or routed-area result'
} finally {$env:PATH=$oldPath;Pop-Location}
