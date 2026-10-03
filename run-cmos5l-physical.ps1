param([ValidateSet('template','full-chip')][string]$Variant='template')
$ErrorActionPreference='Stop'
Push-Location $PSScriptRoot
try {
    $out=(Resolve-Path 'build/cmos5l-preflight').Path
    $script=(Resolve-Path 'run-cmos5l-local.sh').Path
    $image='ghcr.io/librelane/librelane@sha256:d109140b8f17fc54f4fca998beb8124f4949404ec52e339eebd2250854a18b5a'
    $volume='hwjane-cmos5l-pdk-2bbec755'
    $utf8=New-Object Text.UTF8Encoding($false)
    if(!(Test-Path "$out/pdk-linux.tar")){throw 'Export the pinned PDK to pdk-linux.tar with git archive first'}
    if($Variant -eq 'full-chip'){
        if(!(Test-Path "$out/template-result.json")){throw 'Run the unmodified template first'}
        $smoke=Get-Content "$out/template-result.json" -Raw | ConvertFrom-Json
        if($smoke.exit_code -ne 0){throw 'Template has not passed; resolve its failure first'}
        $reviewed=@{
            'pe_program_bank.v'='d6af67e917fae779b3695ed325fe8f54d800ed4346b339e22c683b6601f061c1';
            'pe_program_store_local.v'='aa708ea1c8a83ad895b71832e7a2f9cd13718f633182bb705d02025d7288491a'
        }
        foreach($name in $reviewed.Keys){
            foreach($path in @("src/$name","$out/full-chip/src/$name")){
                if((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower() -ne $reviewed[$name]){
                    throw "Storage lint waiver requires fresh review: $path"
                }
            }
        }
    }
    $mounts=@('--mount',"type=bind,source=$out,target=/work/build/cmos5l-preflight",
        '--mount',"type=bind,source=$script,target=/work/run-cmos5l-local.sh,readonly",
        '--mount',"type=volume,source=$volume,target=/pdk")
    # Extract inside Linux: Windows Git checkouts may flatten PDK symlinks.
    # The revision-specific volume is retained for reproducible subsequent runs.
    & docker run --rm @mounts $image bash -lc 'set -eu; if [ ! -f /pdk/.hwjane-ready ]; then tar -xf /work/build/cmos5l-preflight/pdk-linux.tar -C /pdk; test -s /pdk/ihp-sg13cmos5l/libs.tech/librelane/IHP_rcx_patterns.rules; test -L /pdk/ihp-sg13cmos5l/libs.tech/librelane/IHP_rcx_patterns.rules; touch /pdk/.hwjane-ready; fi'
    if($LASTEXITCODE -ne 0){throw 'Linux PDK extraction failed'}
    $stamp=Get-Date -Format 'yyyyMMddTHHmmss'
    $log="$out/$Variant-$stamp.log"
    $ErrorActionPreference='Continue'
    & docker run --rm --name "hwjane-cmos5l-$Variant" @mounts -e CMOS5L_PDK_ROOT=/pdk $image bash /work/run-cmos5l-local.sh $Variant *> $log
    $code=$LASTEXITCODE
    $ErrorActionPreference='Stop'
    $record=@{variant=$Variant;exit_code=$code;log=$log;image=$image;pdk_revision='2bbec755dc67ca3db0261c3d6163e15735d66710';
        runner_sha256=(Get-FileHash -Algorithm SHA256 -LiteralPath $script).Hash}
    [IO.File]::WriteAllText("$out/$Variant-result.json",($record|ConvertTo-Json)+"`n",$utf8)
    if($code -ne 0){throw "Physical flow failed, exit ${code}: $log"}
    Write-Output "PASS $Variant LibreLane execution; inspect timing, skipped checks and physical metrics in $log"
} finally {Pop-Location}
