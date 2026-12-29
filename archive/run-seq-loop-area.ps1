param([string]$YosysExe='.local-tools/oss-cad-suite/bin/yosys.exe',
      [string]$Liberty='.local-tools/dl/sg13g2_stdcell.lib')
$ErrorActionPreference='Stop'
$oldPath=$env:PATH
Push-Location $PSScriptRoot
try {
    $out='build/seq-loop-area'
    New-Item -ItemType Directory -Force $out | Out-Null
    $yosys=(Get-Command $YosysExe -ErrorAction Stop).Source
    $env:PATH=(Join-Path (Split-Path -Parent (Split-Path -Parent $yosys)) 'lib')+';'+$oldPath
    $baseline='src/bench/reference/pe_seq_before_loop.v'
    if((Get-FileHash -Algorithm SHA256 $baseline).Hash -ne 'C54143D28AC156698EA4A4AA6390AA8FE0169459F2AAD364102155A72DD477EE'){
        throw 'Pre-loop reference is not the pinned prior sequencer'
    }
    if(-not(Test-Path -LiteralPath $Liberty)){throw 'Missing proxy liberty'}
    $production=@(Get-Content programmable-proto.f)
    $inputs=@($production)+@($baseline,$Liberty)
    $identity=@{}
    foreach($file in $inputs){$identity[$file]=(Get-FileHash -Algorithm SHA256 $file).Hash.ToLowerInvariant()}
    $rows=@()
    foreach($variant in @(@('seq',16,0),@('top',16,1),@('top',16,0),@('top',32,1))){
        $scope,$depth,$latches=$variant
        foreach($revision in @('before','after')){
            $seq=if($revision -eq 'before'){$baseline}else{'src/prototype/pe_seq_proto.v'}
            $top=if($scope -eq 'seq'){'pe_seq_proto'}else{'pe_programmable_proto'}
            $sources=if($scope -eq 'seq'){@($seq)}else{@($production | ForEach-Object {if($_ -eq 'src/prototype/pe_seq_proto.v'){$seq}else{$_}})}
            $stem="${scope}_${depth}_${latches}_$revision"
            $parameter=if($scope -eq 'seq'){"chparam -set PROGRAM_WORDS $depth $top"}else{"chparam -set DEPTH $depth -set USE_LATCHES $latches $top"}
            $readSources='read_verilog -sv -DSYNTHESIS '+($sources -join ' ')
            $commands=@($readSources,$parameter,
                "hierarchy -check -top $top",'synth -flatten',"dfflibmap -liberty $Liberty",
                "abc -liberty $Liberty","read_liberty -lib $Liberty",'opt_clean; check -assert; scc -expect 0',"stat -liberty $Liberty")
            [IO.File]::WriteAllLines((Join-Path $PSScriptRoot "$out/$stem.ys"),[string[]]$commands,(New-Object Text.UTF8Encoding($false)))
            $ErrorActionPreference='Continue'
            & $yosys -Q -T -q -l "$out/$stem.log" "$out/$stem.ys" 2>&1 | Out-File "$out/$stem.tool.log" -Encoding utf8
            $code=$LASTEXITCODE
            $ErrorActionPreference='Stop'
            if($code -ne 0){throw "Yosys failed: $stem (exit $code)"}
            $log=[IO.File]::ReadAllText((Join-Path $PSScriptRoot "$out/$stem.log"))
            $matches=[regex]::Matches($log,'Chip area for module.*: ([0-9.]+)')
            if($matches.Count -ne 1){throw "Missing or ambiguous final area: $stem"}
            $area=[double]::Parse($matches[0].Groups[1].Value,[Globalization.CultureInfo]::InvariantCulture)
            $rows+=@{scope=$scope;depth=$depth;latches=$latches;revision=$revision;mapped_um2=$area;tile_equivalents=$area/15000}
            Write-Output "ESTIMATE $stem mapped_um2=$area tile_equivalents=$($area/15000)"
        }
    }
    foreach($file in $inputs){if((Get-FileHash -Algorithm SHA256 $file).Hash.ToLowerInvariant() -ne $identity[$file]){throw "Source changed during measurement: $file"}}
    $report=@{library=$Liberty;utilization=0.50;tile_um2=30000;source_sha256=$identity;rows=$rows;
        limitation='SG13G2 proxy only; no CMOS5L area/timing gate passed; host front end absent'}
    [IO.File]::WriteAllText((Join-Path $PSScriptRoot "$out/summary.json"),($report|ConvertTo-Json -Depth 6)+"`n",(New-Object Text.UTF8Encoding($false)))
} finally {$env:PATH=$oldPath;Pop-Location}
