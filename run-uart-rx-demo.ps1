param([string]$IcarusBin = '', [string]$RuntimeBin = '', [switch]$Mutations)
$ErrorActionPreference = 'Stop'
$originalPath = $env:PATH
Push-Location $PSScriptRoot
try {
    if ($IcarusBin) { $env:PATH = (Resolve-Path -LiteralPath $IcarusBin).Path + ';' + $env:PATH }
    if ($RuntimeBin) { $env:PATH = $env:PATH + ';' + (Resolve-Path -LiteralPath $RuntimeBin).Path }
    $compiler = (Get-Command iverilog -ErrorAction Stop).Source
    $runtime = (Get-Command vvp -ErrorAction Stop).Source
    New-Item -ItemType Directory -Force build/uart-rx-demo | Out-Null
    function Invoke-RxTool {
        param([string]$Executable, [string[]]$ToolArguments, [string]$LogPath)
        $ErrorActionPreference = 'Continue'
        $output = @(& $Executable @ToolArguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
        [System.IO.File]::WriteAllLines((Join-Path (Get-Location) $LogPath), [string[]]$output, (New-Object System.Text.UTF8Encoding($false)))
        $output | ForEach-Object { Write-Output $_ }
        if ($code -ne 0 -or ($output -match '(?i)(^error:|^fatal:|failed to open|syntax error)')) { throw "Tool failed (exit $code); see $LogPath" }
    }
    foreach ($depth in @(1,3,4)) {
        $output = "build/uart-rx-demo/rx_${depth}.vvp"
        Invoke-RxTool -Executable $compiler -ToolArguments @(
            '-g2012','-Wall','-s','tb_uart_rx_demo',"-Ptb_uart_rx_demo.FIFO_DEPTH=$depth",'-o',$output,
            '-c','uart-rx-demo.f','src/pe_pin_bank.v','src/demo/pe_uart_tx_demo.v','src/bench/tb_uart_rx_demo.sv'
        ) -LogPath "build/uart-rx-demo/compile_${depth}.log"
        $log = "build/uart-rx-demo/simulate_${depth}.log"
        Invoke-RxTool -Executable $runtime -ToolArguments @($output) -LogPath $log
        if (!(Select-String -LiteralPath $log -SimpleMatch "PASS uart_rx_demo DEPTH=$depth " -Quiet)) { throw "Missing PASS: $log" }
    }
    if ($Mutations) {
        New-Item -ItemType Directory -Force build/uart-rx-demo/mutations | Out-Null
        $source = 'src/demo/pe_uart_rx_demo.v'
        $original = [IO.File]::ReadAllText((Join-Path (Get-Location) $source))
        $cases = @(
            @{ name='reversed_rx'; old=".width_i(2'b00),.lsb_first_i(1'b1),"; replacement=".width_i(2'b00),.lsb_first_i(1'b0),"; expected='peer receives exact TX-host byte order' },
            @{ name='accept_bad_stop'; old='assign good_stop=frame_done_o && serial;'; replacement='assign good_stop=frame_done_o;'; expected='receive outcomes exclusive' },
            @{ name='short_idle'; old="wire [19:0] idle_required=({4'b0,bit_clocks_i}<<3)+({4'b0,bit_clocks_i}<<1);"; replacement="wire [19:0] idle_required={4'b0,bit_clocks_i};"; expected='unqualified stream is discarded' },
            @{ name='stall_sampling'; old=".enable_i(1'b1),.event_ready_i(autonomous_grant && count_active),"; replacement='.enable_i(execution_enable_i),.event_ready_i(autonomous_grant && count_active),'; expected='false start detected once' }
        )
        foreach ($case in $cases) {
            if (-not $original.Contains($case.old)) { throw "Mutation anchor missing: $($case.name)" }
            $mutant = "build/uart-rx-demo/mutations/$($case.name).v"
            [IO.File]::WriteAllText((Join-Path (Get-Location) $mutant), $original.Replace($case.old,$case.replacement), (New-Object System.Text.UTF8Encoding($false)))
            $output = "build/uart-rx-demo/mutations/$($case.name).vvp"
            $sources = @(Get-Content uart-rx-demo.f | ForEach-Object { if ($_ -eq $source) { $mutant } else { $_ } })
            $arguments = @('-g2012','-Wall','-s','tb_uart_rx_demo','-Ptb_uart_rx_demo.FIFO_DEPTH=3','-o',$output) + $sources + @('src/pe_pin_bank.v','src/demo/pe_uart_tx_demo.v','src/bench/tb_uart_rx_demo.sv')
            Invoke-RxTool -Executable $compiler -ToolArguments $arguments -LogPath "build/uart-rx-demo/mutations/compile_$($case.name).log"
            $ErrorActionPreference = 'Continue'
            $result = @(& $runtime $output 2>&1 | ForEach-Object { "$_" })
            $code = $LASTEXITCODE
            $ErrorActionPreference = 'Stop'
            [IO.File]::WriteAllLines((Join-Path (Get-Location) "build/uart-rx-demo/mutations/simulate_$($case.name).log"), [string[]]$result, (New-Object System.Text.UTF8Encoding($false)))
            if ($code -eq 0 -or -not ($result -match '^FATAL:') -or -not ($result -match [regex]::Escape($case.expected))) {
                throw "Mutation did not fail at its intended assertion: $($case.name)"
            }
            Write-Output "PASS detected mutation $($case.name): $($result[0])"
        }
    }
} finally { $env:PATH = $originalPath; Pop-Location }
