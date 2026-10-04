param(
    [ValidatePattern('^local_[0-9]{8}T[0-9]{6}Z$')][string]$FromRun='local_20261002T114149Z',
    [ValidateRange(1,4)][int]$Threads=2
)
$ErrorActionPreference='Stop'
Push-Location $PSScriptRoot
try {
    $base=(Resolve-Path 'build/cmos5l-preflight').Path
    $design="$base/full-chip/src"
    $state="$design/runs/$FromRun/43-openroad-stamidpnr-3/state_out.json"
    if(!(Test-Path -LiteralPath $state)){throw 'Completed pre-routing checkpoint is required'}
    $template=Get-Content "$base/template-result.json" -Raw | ConvertFrom-Json
    if($template.exit_code -ne 0){throw 'The unmodified template must have passed first'}
    $config=Get-Content "$design/user_config.json" -Raw | ConvertFrom-Json
    $hashes=@{}
    foreach($entry in @($config.VERILOG_FILES)+@('dir::cmos5l_intentional_storage.vlt')){
        if(!$entry.StartsWith('dir::') -or $entry.Contains('..')){throw "Unexpected staged source: $entry"}
        $relative=$entry.Substring(5)
        $staged=(Get-FileHash -LiteralPath "$design/$relative" -Algorithm SHA256).Hash.ToLower()
        $current=(Get-FileHash -LiteralPath "src/$relative" -Algorithm SHA256).Hash.ToLower()
        if($staged -ne $current){throw "Staged source differs from current source: $relative"}
        $hashes["src/$relative"]=$current
    }
    $reviewed=@{
        'src/pe_program_bank.v'='d6af67e917fae779b3695ed325fe8f54d800ed4346b339e22c683b6601f061c1';
        'src/pe_program_store_local.v'='aa708ea1c8a83ad895b71832e7a2f9cd13718f633182bb705d02025d7288491a'
    }
    foreach($name in $reviewed.Keys){
        if($hashes[$name] -ne $reviewed[$name]){throw "Storage lint waiver needs fresh review: $name"}
    }
    $running=& docker ps --filter 'name=hwjane-cmos5l-' --format '{{.Names}}'
    if($LASTEXITCODE -ne 0){throw 'Cannot query Docker'}
    if($running){throw 'Stop or finish the existing CMOS5L build before rerouting in this memory-limited VM'}
    $tag='route_'+[DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ')
    $image='ghcr.io/librelane/librelane@sha256:d109140b8f17fc54f4fca998beb8124f4949404ec52e339eebd2250854a18b5a'
    $containerDesign='/work/build/cmos5l-preflight/full-chip/src'
    $log="$base/$tag.log"
    $record=@{status='RUNNING';from_run=$FromRun;run_tag=$tag;threads=$Threads;image=$image;
        source_hashes=$hashes;checkpoint_sha256=(Get-FileHash $state -Algorithm SHA256).Hash.ToLower();
        config_sha256=(Get-FileHash "$design/config_merged.json" -Algorithm SHA256).Hash.ToLower();
        runner_sha256=(Get-FileHash $PSCommandPath -Algorithm SHA256).Hash.ToLower();
        overrides=@{OPENROAD_THREADS=$Threads;DRT_SAVE_SNAPSHOTS=$true;DRT_SAVE_DRC_REPORT_ITERS=1};log=$log}
    $utf8=New-Object Text.UTF8Encoding($false)
    [IO.File]::WriteAllText("$base/reroute-result.json",($record|ConvertTo-Json -Depth 5)+"`n",$utf8)
    $ErrorActionPreference='Continue'
    & docker run --rm --name hwjane-cmos5l-reroute --mount "type=bind,source=$base,target=/work/build/cmos5l-preflight" --mount 'type=volume,source=hwjane-cmos5l-pdk-2bbec755,target=/pdk,readonly' -e CI=1 $image python -m librelane --pdk-root /pdk --pdk ihp-sg13cmos5l --manual-pdk --jobs $Threads --run-tag $tag --hide-progress-bar --from OpenROAD.DetailedRouting --with-initial-state "$containerDesign/runs/$FromRun/43-openroad-stamidpnr-3/state_out.json" --override-config "OPENROAD_THREADS=$Threads" --override-config 'DRT_SAVE_SNAPSHOTS=true' --override-config 'DRT_SAVE_DRC_REPORT_ITERS=1' "$containerDesign/config_merged.json" *> $log
    $code=$LASTEXITCODE
    $ErrorActionPreference='Stop'
    $record.status='EXITED';$record.exit_code=$code
    [IO.File]::WriteAllText("$base/reroute-result.json",($record|ConvertTo-Json -Depth 5)+"`n",$utf8)
    if($code -ne 0){throw "Routing continuation failed, exit ${code}: $log"}
    Write-Output "PASS flow execution: $tag; review final timing, DRC, LVS and skipped checks before signoff"
} finally {Pop-Location}
