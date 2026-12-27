param([switch]$Mutations,[switch]$OnlyMutations,[string]$PythonExe='',
      [string]$IcarusBin='.local-tools/iverilog/ucrt64/bin',[string]$RuntimeBin='C:/msys64/ucrt64/bin')
$ErrorActionPreference='Stop'
$oldPath=$env:PATH
Push-Location $PSScriptRoot
try {
    if(-not $PythonExe){$PythonExe=Join-Path $PSScriptRoot '.local-tools/oss-cad-suite/lib/python3.exe'}
    $python=(Get-Command $PythonExe -ErrorAction Stop).Source
    $relative='build/spi-host-v2'
    $out=Join-Path $PSScriptRoot $relative
    New-Item -ItemType Directory -Force $out | Out-Null
    $utf8=New-Object Text.UTF8Encoding($false)
    if($OnlyMutations -and !$Mutations){throw 'OnlyMutations requires Mutations'}
    $inputs=@(Get-Content programmable-proto.f)+@('programmable-proto.f','spi-host-proto.f',
        'src/prototype/pe_spi_transport.v','src/prototype/pe_spi_host.v',
        'src/prototype/pe_spi_programmable_proto.v','src/bench/tb_spi_host.sv',
        'src/bench/tb_spi_host_flush.sv','tools/host/spi_host.py','tools/host/test_spi_host.py',
        'run-spi-host.ps1','tools/assembler/generate_i2c_bus_clear.py',
        'tools/assembler/proto_asm.py','tools/host/dev_image.py',
        'programs/i2c_bus_clear_proto.asm','programs/uart_tx_8n1_proto.asm','programs/i2c_read1_proto.asm')
    $before=@{}
    foreach($inputFile in $inputs){$before[$inputFile]=(Get-FileHash -Algorithm SHA256 -LiteralPath $inputFile).Hash}
    function Run([string]$exe,[string[]]$arguments,[string]$log,[string]$failure='') {
        $ErrorActionPreference='Continue'
        $output=@(& $exe @arguments 2>&1 | ForEach-Object {"$_"})
        $code=$LASTEXITCODE
        $ErrorActionPreference='Stop'
        [IO.File]::WriteAllLines((Join-Path $out $log),[string[]]$output,$utf8)
        $output | ForEach-Object {Write-Output $_}
        if($failure){
            if($code -eq 0 -or -not($output -match "^FATAL:.*$failure") -or
                ($output -match '(?i)(^error:|failed to open|syntax error)')){throw "Mutation not assertion-detected: $log"}
        } elseif($code -ne 0 -or ($output -match '(?i)(^error:|^fatal:|failed to open|syntax error)')){
            throw "Tool failed: $log"
        }
    }
    $env:PATH=(Split-Path -Parent $python)+';'+$oldPath
    Run $python @('tools/assembler/generate_i2c_bus_clear.py','--depth','32','--out-dir',"$relative/recovery") 'generate_recovery.log'
    if(!$OnlyMutations){Run $python @('-m','unittest','discover','-s','tools/host','-p','test_spi_host.py','-v') 'codec.log'}
    $compiler=Join-Path (Resolve-Path $IcarusBin).Path 'iverilog.exe'
    $runtime=Join-Path (Resolve-Path $IcarusBin).Path 'vvp.exe'
    $env:PATH=(Resolve-Path $IcarusBin).Path+';'+(Resolve-Path $RuntimeBin).Path+';'+(Join-Path $env:SystemRoot 'System32')
    if(!$OnlyMutations){foreach($depth in @(16,32)){foreach($latches in @(0,1)){
        $name="${depth}_$latches"
        $sim="$relative/$name.vvp"
        Run $compiler @('-g2012','-Wall','-s','tb_spi_host',"-Ptb_spi_host.DEPTH=$depth",
            "-Ptb_spi_host.USE_LATCHES=$latches",'-o',$sim,'-c','spi-host-proto.f','src/bench/tb_spi_host.sv') "compile_$name.log"
        Run $runtime @($sim,"+recovery=$relative/recovery/32.mem") "simulate_$name.log"
        if(!(Select-String -LiteralPath (Join-Path $out "simulate_$name.log") -SimpleMatch "PASS spi_host DEPTH=$depth USE_LATCHES=$latches " -Quiet)){
            throw "Missing host PASS: $name"
        }
    }}
    Run $compiler @('-g2012','-Wall','-s','tb_spi_host_flush','-o',"$relative/flush.vvp",
        '-c','spi-host-proto.f','src/bench/tb_spi_host_flush.sv') 'compile_flush.log'
    Run $runtime @("$relative/flush.vvp") 'flush.log'
    if(!(Select-String -LiteralPath (Join-Path $out 'flush.log') -SimpleMatch 'PASS spi_host_flush ' -Quiet)){
        throw 'Missing flush PASS'
    }
    }
    if($Mutations){
        $mutants=@(
            @{Name='early_command';File='pe_spi_transport.v';Old='bits_q == 63';New='bits_q == 62';Bench='tb_spi_host';Failure='response correlates to request'},
            @{Name='flush_ack';File='pe_spi_host.v';Old='result=RETRY_FLUSH';New='result=OK';Bench='tb_spi_host_flush';Failure='queue response including flush retry is exact'},
            @{Name='wrong_channel';File='pe_spi_host.v';Old='rx_data_i[ch*8 +: 8]';New='rx_data_i[(1-ch)*8 +: 8]';Bench='tb_spi_host';Failure='SPI to program FIFO loopback byte'},
            @{Name='bad_magic';File='pe_spi_host.v';Old="request_i[63:56]==8'ha5";New="1'b1";Bench='tb_spi_host';Failure='bad magic rejected'},
            @{Name='repeat_command';File='pe_spi_transport.v';Old='bits_q == 63';New='bits_q == 63 || bits_q == 135';Bench='tb_spi_host';Failure='one command per complete selection'},
            @{Name='no_atomic_enable';File='pe_spi_host.v';Old="opcode==8'h21 && commit_accept_i[ch]";New="opcode==8'hfe && commit_accept_i[ch]";Bench='tb_spi_host';Failure='atomic commit enables and promotes before response ends'},
            @{Name='rejected_enable';File='pe_spi_host.v';Old="opcode==8'h21 && commit_accept_i[ch]";New="opcode==8'h21";Bench='tb_spi_host';Failure='rejected atomic commit does not enable'},
            @{Name='wrong_tag';File='pe_spi_host.v';Old='resident_tag_i[ch*16 +: 16]';New='resident_tag_i[(1-ch)*16 +: 16]';Bench='tb_spi_host';Failure='resident tag and validity are one snapshot'}
        )
        foreach($mutant in $mutants){
            $source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot "src/prototype/$($mutant.File)"))
            if(!$source.Contains($mutant.Old)){throw "Missing mutation anchor: $($mutant.Name)"}
            $path="$relative/$($mutant.Name).v"
            [IO.File]::WriteAllText((Join-Path $PSScriptRoot $path),$source.Replace($mutant.Old,$mutant.New),$utf8)
            $transport='src/prototype/pe_spi_transport.v'
            $decoderPath='src/prototype/pe_spi_host.v'
            if($mutant.File -eq 'pe_spi_transport.v'){$transport=$path}else{$decoderPath=$path}
            $sim="$relative/$($mutant.Name).vvp"
            Run $compiler @('-g2012','-Wall','-s',$mutant.Bench,'-Ptb_spi_host.BYTE_CASES=4','-o',$sim,'-c','programmable-proto.f',
                $transport,$decoderPath,'src/prototype/pe_spi_programmable_proto.v',"src/bench/$($mutant.Bench).sv") "compile_mut_$($mutant.Name).log"
            Run $runtime @($sim,"+recovery=$relative/recovery/32.mem") "mutation_$($mutant.Name).log" $mutant.Failure
        }
        Write-Output 'PASS spi_host mutations=8 assertion-detected'
    }
    foreach($inputFile in $before.Keys){
        if((Get-FileHash -Algorithm SHA256 -LiteralPath $inputFile).Hash -ne $before[$inputFile]){
            throw "Source changed during verification: $inputFile"
        }
    }
    $summary=@{validation_mode=$(if($OnlyMutations){'mutation phase only'}else{'complete runner'});
        positive_variants=$(if($OnlyMutations){0}else{4});
        mutations=$(if($Mutations){8}else{0});runner_exit_code=0;source_hashes=$before}
    $summaryName=if($OnlyMutations){'mutations-only.json'}else{'summary.json'}
    [IO.File]::WriteAllText((Join-Path $out $summaryName),($summary|ConvertTo-Json -Depth 4)+"`n",$utf8)
} finally {$env:PATH=$oldPath;Pop-Location}
