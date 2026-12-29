param([switch]$Mutations,[string]$PythonExe='',
      [string]$IcarusBin='.local-tools/iverilog/ucrt64/bin',[string]$RuntimeBin='C:/msys64/ucrt64/bin')
$ErrorActionPreference='Stop'
$oldPath=$env:PATH
Push-Location $PSScriptRoot
try {
    if(-not $PythonExe){$PythonExe=Join-Path $PSScriptRoot '.local-tools/oss-cad-suite/lib/python3.exe'}
    $python=(Get-Command $PythonExe -ErrorAction Stop).Source
    $relative='build/i2c-read'
    $out=Join-Path $PSScriptRoot $relative
    New-Item -ItemType Directory -Force $out | Out-Null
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
    Run $python @('-m','unittest','discover','-s','tools/host','-p','test_i2c_read.py','-v') 'host.log'
    Run $python @('tools/assembler/generate_i2c_read.py','--out-dir',$relative) 'generate.log'
    $mutants=@(
        @{Name='drive_high';Failure='open-drain pins never drive high'},
        @{Name='early_safe';Failure='capture requires STOP'},
        @{Name='always_nack';Failure='controller ACKs every intermediate byte'},
        @{Name='always_ack';Failure='controller NACKs final byte by releasing SDA'},
        @{Name='wrong_choice';Failure='controller releases SDA for target data'},
        @{Name='ignore_nack';Failure='read reaches STOP without another token'},
        @{Name='wrong_shift';Failure='host response matches target address status or data'},
        @{Name='ignore_stretch';Failure='stretch waits for actual SCL high'}
    )
    if($Mutations){foreach($mutant in $mutants){
        Run $python @('tools/assembler/generate_i2c_read.py','--out-dir',"$relative/$($mutant.Name)",
            '--mutation',$mutant.Name) "generate_$($mutant.Name).log"
    }}
    $compiler=Join-Path (Resolve-Path $IcarusBin).Path 'iverilog.exe'
    $runtime=Join-Path (Resolve-Path $IcarusBin).Path 'vvp.exe'
    $env:PATH=(Resolve-Path $IcarusBin).Path+';'+(Resolve-Path $RuntimeBin).Path+';'+$oldPath
    foreach($latches in @(1,0)){
        $sim="$relative/48_$latches.vvp"
        Run $compiler @('-g2012','-Wall','-s','tb_i2c_read',"-Ptb_i2c_read.USE_LATCHES=$latches",'-o',$sim,
            '-c','programmable-proto.f','src/bench/tb_i2c_read.sv') "compile_$latches.log"
        Run $runtime @($sim,"+vectors=$relative/48.mem") "simulate_$latches.log"
        if(!(Select-String -LiteralPath (Join-Path $out "simulate_$latches.log") -SimpleMatch "PASS i2c_read USE_LATCHES=$latches " -Quiet)){
            throw "Missing I2C read PASS: $latches"
        }
    }
    if($Mutations){
        foreach($mutant in $mutants){
            Run $runtime @($sim,"+vectors=$relative/$($mutant.Name)/48.mem") "mutation_$($mutant.Name).log" $mutant.Failure
        }
        Write-Output 'PASS i2c_read mutations=8 assertion-detected'
    }
} finally {$env:PATH=$oldPath;Pop-Location}
