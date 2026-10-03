param([string]$PythonExe='', [string]$IcarusBin='.local-tools/iverilog/ucrt64/bin',
      [string]$RuntimeBin='C:/msys64/ucrt64/bin', [switch]$Mutations)
$ErrorActionPreference='Stop'
$oldPath=$env:PATH
Push-Location $PSScriptRoot
try {
    if(-not $PythonExe){$PythonExe=Join-Path $PSScriptRoot '.local-tools/oss-cad-suite/lib/python3.exe'}
    $python=(Get-Command $PythonExe -ErrorAction Stop).Source
    $out=Join-Path $PSScriptRoot 'build/seq-model'
    New-Item -ItemType Directory -Force -Path $out | Out-Null
    function Run([string]$exe,[string[]]$arguments,[string]$log,[switch]$ExpectedFailure){
        $ErrorActionPreference='Continue'
        $output=@(& $exe @arguments 2>&1 | ForEach-Object {"$_"})
        $code=$LASTEXITCODE
        $ErrorActionPreference='Stop'
        [IO.File]::WriteAllLines((Join-Path $out $log),[string[]]$output,(New-Object Text.UTF8Encoding($false)))
        $output | ForEach-Object {Write-Output $_}
        if($ExpectedFailure){
            if($code -eq 0 -or -not($output -match '^FATAL:.*seq_model.*(before|after)') -or
                ($output -match '(?i)(^error:|failed to open|syntax error)')){throw "Mutation not assertion-detected: $log"}
        } elseif($code -ne 0 -or ($output -match '(?i)(^error:|^fatal:|failed to open|syntax error)')){
            throw "Tool failed: $log"
        }
    }
    $env:PATH=(Split-Path -Parent $python)+';'+$oldPath
    Run $python @('-m','unittest','discover','-s','model','-p','test_seq_proto.py','-v') 'python.log'
    Run $python @('model/generate_seq_traces.py','--out-dir','build/seq-model') 'generate.log'
    $compiler=Join-Path (Resolve-Path $IcarusBin).Path 'iverilog.exe'
    $runtime=Join-Path (Resolve-Path $IcarusBin).Path 'vvp.exe'
    $env:PATH=(Resolve-Path $IcarusBin).Path+';'+(Resolve-Path $RuntimeBin).Path+';'+$oldPath
    foreach($depth in @(16,32)){
        $loopSim="build/seq-model/loop$depth.vvp"
        Run $compiler @('-g2012','-Wall','-s','tb_seq_loop',"-Ptb_seq_loop.DEPTH=$depth",'-o',$loopSim,'src/prototype/pe_seq_proto.v','src/bench/tb_seq_loop.sv') "compile_loop_$depth.log"
        Run $runtime @($loopSim) "loop_$depth.log"
        if(!(Select-String -LiteralPath (Join-Path $out "loop_$depth.log") -SimpleMatch "PASS seq_loop DEPTH=$depth counts=255 " -Quiet)){
            throw "Missing bounded-loop PASS: $depth"
        }
        $sim="build/seq-model/seq$depth.vvp"
        Run $compiler @('-g2012','-Wall','-s','tb_seq_model',"-Ptb_seq_model.DEPTH=$depth",'-o',$sim,'src/prototype/pe_seq_proto.v','src/bench/tb_seq_model.sv') "compile_$depth.log"
        foreach($seed in @('001a2b','5eed42','c0ffee')){
            $log="simulate_${depth}_$seed.log"
            Run $runtime @($sim,"+vectors=build/seq-model/${depth}_$seed.mem") $log
            if(!(Select-String -LiteralPath (Join-Path $out $log) -SimpleMatch "PASS seq_model DEPTH=$depth cycles=8192 checks=16384" -Quiet)){
                throw "Missing model comparison PASS: $log"
            }
        }
    }
    if($Mutations){
        $source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'src/prototype/pe_seq_proto.v'))
        $mutants=@(
            @{Name='ignore_stall';Find='else if(retire_o) begin';Replace='else if(offer && legal) begin'},
            @{Name='shift_right';Find='accumulator_q << instruction_i[4:0]';Replace='accumulator_q >> instruction_i[4:0]'},
            @{Name='gated_initialize';Find='else if(initialize_i) begin';Replace='else if(initialize_i && enable_i) begin'},
            @{Name='loop_off_by_one';Find="loop_remaining_q>8'd1";Replace="loop_remaining_q>8'd0"},
            @{Name='loop_wrap';Find='else if(loop_remaining_q!=0)';Replace='else'},
            @{Name='loop_not_initialized';Find='else if(initialize_i) begin pc_q<=0; accumulator_q<=0; fault_q<=0; loop_remaining_q<=0; end';Replace='else if(initialize_i) begin pc_q<=0; accumulator_q<=0; fault_q<=0; end'},
            @{Name='odbit_polarity';Find="? 4'b0 : bit_pin)";Replace="? bit_pin : 4'b0)"},
            @{Name='odbit_mask';Find="4'b0001 << instruction_i[1:0]";Replace="4'b1111"},
            @{Name='odbit_no_grant';Find="4'h0: retire_o=odbit ? pin_accept_i : 1'b1;";Replace="4'h0: retire_o=1'b1;"},
            @{Name='sample_not_ready';Find='(sample_pin || sample_shift) ? input_ready_i :';Replace="(sample_pin || sample_shift) ? 1'b1 :"},
            @{Name='sample_wrong_pin';Find="{31'b0,input_levels_i[instruction_i[1:0]]}";Replace="{31'b0,input_levels_i[0]}"},
            @{Name='sample_stale_upper';Find="{31'b0,input_levels_i[instruction_i[1:0]]}";Replace="{accumulator_q[31:1],input_levels_i[instruction_i[1:0]]}"},
            @{Name='sampleshift_discards_acc';Find="{accumulator_q[30:0],input_levels_i[instruction_i[1:0]]}";Replace="{31'b0,input_levels_i[instruction_i[1:0]]}"},
            @{Name='sampleshift_wrong_pin';Find="{accumulator_q[30:0],input_levels_i[instruction_i[1:0]]}";Replace="{accumulator_q[30:0],input_levels_i[0]}"},
            @{Name='sampleshift_not_ready';Find='(sample_pin || sample_shift) ? input_ready_i :';Replace="sample_pin ? input_ready_i : sample_shift ? 1'b1 :"}
        )
        foreach($mutant in $mutants){
            if(-not $source.Contains($mutant.Find)){throw "Mutation target missing: $($mutant.Name)"}
            $file="build/seq-model/$($mutant.Name).v"
            [IO.File]::WriteAllText((Join-Path $PSScriptRoot $file),$source.Replace($mutant.Find,$mutant.Replace),(New-Object Text.UTF8Encoding($false)))
            $sim="build/seq-model/$($mutant.Name).vvp"
            Run $compiler @('-g2012','-Wall','-s','tb_seq_model','-o',$sim,$file,'src/bench/tb_seq_model.sv') "compile_$($mutant.Name).log"
            Run $runtime @($sim,'+vectors=build/seq-model/16_001a2b.mem') "mutation_$($mutant.Name).log" -ExpectedFailure
        }
        Write-Output 'PASS seq_model mutations=15 assertion-detected'
    }
} finally {$env:PATH=$oldPath;Pop-Location}
