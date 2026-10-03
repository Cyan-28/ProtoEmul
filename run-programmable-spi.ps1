param([string]$PythonExe='', [string]$IcarusBin='.local-tools/iverilog/ucrt64/bin',
      [string]$RuntimeBin='C:/msys64/ucrt64/bin', [switch]$Mutations,
      [string]$YosysExe='.local-tools/oss-cad-suite/bin/yosys.exe')
$ErrorActionPreference='Stop'
$oldPath=$env:PATH
Push-Location $PSScriptRoot
try {
    if(-not $PythonExe){$PythonExe=Join-Path $PSScriptRoot '.local-tools/oss-cad-suite/lib/python3.exe'}
    $python=(Get-Command $PythonExe -ErrorAction Stop).Source
    $relative='build/programmable-spi'
    $out=Join-Path $PSScriptRoot $relative
    New-Item -ItemType Directory -Force -Path $out | Out-Null
    function Run([string]$exe,[string[]]$arguments,[string]$log,[string]$failure='') {
        $ErrorActionPreference='Continue'
        $output=@(& $exe @arguments 2>&1 | ForEach-Object {"$_"})
        $code=$LASTEXITCODE
        $ErrorActionPreference='Stop'
        [IO.File]::WriteAllLines((Join-Path $out $log),[string[]]$output,(New-Object Text.UTF8Encoding($false)))
        $output | ForEach-Object {Write-Output $_}
        if($failure){
            if($code -eq 0 -or -not($output -match "^FATAL:.*$failure") -or
                ($output -match '(?i)(^error:|failed to open|syntax error)')){throw "Mutation not assertion-detected: $log"}
        } elseif($code -ne 0 -or ($output -match '(?i)(^error:|^fatal:|failed to open|syntax error)')){
            throw "Tool failed: $log"
        }
    }
    $env:PATH=(Split-Path -Parent $python)+';'+$oldPath
    Run $python @('tools/assembler/generate_spi_proto.py','--out-dir',$relative) 'generate.log'
    $compiler=Join-Path (Resolve-Path $IcarusBin).Path 'iverilog.exe'
    $runtime=Join-Path (Resolve-Path $IcarusBin).Path 'vvp.exe'
    $env:PATH=(Resolve-Path $IcarusBin).Path+';'+(Resolve-Path $RuntimeBin).Path+';'+$oldPath
    foreach($variant in @(@(32,1),@(16,1),@(16,0))){
        $depth,$latches=$variant;$stem="${depth}_${latches}"
        $sim="$relative/$stem.vvp"
        Run $compiler @('-g2012','-Wall','-s','tb_programmable_spi',"-Ptb_programmable_spi.DEPTH=$depth",
            "-Ptb_programmable_spi.USE_LATCHES=$latches",'-o',$sim,'-c','programmable-proto.f','src/bench/tb_programmable_spi.sv') "compile_$stem.log"
        Run $runtime @($sim,"+vectors=$relative/$depth.mem") "simulate_$stem.log"
        if(!(Select-String -LiteralPath (Join-Path $out "simulate_$stem.log") -SimpleMatch "PASS programmable_spi DEPTH=$depth USE_LATCHES=$latches " -Quiet)){
            throw "Missing SPI PASS: $stem"
        }
    }
    if($Mutations){
        $mutants=@(
            @{Name='wrong_shift_phase';File='src/pe_transfer_engine.v';Find='(!paired_q || !phase_q)';Replace='(!paired_q || phase_q)';Failure='MOSI byte expected'},
            @{Name='bad_preload';File='src/pe_channel.v';Find="{3'b0,first_serial}";Replace="{3'b0,!first_serial}";Failure='MOSI byte expected'},
            @{Name='early_cs';File='src/prototype/pe_seq_proto.v';Find="4'h8: retire_o=!runtime_active_i;";Replace="4'h8: retire_o=1'b1;";Failure='CS releases only after complete eight-bit transfer'}
        )
        foreach($mutant in $mutants){
            $source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot $mutant.File))
            if(-not $source.Contains($mutant.Find)){throw "Mutation target missing: $($mutant.Name)"}
            $file="$relative/$($mutant.Name).v"
            [IO.File]::WriteAllText((Join-Path $PSScriptRoot $file),$source.Replace($mutant.Find,$mutant.Replace),(New-Object Text.UTF8Encoding($false)))
            $list="$relative/$($mutant.Name).f"
            $sources=@(Get-Content programmable-proto.f | ForEach-Object {if($_ -eq $mutant.File){$file}else{$_}})
            [IO.File]::WriteAllLines((Join-Path $PSScriptRoot $list),[string[]]$sources,(New-Object Text.UTF8Encoding($false)))
            $sim="$relative/$($mutant.Name).vvp"
            Run $compiler @('-g2012','-Wall','-s','tb_programmable_spi','-o',$sim,'-c',$list,'src/bench/tb_programmable_spi.sv') "compile_$($mutant.Name).log"
            Run $runtime @($sim,"+vectors=$relative/16.mem") "mutation_$($mutant.Name).log" $mutant.Failure
        }
        Write-Output 'PASS programmable_spi mutations=3 assertion-detected'
    }
    $yosys=(Get-Command $YosysExe -ErrorAction Stop).Source
    $env:PATH=(Join-Path (Split-Path -Parent (Split-Path -Parent $yosys)) 'lib')+';'+$oldPath
    foreach($variant in @(@(32,1),@(16,1),@(16,0))){
        $depth,$latches=$variant;$stem="${depth}_${latches}"
        $script="$relative/structural_$stem.ys"
        $latchCheck=if($latches){'select -assert-any t:$dlatch t:$adlatch'}else{'select -assert-none t:$dlatch t:$adlatch'}
        $readSources='read_verilog -sv -DSYNTHESIS '+((Get-Content programmable-proto.f) -join ' ')
        $commands=@($readSources,"chparam -set DEPTH $depth -set USE_LATCHES $latches pe_programmable_proto",
            'hierarchy -check -top pe_programmable_proto','proc; flatten; opt; check -assert',$latchCheck,'scc -expect 0; stat')
        [IO.File]::WriteAllLines((Join-Path $PSScriptRoot $script),[string[]]$commands,(New-Object Text.UTF8Encoding($false)))
        Run $yosys @('-Q','-T','-q','-l',"$relative/structural_$stem.log",$script) "structural_tool_$stem.log"
        Write-Output "PASS programmable_spi structural $stem"
    }
} finally {$env:PATH=$oldPath;Pop-Location}
