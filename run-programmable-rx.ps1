param([string]$PythonExe='', [string]$IcarusBin='.local-tools/iverilog/ucrt64/bin',
      [string]$RuntimeBin='C:/msys64/ucrt64/bin', [switch]$Mutations, [switch]$Stream,
      [string]$YosysExe='.local-tools/oss-cad-suite/bin/yosys.exe')
$ErrorActionPreference='Stop'
$oldPath=$env:PATH
Push-Location $PSScriptRoot
try {
    if(-not $PythonExe){$PythonExe=Join-Path $PSScriptRoot '.local-tools/oss-cad-suite/lib/python3.exe'}
    $python=(Get-Command $PythonExe -ErrorAction Stop).Source
    $relative=if($Stream){'build/programmable-rx-stream'}else{'build/programmable-rx'}
    $streamMode=[int][bool]$Stream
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
    $generateArgs=@('tools/assembler/generate_rx_proto.py','--out-dir',$relative)
    if($Stream){$generateArgs+='--stream'}
    Run $python $generateArgs 'generate.log'
    $compiler=Join-Path (Resolve-Path $IcarusBin).Path 'iverilog.exe'
    $runtime=Join-Path (Resolve-Path $IcarusBin).Path 'vvp.exe'
    $env:PATH=(Resolve-Path $IcarusBin).Path+';'+(Resolve-Path $RuntimeBin).Path+';'+$oldPath
    foreach($variant in @(@(32,1),@(16,1),@(16,0))){
        $depth,$latches=$variant;$stem="${depth}_${latches}"
        $sim="$relative/$stem.vvp"
        Run $compiler @('-g2012','-Wall','-s','tb_programmable_rx',"-Ptb_programmable_rx.DEPTH=$depth",
            "-Ptb_programmable_rx.USE_LATCHES=$latches","-Ptb_programmable_rx.STREAM=$streamMode",'-o',$sim,'-c','programmable-proto.f','src/bench/tb_programmable_rx.sv') "compile_$stem.log"
        Run $runtime @($sim,"+vectors=$relative/$depth.mem") "simulate_$stem.log"
        if(!(Select-String -LiteralPath (Join-Path $out "simulate_$stem.log") -SimpleMatch "PASS programmable_rx DEPTH=$depth USE_LATCHES=$latches STREAM=$streamMode " -Quiet)){
            throw "Missing receive PASS: $stem"
        }
    }
    if($Mutations){
        $mutants=@(
            @{Name='drive_rx';File='src/pe_channel.v';Find='event_accept_o && !receive_only_q';Replace='event_accept_o';Failure='receive-only events never drive RX pins'},
            @{Name='bad_extract';File='src/prototype/pe_seq_proto.v';Find='accumulator_q >> instruction_i[4:0]';Replace='accumulator_q >> 6';Failure='RX data expected'},
            @{Name='ignore_push_stall';File='src/prototype/pe_seq_proto.v';Find="4'hc: retire_o=instruction_i[0] || push_accept_i;";Replace="4'hc: retire_o=1'b1;";Failure='full queue blocks PUSH'},
            @{Name='ignore_framing';File='src/prototype/pe_seq_proto.v';Find="opcode==4'hd && accumulator_q";Replace="1'b0 && accumulator_q";Failure='no extra RX byte from invalid framing'},
            @{Name='skip_qualify';File='src/prototype/pe_seq_proto.v';Find='(!qualify || qualified)';Replace="1'b1";Failure='short idle cannot qualify'}
        )
        if($Stream){
            $mutants=@(
                @{Name='blocking_try';File='src/prototype/pe_seq_proto.v';Find="4'hc: retire_o=instruction_i[0] || push_accept_i;";Replace="4'hc: retire_o=push_accept_i;";Failure='full FIFO drops exactly four complete bytes locally'},
                @{Name='wrong_drop';File='src/prototype/pe_seq_proto.v';Find="instruction_i==16'hc001 && !push_accept_i";Replace="instruction_i==16'hc001 && push_accept_i";Failure='back-to-back stream receives every byte without overflow'},
                @{Name='nonsticky_overflow';File='src/prototype/pe_seq_proto.v';Find='else if(push_drop_o) push_overflow_o<=1;';Replace='else push_overflow_o<=push_drop_o;';Failure='full FIFO drops exactly four complete bytes locally'}
            )
        }
        foreach($mutant in $mutants){
            $source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot $mutant.File))
            if(-not $source.Contains($mutant.Find)){throw "Mutation target missing: $($mutant.Name)"}
            $file="$relative/$($mutant.Name).v"
            [IO.File]::WriteAllText((Join-Path $PSScriptRoot $file),$source.Replace($mutant.Find,$mutant.Replace),(New-Object Text.UTF8Encoding($false)))
            $list="$relative/$($mutant.Name).f"
            $sources=@(Get-Content programmable-proto.f | ForEach-Object {if($_ -eq $mutant.File){$file}else{$_}})
            [IO.File]::WriteAllLines((Join-Path $PSScriptRoot $list),[string[]]$sources,(New-Object Text.UTF8Encoding($false)))
            $sim="$relative/$($mutant.Name).vvp"
            Run $compiler @('-g2012','-Wall','-s','tb_programmable_rx',"-Ptb_programmable_rx.STREAM=$streamMode",'-o',$sim,'-c',$list,'src/bench/tb_programmable_rx.sv') "compile_$($mutant.Name).log"
            Run $runtime @($sim,"+vectors=$relative/16.mem") "mutation_$($mutant.Name).log" $mutant.Failure
        }
        Write-Output "PASS programmable_rx STREAM=$streamMode mutations=$($mutants.Count) assertion-detected"
    }
    $yosys=(Get-Command $YosysExe -ErrorAction Stop).Source
    $env:PATH=(Join-Path (Split-Path -Parent (Split-Path -Parent $yosys)) 'lib')+';'+$oldPath
    foreach($variant in @(@(32,1),@(16,1),@(16,0))){
        $depth,$latches=$variant;$stem="${depth}_${latches}"
        $script="$relative/structural_$stem.ys"
        $latchCheck=if($latches){'select -assert-any t:$dlatch t:$adlatch'}else{'select -assert-none t:$dlatch t:$adlatch'}
        $readSources='read_verilog -sv -DSYNTHESIS '+((Get-Content programmable-proto.f) -join ' ')
        $commands=@($readSources,
            "chparam -set DEPTH $depth -set USE_LATCHES $latches pe_programmable_proto",
            'hierarchy -check -top pe_programmable_proto','proc; flatten; opt; check -assert',
            $latchCheck,'scc -expect 0; stat')
        [IO.File]::WriteAllLines((Join-Path $PSScriptRoot $script),[string[]]$commands,(New-Object Text.UTF8Encoding($false)))
        Run $yosys @('-Q','-T','-q','-l',"$relative/structural_$stem.log",$script) "structural_tool_$stem.log"
        Write-Output "PASS programmable_rx structural $stem"
    }
} finally {$env:PATH=$oldPath;Pop-Location}
