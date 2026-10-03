param([ValidateRange(1,255)][int]$Bytes=2, [switch]$Loop, [switch]$Mutations,
      [string]$PythonExe='', [string]$IcarusBin='.local-tools/iverilog/ucrt64/bin',
      [string]$RuntimeBin='C:/msys64/ucrt64/bin')
$ErrorActionPreference='Stop'
$oldPath=$env:PATH
Push-Location $PSScriptRoot
try {
    if(-not $PythonExe){$PythonExe=Join-Path $PSScriptRoot '.local-tools/oss-cad-suite/lib/python3.exe'}
    $python=(Get-Command $PythonExe -ErrorAction Stop).Source
    if(-not $Loop -and $Bytes -notin @(2,4)){throw 'Unrolled bursts must have 2 or 4 bytes'}
    if($Bytes -eq 1 -and $Mutations){throw 'Burst program mutations require at least two bytes'}
    $relative=if($Loop){"build/spi-loop$Bytes"}else{"build/spi-burst$Bytes"}
    $loopArgs=if($Loop){@('--loop')}else{@()}
    $loopValue=if($Loop){1}else{0}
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
    Run $python @('-m','unittest','discover','-s','tools/assembler','-p','test_proto_asm.py','-v') 'assembler.log'
    Run $python (@('tools/assembler/generate_spi_proto.py','--out-dir',$relative,'--burst-bytes',"$Bytes")+$loopArgs) 'generate.log'
    $mutants=@(
        @{Name='early_cs';Failure='CS releases only after the complete burst'},
        @{Name='early_safe';Failure='starved transaction cannot be captured'},
        @{Name='single_byte';Failure='CS releases only after the complete burst'}
    )
    if($Mutations){
        foreach($mutant in $mutants){
            Run $python (@('tools/assembler/generate_spi_proto.py','--out-dir',"$relative/$($mutant.Name)",
                '--burst-bytes',"$Bytes",'--mutation',$mutant.Name)+$loopArgs) "generate_$($mutant.Name).log"
        }
    }
    $compiler=Join-Path (Resolve-Path $IcarusBin).Path 'iverilog.exe'
    $runtime=Join-Path (Resolve-Path $IcarusBin).Path 'vvp.exe'
    $env:PATH=(Resolve-Path $IcarusBin).Path+';'+(Resolve-Path $RuntimeBin).Path+';'+$oldPath
    $variants=@(@(32,1),@(16,1),@(16,0))
    if($Bytes -eq 4 -and -not $Loop){$variants=@(,@(32,1))}
    foreach($variant in $variants){
        $depth,$latches=$variant;$stem="${depth}_${latches}"
        $sim="$relative/$stem.vvp"
        Run $compiler @('-g2012','-Wall','-s','tb_spi_burst',"-Ptb_spi_burst.DEPTH=$depth",
            "-Ptb_spi_burst.USE_LATCHES=$latches","-Ptb_spi_burst.BYTES=$Bytes","-Ptb_spi_burst.LOOP_PROGRAM=$loopValue",'-o',$sim,
            '-c','programmable-proto.f','src/bench/tb_spi_burst.sv') "compile_$stem.log"
        Run $runtime @($sim,"+vectors=$relative/$depth.mem") "simulate_$stem.log"
        if(!(Select-String -LiteralPath (Join-Path $out "simulate_$stem.log") -SimpleMatch "PASS spi_burst DEPTH=$depth USE_LATCHES=$latches BYTES=$Bytes " -Quiet)){
            throw "Missing burst PASS: $stem"
        }
    }
    if($Mutations){
        foreach($mutant in $mutants){
            Run $runtime @($sim,"+vectors=$relative/$($mutant.Name)/$depth.mem") "mutation_$($mutant.Name).log" $mutant.Failure
        }
        Write-Output "PASS spi_burst BYTES=$Bytes mutations=3 assertion-detected"
    }
} finally {$env:PATH=$oldPath;Pop-Location}
