param([string]$PythonExe = '', [string]$IcarusBin = '.local-tools/iverilog/ucrt64/bin',
      [string]$RuntimeBin = 'C:/msys64/ucrt64/bin', [switch]$Mutations)
$ErrorActionPreference='Stop'
$oldPath=$env:PATH
Push-Location $PSScriptRoot
try {
    if (-not $PythonExe) { $PythonExe=Join-Path $PSScriptRoot '.local-tools/oss-cad-suite/lib/python3.exe' }
    $python=(Get-Command $PythonExe -ErrorAction Stop).Source
    $out=Join-Path $PSScriptRoot 'build/programmable-proto'
    New-Item -ItemType Directory -Force -Path $out | Out-Null
    function Run([string]$exe,[string[]]$arguments,[string]$log,[string]$failure='') {
        $ErrorActionPreference='Continue'
        $output=@(& $exe @arguments 2>&1 | ForEach-Object { "$_" })
        $code=$LASTEXITCODE
        $ErrorActionPreference='Stop'
        [IO.File]::WriteAllLines((Join-Path $out $log),[string[]]$output,(New-Object Text.UTF8Encoding($false)))
        $output | ForEach-Object { Write-Output $_ }
        if($failure) {
            if($code -eq 0 -or -not ($output -match "^FATAL:.*$failure") -or ($output -match '(?i)(^error:|failed to open)')) {
                throw "Mutation not assertion-detected: $log"
            }
        } elseif($code -ne 0 -or ($output -match '(?i)(^error:|^fatal:|failed to open|syntax error)')) {
            throw "Tool failed: $log"
        }
    }
    $env:PATH=(Split-Path -Parent $python)+';'+$oldPath
    Run $python @('-m','unittest','discover','-s','tools/assembler','-p','test_proto_asm.py','-v') 'assembler.log'
    Run $python @('tools/assembler/test_proto_asm.py','--generate','build/programmable-proto') 'generate.log'
    if($Mutations) {
        Run $python @('tools/assembler/test_proto_asm.py','--generate','build/programmable-proto/unsafe-stop','--unsafe-stop') 'generate_unsafe.log'
    }
    $compiler=Join-Path (Resolve-Path $IcarusBin).Path 'iverilog.exe'
    $runtime=Join-Path (Resolve-Path $IcarusBin).Path 'vvp.exe'
    $env:PATH=(Resolve-Path $IcarusBin).Path+';'+(Resolve-Path $RuntimeBin).Path+';'+$oldPath
    foreach($depth in @(16,32)) {
        $sim="build/programmable-proto/seq$depth.vvp"
        Run $compiler @('-g2012','-Wall','-s','tb_seq_proto',"-Ptb_seq_proto.DEPTH=$depth",'-o',$sim,'src/prototype/pe_seq_proto.v','src/bench/tb_seq_proto.sv') "compile_seq$depth.log"
        Run $runtime @($sim) "seq$depth.log"
        if(!(Select-String -LiteralPath (Join-Path $out "seq$depth.log") -SimpleMatch "PASS seq_proto DEPTH=$depth " -Quiet)) {throw 'Missing sequencer PASS'}
    }
    foreach($variant in @(@(32,1),@(16,1),@(16,0))) {
        $depth,$latches=$variant; $stem="${depth}_${latches}"
        $sim="build/programmable-proto/$stem.vvp"
        Run $compiler @('-g2012','-Wall','-s','tb_programmable_uart',"-Ptb_programmable_uart.DEPTH=$depth", "-Ptb_programmable_uart.USE_LATCHES=$latches",
            '-o',$sim,'-c','programmable-proto.f','src/bench/tb_programmable_uart.sv') "compile_$stem.log"
        Run $runtime @($sim,"+vectors=build/programmable-proto/$depth.mem") "simulate_$stem.log"
        if(!(Select-String -LiteralPath (Join-Path $out "simulate_$stem.log") -SimpleMatch "PASS programmable_uart DEPTH=$depth USE_LATCHES=$latches " -Quiet)) {throw 'Missing UART PASS'}
    }
    if($Mutations) {
        Run $runtime @('build/programmable-proto/16_0.vvp','+vectors=build/programmable-proto/unsafe-stop/16.mem') 'mutation_stop.log' 'SAFE capture only after complete stop bit'
        $text=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'src/prototype/pe_seq_proto.v'))
        if(-not $text.Contains('if(execution_allowed_i) case(opcode)')) {throw 'Mutation target missing'}
        $mutant='build/programmable-proto/unguarded_seq.v'
        [IO.File]::WriteAllText((Join-Path $PSScriptRoot $mutant),$text.Replace('if(execution_allowed_i) case(opcode)',"if(1'b1) case(opcode)"),(New-Object Text.UTF8Encoding($false)))
        $sources=@(Get-Content programmable-proto.f | ForEach-Object {if($_ -eq 'src/prototype/pe_seq_proto.v') {$mutant} else {$_}})
        [IO.File]::WriteAllLines((Join-Path $out 'unguarded.f'),[string[]]$sources,(New-Object Text.UTF8Encoding($false)))
        Run $compiler @('-g2012','-Wall','-s','tb_programmable_uart','-o','build/programmable-proto/unguarded.vvp','-c','build/programmable-proto/unguarded.f','src/bench/tb_programmable_uart.sv') 'compile_unguarded.log'
        Run $runtime @('build/programmable-proto/unguarded.vvp','+vectors=build/programmable-proto/16.mem') 'mutation_guard.log' 'capture vetoes old PC advancement'
        Write-Output 'PASS programmable_proto mutations=2 assertion-detected'
    }
} finally {$env:PATH=$oldPath;Pop-Location}
