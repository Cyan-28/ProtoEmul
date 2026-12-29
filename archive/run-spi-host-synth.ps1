param([switch]$MapProxy,[string]$YosysExe='.local-tools/oss-cad-suite/bin/yosys.exe',
      [string]$Liberty='.local-tools/dl/sg13g2_stdcell.lib')
$ErrorActionPreference='Stop'
$oldPath=$env:PATH
Push-Location $PSScriptRoot
try {
    $out=Join-Path $PSScriptRoot 'build/spi-host-v2/synth'
    New-Item -ItemType Directory -Force $out | Out-Null
    $utf8=New-Object Text.UTF8Encoding($false)
    $yosys=(Resolve-Path $YosysExe).Path
    $env:PATH=(Join-Path (Split-Path (Split-Path $yosys)) 'lib')+';'+(Split-Path $yosys)+';'+(Join-Path $env:SystemRoot 'System32')
    $sources=@(Get-Content programmable-proto.f)+@('src/prototype/pe_spi_transport.v',
        'src/prototype/pe_spi_host.v','src/prototype/pe_spi_programmable_proto.v')
    $before=@{}
    foreach($source in $sources){$before[$source]=(Get-FileHash -Algorithm SHA256 -LiteralPath $source).Hash}
    if($MapProxy){$before[$Liberty]=(Get-FileHash -Algorithm SHA256 -LiteralPath $Liberty).Hash}
    [IO.File]::WriteAllText((Join-Path $out 'input-hashes.json'),($before|ConvertTo-Json),$utf8)
    function Synthesize([string]$name,[string]$script){
        $file=Join-Path $out "$name.ys"
        [IO.File]::WriteAllText($file,$script+"`n",$utf8)
        $ErrorActionPreference='Continue'
        & $yosys -Q -T -s $file -l (Join-Path $out "$name.log") *> (Join-Path $out "$name.console.log")
        $code=$LASTEXITCODE
        $ErrorActionPreference='Stop'
        if($code -ne 0 -or (Select-String -LiteralPath (Join-Path $out "$name.log") -Pattern '^ERROR:' -Quiet)){
            throw "Yosys failed: $name"
        }
        Write-Output "PASS structural/mapping execution: $name (not physical sign-off)"
    }
    $read='read_verilog -sv -DSYNTHESIS '+($sources -join ' ')+'; '
    foreach($depth in @(16,32)){foreach($latches in @(0,1)){
        # Only program words use latches; banked configuration remains DFF-based.
        $expected=if($latches){4*$depth}else{0}
        $script=$read+"chparam -set DEPTH $depth -set USE_LATCHES $latches pe_spi_programmable_proto; "+
            'hierarchy -check -top pe_spi_programmable_proto; proc; flatten; opt; check -assert; '+
            ('select -assert-count {0} t:$dlatch; ' -f $expected)+'scc -expect 0; stat;'
        Synthesize "struct_${depth}_$latches" $script
    }}
    if($MapProxy){
        foreach($top in @('pe_spi_transport','pe_spi_host','pe_spi_programmable_proto')){
            $parameter=if($top -eq 'pe_spi_programmable_proto'){'chparam -set DEPTH 32 -set USE_LATCHES 1 pe_spi_programmable_proto; '}else{''}
            $script=$read+$parameter+"hierarchy -check -top $top; synth -flatten -noabc; "+
                "dfflibmap -liberty $Liberty; abc -liberty $Liberty; opt_clean; "+
                "read_liberty -lib $Liberty; check -assert; scc -expect 0; stat -liberty $Liberty;"
            Synthesize "map_$top" $script
            Select-String -LiteralPath (Join-Path $out "map_$top.log") -Pattern 'Chip area for module' |
                ForEach-Object {Write-Output $_.Line}
        }
    }
    foreach($source in $before.Keys){
        if((Get-FileHash -Algorithm SHA256 -LiteralPath $source).Hash -ne $before[$source]){
            throw "Input changed during synthesis: $source"
        }
    }
    Write-Output 'PASS source provenance unchanged across synthesis'
} finally {$env:PATH=$oldPath;Pop-Location}
