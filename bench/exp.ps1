#requires -Version 5.1
[CmdletBinding(PositionalBinding=$false)]
param(
    [Parameter(Position=0)][ValidateSet('help','init','preflight','boot','bias','arm','dds','dryrun','capture','ila','uxr','eval-single','awg','eval-md','run-preset')]
    [string]$Command = 'help',
    [Parameter(Position=1)][Alias('Action')][string]$SubCommand,
    [string]$Profile,
    [string]$SessionRoot, [string]$Session, [string]$Tag,
    [ValidateSet('A','B')][string]$Mode, [switch]$DryRun,
    [switch]$SkipJtag, [switch]$SkipInstruments,
    [ValidateSet('all','count','hrrp')][string]$Target = 'all',
    [switch]$SkipUartCheck, [ValidateRange(0,3600)][int]$BootSettleSec = 15,
    [ValidateRange(1,3600)][int]$UartWatchSec = 65,
    [Alias('BiasCom','Port')][string]$Com,
    [ValidateRange(0,1024)][int]$RcmcRadius, [ValidateRange(0,10000)][int]$DelayUs,
    [ValidateSet(0,200000,240000)][int]$Samples, [switch]$StatusOnly,
    [string]$ModelFile, [double]$SilenceMs, [ValidateRange(1,32)][int]$Subframes,
    [ValidateRange(1,2147483647)][int]$MaxFrames = 3, [double]$DtSec = 0,
    [double]$LoOffsetUs, [double]$RangeOffsetM, [switch]$UseSchedule,
    [ValidateSet('viewer','udp')][string]$Receiver = 'viewer',
    [ValidateRange(0,2147483647)][int]$MaxCpiFrames = 0,
    [ValidateRange(0,2147483647)][int]$MaxRvFrames = 0, [switch]$SavePng,
    [ValidateSet('receiver','relay','awg','all')][string]$Service = 'all',
    [ValidateSet('stdout','stderr')][string]$Stream = 'stdout',
    [ValidateRange(1,2147483647)][int]$Tail = 50, [switch]$Follow,
    [ValidateRange(1,2147483647)][int]$TimeoutSec = 120, [switch]$Immediate,
    [string[]]$Channels = @('CH1','CH3'), [switch]$Assess, [switch]$AllowWithoutRelay,
    [ValidateSet('zxt4','rcs10','multiframe')][string]$Waveform = 'zxt4',
    [ValidateSet('zxt4','rcs10')][string]$TargetModel = 'zxt4',
    [ValidateNotNullOrEmpty()][string]$Epochs, [switch]$ScheduleOnly, [switch]$Background,
    [ValidateRange(1,2147483647)][int]$BatchIndex = 1,
    [ValidateRange(1,2147483647)][int]$FramesPerBatch = 1,
    [ValidateRange(0L,4294967295L)][long]$FirstFrameId = 0,
    [double]$MaxBatchSamples = 2e9,
    [string]$TargetIds = '0..9', [string]$TipGateBounds = '-0.85,-0.36', [double]$TipGateOffset = 0,
    [ValidateNotNullOrEmpty()][string]$HrrpFrameIds,
    [ValidateSet('single_zxt4','single_rcs10','multiframe')][string]$Preset,
    [switch]$ColdBoot, [switch]$SkipAwg, [switch]$WithIla, [switch]$WithUxr, [switch]$NoEval,
    [ValidateRange(1,2147483647)][int]$WaitTimeoutSec = 180, [switch]$Yes,
    [ValidatePattern('^(last|[1-9][0-9]*)$')][string]$BinIndex = 'last',
    [string]$BinFile, [ValidateSet('auto','model_ca')][string]$PhaseComp = 'auto', [switch]$NoPlots
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
if (!$Profile) { $Profile = "$PSScriptRoot\profiles\amd495_default.psd1" }
foreach ($module in 'BenchCommon','BenchParsers','BenchProcess') {
    Import-Module "$PSScriptRoot\lib\$module.psm1" -DisableNameChecking
}

# Read the UTF-8 help explicitly, since Windows PowerShell assumes ANSI for BOM-less scripts.
<#
@help 全局使用 .\exp.ps1 命令 [动作] [-Profile 路径] [-Session 目录] [-Mode A|B] [-DryRun]
模式 A 默认移动本振、固定窗、半径 250。模式 B 固定本振、移窗、半径 80。
-DryRun 只预演，不操作硬件或写入文件。dryrun 命令本身会收包。用 help 命令名查看示例。
@init 创建唯一会话并更新当前指针。后续可传 -Session 或使用同一 -SessionRoot。
.\exp.ps1 init -Mode A -Tag zxt4
@preflight 检查服务器接口、10GbE、仪器、串口、JTAG 和端口占用。
.\exp.ps1 preflight [-SkipJtag] [-SkipInstruments]
@boot 仅启动 count 和 hrrp。.1 手工确认 SD 卡冷启动，.2 COM23 仅手动调偏。
.\exp.ps1 boot -Target all -BootSettleSec 15 -UartWatchSec 65 [-SkipUartCheck]
@bias 仅显式控制 .3 COM13。支持 start 和 stop。
.\exp.ps1 bias start
.\exp.ps1 bias -Action stop
@arm 写入网络与 VIO 参数并核对 ARP。-StatusOnly 仅查询，不要求已使能或 ARP 就绪。
.\exp.ps1 arm -DelayUs 1200 -Samples 240000 -RcmcRadius 250
.\exp.ps1 arm -Target hrrp -StatusOnly
@dds 先暂停 AWG B12 外触发，再配置 .1 标定与周期。
.\exp.ps1 dds -SilenceMs 1.2 -Subframes 32 [-ModelFile 路径]
@dryrun 接收 RV 数据并验证打包，不向 .1 或 .2 发包。
.\exp.ps1 dryrun -MaxFrames 3 -DtSec 0 -RangeOffsetM -90 -LoOffsetUs -0.095
@capture 先启动接收器，随后启动中继。单帧用 -DtSec 0，多帧可改用 -UseSchedule。
.\exp.ps1 capture start -Receiver viewer -SavePng -MaxCpiFrames 10 -MaxRvFrames 0
.\exp.ps1 capture start -Receiver udp
.\exp.ps1 capture status
.\exp.ps1 capture logs -Service relay -Stream stderr -Tail 50 -Follow
.\exp.ps1 capture logs -Service awg -Tail 50
.\exp.ps1 capture stop -Service receiver
.\exp.ps1 capture stop -Service all
@ila 抓取板内时延并计算 33.2 ms 周期余量。
.\exp.ps1 ila -TimeoutSec 120 -Immediate
@uxr 中继运行时按顺序采集示波器通道。独立采集可用 -AllowWithoutRelay。
.\exp.ps1 uxr -Channels CH1,CH3 -Assess -Waveform zxt4
@eval-single 选最新完整帧或从 1 开始编号的完整帧，可改用 -BinFile 路径。
.\exp.ps1 eval-single -BinIndex last -Waveform rcs10 -PhaseComp model_ca -NoPlots
@awg 单帧连续播放或分批单次播放。默认每批上限 2e9 点，完整帧需显式传 2124800000。
.\exp.ps1 awg -Waveform zxt4 [-Background]
.\exp.ps1 awg -Waveform rcs10 -DryRun
.\exp.ps1 awg -Waveform multiframe -TargetModel zxt4 -Epochs "0:0.2:2.0" -FirstFrameId 0 -FramesPerBatch 1 -MaxBatchSamples 2124800000 -ScheduleOnly
计划确认后用 -BatchIndex 1 替换 -ScheduleOnly，按批次递增。
@eval-md MD_ZT 多历元评估，默认从计划匹配时间，-Epochs 可指定各 CPI 的 ISAR 时刻。
.\exp.ps1 eval-md -TargetIds "0..9" -TipGateBounds "-0.85,-0.36" -TipGateOffset 0 -RcmcRadius 250 -NoPlots
.\exp.ps1 eval-md -TargetIds "0,3,7" -HrrpFrameIds "4..6" -Epochs "0,0.2,0.4" -DryRun
@run-preset 新建会话，预检并依次配置、采集、评估。仅 -ColdBoot 烧录，-Yes 跳过确认。
.\exp.ps1 run-preset -Preset single_zxt4 -Mode A -Tag uxr -WithIla -WithUxr -MaxCpiFrames 20 -DryRun
.\exp.ps1 run-preset -Preset single_rcs10 -LoOffsetUs -0.095 -RangeOffsetM -90 -SkipAwg -NoEval -DryRun
.\exp.ps1 run-preset -Preset multiframe -Epochs "0:0.2:2.0" -TargetModel zxt4 -RcmcRadius 250 -DelayUs 1200 -WaitTimeoutSec 180 -DryRun
#>
if ($Command -eq 'help') {
    $docs = ([IO.File]::ReadAllText($PSCommandPath,[Text.Encoding]::UTF8) -split '<#',2)[1].Split('#')[0]
    $sections = @($docs.Trim() -split '(?m)^@' | Where-Object { $_ -and (!$SubCommand -or $_.StartsWith("$SubCommand ", 'OrdinalIgnoreCase')) })
    if (!$sections) { throw "Unknown command: $SubCommand" }
    $sections
    return
}

function Invoke-Tool {
    param([string]$File, [string[]]$Arguments, [string]$Log)
    Write-Host "$File $(Join-BenchArguments $Arguments)"
    if ($DryRun) { return }
    if (![IO.File]::Exists($File)) { throw "Tool not found: $File" }
    # Native stderr is diagnostic output. Check the actual native exit code separately.
    try {
        $ErrorActionPreference = 'Continue'
        $lines = @(& $File @Arguments 2>&1 | ForEach-Object { "$_" })
        $rc = $LASTEXITCODE
    } finally { $ErrorActionPreference = 'Stop' }
    $output = $lines -join [Environment]::NewLine
    if ($Log) { Write-BenchText $Log $output }
    Write-Host $output
    if ($rc -ne 0) { throw "$File failed (exit $rc). $Log" }
    $output
}

function Assert-FreePorts {
    param([int[]]$Ports)
    Write-Host "Check UDP ports $($Ports -join ',')"
    if ($DryRun) { return }
    $busy = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveUdpListeners() |
        Where-Object { $_.Port -in $Ports }
    if ($busy) {
        Get-BenchUdpPortOwners $Ports | Out-Host
        throw "UDP port busy: $busy"
    }
}

function Invoke-Preflight {
    $checks = @{
        "$scripts\hrrp_board_arm.tcl" = @('-ltx','-status_only')
        "$scripts\rv_hrrp_host_relay.py" = @('step2x10','--lo-relock-first')
        "$($p.RvRoot)\functions\hil\hil_stream_isar_rf.m" = @('rcs_pulse_cache')
        "$($p.MdRoot)\functions\md_zt_eval_measured_session.m" = @('loStartSecPerPulse','tipGateSearchBoundsM')
    }
    foreach ($file in $checks.Keys) {
        Write-Host "Check P1 interface $file $($checks[$file])"
        if (!$DryRun) {
            $source = [IO.File]::ReadAllText($file)
            foreach ($token in $checks[$file]) {
                if (!$source.Contains($token)) { throw "Missing $token in $file" }
            }
        }
    }
    Write-Host "Get-NetIPAddress $($p.HostIp)/24 Preferred, Get-NetAdapter 10 Gbps, Get-NetIPInterface MTU >= 9000"
    $ports = @($p.Count.Uart,$p.BiasCom,$p.Hrrp.Uart,$p.ForbiddenBiasCom)
    Write-Host "Read-only Get-CimInstance Win32_SerialPort $ports"
    if (!$DryRun) {
        $ip = Get-NetIPAddress -AddressFamily IPv4 -IPAddress $p.HostIp
        $nic = Get-NetAdapter -InterfaceIndex $ip.InterfaceIndex
        $net = Get-NetIPInterface -InterfaceIndex $ip.InterfaceIndex -AddressFamily IPv4
        if ($ip.AddressState -ne 'Preferred' -or $ip.PrefixLength -ne 24 -or $nic.Status -ne 'Up' -or
            $nic.TransmitLinkSpeed -lt 10000000000 -or $nic.ReceiveLinkSpeed -lt 10000000000 -or
            $net.NlMtu -lt 9000) { throw '10GbE check failed' }
        $serial = Get-CimInstance Win32_SerialPort
        foreach ($port in $ports) { if ($port -notin $serial.DeviceID) { throw "Missing $port" } }
    }
    Assert-FreePorts $allPorts
    if (!$SkipInstruments) {
        foreach ($ip in $p.AwgIp,$p.UxrIp) {
            Write-Host "Test-Connection $ip"
            if (!$DryRun -and !(Test-Connection -ComputerName $ip -Count 1 -Quiet)) { throw "Ping failed: $ip" }
        }
    }
    if (!$SkipJtag) {
        $out = Invoke-Tool $p.Xsct @('-eval','connect; jtag targets; exit')
        foreach ($board in $p.Count,$p.Hrrp) {
            $sn = $board.JtagSn + 'A'
            Write-Host "Check JTAG $sn"
            if (!$DryRun -and $out -notmatch $sn) { throw "Missing cable $sn" }
        }
    }
}

function Invoke-BoardBoot {
    param([string]$Name, [string[]]$Arguments)
    $port = $p[$Name].Uart
    Assert-BenchComSafe $port uart
    $uartLog = "$logs\$($Name)_$($port)_$stamp.log"
    $xsctLog = "$logs\$($Name)_xsct_$stamp.log"
    if (!$SkipUartCheck) {
        if ($UartWatchSec -le $BootSettleSec) { throw 'UartWatchSec must exceed BootSettleSec' }
        Write-Host "UART $port 115200 8N1 -> $uartLog (watch $UartWatchSec s)"
    }
    if ($DryRun) { Invoke-Tool $p.Xsct $Arguments; return }
    $worker = $null
    $stopEvent = $null
    try {
        if (!$SkipUartCheck) {
            $eventName = 'bench_' + [guid]::NewGuid().ToString('N')
            $stopEvent = [Threading.EventWaitHandle]::new($false,'ManualReset',$eventName)
            $reader = {
                param($port,$path,$seconds,$eventName)
                $ErrorActionPreference = 'Stop'
                $done = [Threading.EventWaitHandle]::OpenExisting($eventName)
                $uart = [IO.Ports.SerialPort]::new($port,115200,'None',8,'One')
                try {
                    $uart.Open()
                    $writer = [IO.StreamWriter]::new($path,$false,[Text.UTF8Encoding]::new($false))
                    $writer.AutoFlush = $true
                    $deadline = [datetime]::UtcNow.AddSeconds($seconds)
                    do { $writer.Write($uart.ReadExisting()) }
                    until ($done.WaitOne(100) -or [datetime]::UtcNow -gt $deadline)
                    $writer.Write($uart.ReadExisting())
                } finally {
                    if ($writer) { $writer.Dispose() }
                    $uart.Dispose()
                    $done.Dispose()
                }
            }
            $code = "& { $reader } '$port' '$($uartLog.Replace("'","''"))' $UartWatchSec '$eventName'"
            $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
            $worker = Start-Process "$PSHOME\powershell.exe" -ArgumentList "-NoProfile -NonInteractive -EncodedCommand $encoded" -WindowStyle Hidden -PassThru
            $until = [datetime]::UtcNow.AddSeconds(10)
            while (![IO.File]::Exists($uartLog)) {
                if ($worker.HasExited -or [datetime]::UtcNow -gt $until) { throw "Cannot open $port" }
                Start-Sleep -Milliseconds 100
            }
        }
        $out = Invoke-Tool $p.Xsct $Arguments $xsctLog
        Start-Sleep -Seconds $BootSettleSec
    } finally {
        if ($stopEvent) { [void]$stopEvent.Set(); $stopEvent.Dispose() }
        if ($worker -and !$worker.WaitForExit(3000)) { $worker.Kill(); throw "UART timeout: $port" }
    }
    $uartText = ''
    if (!$SkipUartCheck) {
        if ($worker.ExitCode -ne 0) { throw "UART failed: $port" }
        $uartText = [IO.File]::ReadAllText($uartLog)
    }
    if (!(Test-BenchBootLog $Name $out $uartText 0 -SkipUartCheck:$SkipUartCheck)) { throw "$Name boot check failed: $logs" }
    Write-Host "$Name boot PASS"
}

function Start-Capture {
    if ($Receiver -eq 'udp' -and ($SavePng -or $MaxCpiFrames)) {
        throw 'SavePng and MaxCpiFrames require -Receiver viewer'
    }
    if ($UseSchedule -and $dtSpecified) { throw 'UseSchedule conflicts with DtSec' }
    if ($UseSchedule -and (!$DryRun -or [IO.Directory]::Exists($Session)) -and
        ![IO.File]::Exists("$Session\epoch_schedule.json")) { throw 'Missing epoch_schedule.json' }
    Assert-BenchSessionWritable $Session
    Assert-FreePorts $allPorts
    $file = if ($Receiver -eq 'viewer') { 'hrrp_realtime_isar_viewer.py' } else { 'hrrp_udp_receive.py' }
    $rx = @("$scripts\$file",'--bind',$p.HostIp,'--port',$p.Hrrp.HostPort,
            '--peer',$p.Hrrp.Ip,'--board',$p.Hrrp.BoardId,'--output',$Session)
    if ($Receiver -eq 'viewer') { $rx += '--no-gui' }
    if ($SavePng) { $rx += '--save-png' }
    if ($MaxCpiFrames) { $rx += @('--max-frames',$MaxCpiFrames) }
    $tx = Get-BenchRelayArguments $p $cfg $Session $relay
    $jobs = [ordered]@{receiver=$rx; relay=$tx}
    $started = @()
    try {
        foreach ($name in $jobs.Keys) {
            $argv = $jobs[$name]
            Write-Host "Start-Process $name $($p.Python) $(Join-BenchArguments $argv)"
            if ($DryRun) { continue }
            $proc = Start-BenchManagedProcess $Session $name $p.Python $argv
            $started += $name
            $proc | Format-List | Out-Host
            $ports = if ($name -eq 'receiver') { $p.Hrrp.HostPort } else { $p.Count.HostPort,$p.Dds.HostPort }
            $banner = if ($name -eq 'relay') { 'READY RV' } elseif ($Receiver -eq 'viewer') { 'READY HRRP' }
            $deadline = [datetime]::UtcNow.AddSeconds(30)
            do {
                if ((Get-BenchManagedProcesses $Session $name).state -ne 'running') {
                    if ($name -eq 'relay' -and $MaxRvFrames -and
                        ([IO.File]::ReadAllText($proc.stdout_log) -match "\bframes=$MaxRvFrames\b.*lo_errors=0\b")) { break }
                    throw "$name exited early. See $($proc.stderr_log)"
                }
                # Only the plain UDP receiver has no READY message. The relay prints
                # READY after DDS status sync, later than the initial RV bind.
                if (!$banner -or (Get-Content -LiteralPath $proc.stdout_log -Encoding UTF8 -TotalCount 30) -match $banner) {
                    $owned = @(Get-BenchUdpPortOwners $ports | Where-Object OwningProcess -eq $proc.pid |
                        Select-Object -ExpandProperty LocalPort -Unique)
                    if ($owned.Count -eq @($ports).Count) { break }
                }
                if ([datetime]::UtcNow -gt $deadline) { throw "$name startup timeout: $ports" }
                Start-Sleep -Milliseconds 200
            } while ($true)
        }
    } catch {
        foreach ($name in $started) { Stop-BenchManagedProcess $Session $name }
        throw
    }
}

function Invoke-Capture {
    switch ($SubCommand) {
        start { Start-Capture }
        status {
            Write-Host "Get-BenchManagedProcesses, Get-BenchCaptureStats $Session (logs: $logs)"
            if (!$DryRun -or [IO.Directory]::Exists($Session)) {
                Get-BenchManagedProcesses $Session | Format-List
                Get-BenchCaptureStats $Session | Format-List
            }
        }
        stop {
            Write-Host "Stop-BenchManagedProcess $Session -Service $Service"
            Stop-BenchManagedProcess $Session $Service -DryRun:$DryRun
        }
        logs {
            if ($Service -eq 'all') { throw 'Use -Service receiver, relay or awg for logs' }
            $record = Get-BenchManagedProcesses $Session $Service
            $path = if ($record) { $record."$($Stream)_log" } else { "$logs\$($Service)_*.$Stream.log" }
            Write-Host "Get-Content $path -Tail $Tail -Wait=$Follow"
            if (!$DryRun) {
                if (!$record) { throw "No managed $Service" }
                Get-Content -LiteralPath $path -Encoding UTF8 -Tail $Tail -Wait:$Follow
            }
        }
    }
}

function Invoke-Ila {
    $base = "$Session\ila\ila_$stamp"
    $opts = @{Csv="$base.csv"; TimeoutSec=$TimeoutSec; Immediate=$Immediate}
    $argv = Get-BenchBoardArguments $p $cfg hrrp ila $opts
    $csv = "$($base)_timing.csv"
    if (!$DryRun) { [void][IO.Directory]::CreateDirectory("$Session\ila") }
    $null = Invoke-Tool $p.Vivado $argv "$logs\ila_$stamp.log"
    $null = Invoke-Tool $p.Python @("$scripts\hrrp_stage_timing.py",$opts.Csv,'--out',$csv) "$logs\timing_$stamp.log"
    if ($DryRun) { Write-Host '33.2 ms budget minus processing start to MAC complete'; return }
    $rows = Import-Csv -LiteralPath $csv -Encoding UTF8 | Where-Object status -eq 'ok'
    $rows | Where-Object measurement -in 'trigger to DDR ready','DDR ready to processing start','processing start to MAC complete' |
        Format-Table cpi,measurement,ms_at_200MHz -AutoSize
    $complete = @($rows | Where-Object measurement -eq 'processing start to MAC complete')
    if (!$complete.Count) { throw 'Incomplete ILA capture' }
    foreach ($row in $complete) {
        $elapsed = [double]::Parse($row.ms_at_200MHz,[cultureinfo]::InvariantCulture)
        Write-Host ('CPI {0} processing {1:F6} ms, margin {2:F6} ms (33.2 ms)' -f $row.cpi,$elapsed,(33.2-$elapsed))
    }
}

function Invoke-MatlabEntry {
    param([string]$Entry,[hashtable]$Options)
    $Options.mode = $cfg.Mode
    $Options.sessionDir = $Session
    $argv = Get-BenchMatlabArguments $p $Session $Entry $Options -DryRun:$DryRun
    if ($Background) {
        $argv = @('-wait') + $argv
        Write-Host "Start-Process awg $($p.Matlab) $(Join-BenchArguments $argv)"
        if (!$DryRun) { Start-BenchManagedProcess $Session awg $p.Matlab $argv | Format-List }
        return
    }
    $null = Invoke-Tool $p.Matlab $argv "$logs\$($Entry)_$stamp.log"
}

$Command = $Command.ToLowerInvariant()
$SubCommand = $SubCommand.ToLowerInvariant()
if ($Command -eq 'capture') {
    if ($SubCommand -notin 'start','stop','status','logs') { throw 'Use capture start|stop|status|logs' }
} elseif ($Command -eq 'bias') {
    if ($SubCommand -notin 'start','stop') { throw 'Use bias start|stop' }
} elseif ($SubCommand) { throw "Unexpected action: $SubCommand" }

# Reject misplaced options so a typo cannot silently change a hardware command.
$allowed = @{
    init='Tag'; preflight='SkipJtag SkipInstruments'; boot='Target SkipUartCheck BootSettleSec UartWatchSec'
    bias='Com'; arm='Target RcmcRadius DelayUs Samples StatusOnly'; dds='ModelFile SilenceMs Subframes'
    dryrun='MaxFrames DtSec LoOffsetUs RangeOffsetM'
    'capture start'='Receiver LoOffsetUs RangeOffsetM DtSec UseSchedule MaxCpiFrames MaxRvFrames SavePng'
    'capture status'=''; 'capture logs'='Service Stream Tail Follow'; 'capture stop'='Service'
    ila='TimeoutSec Immediate'; uxr='Channels Assess Waveform AllowWithoutRelay'
    'eval-single'='BinIndex BinFile Waveform RcmcRadius PhaseComp NoPlots'
    awg='Waveform Background'
    'eval-md'='TargetIds TipGateBounds TipGateOffset HrrpFrameIds Epochs RcmcRadius NoPlots'
    'run-preset'='Preset Tag ColdBoot SkipAwg NoEval LoOffsetUs RangeOffsetM RcmcRadius DelayUs WaitTimeoutSec Yes'
}
if ($Command -eq 'awg' -and $Waveform -eq 'multiframe') {
    $allowed.awg += ' TargetModel Epochs ScheduleOnly BatchIndex FramesPerBatch FirstFrameId MaxBatchSamples'
} elseif ($Waveform -eq 'multiframe') { throw 'Use -Waveform multiframe only with awg' }
if ($Command -eq 'run-preset') {
    if (!$Preset) { throw 'Specify -Preset single_zxt4|single_rcs10|multiframe' }
    if ($Preset -eq 'multiframe') { $allowed['run-preset'] += ' Epochs TargetModel' }
    else {
        $allowed['run-preset'] += ' MaxCpiFrames WithIla WithUxr'
        if (!$PSBoundParameters.ContainsKey('MaxCpiFrames')) { $MaxCpiFrames = 20 }
        if (!$MaxCpiFrames) { throw 'MaxCpiFrames must be positive for a preset' }
    }
}
$key = if ($Command -eq 'capture') { "capture $SubCommand" } else { $Command }
$valid = ('Command SubCommand Profile SessionRoot Session Mode DryRun Verbose Debug ErrorAction ' + $allowed[$key]) -split ' '
foreach ($option in $PSBoundParameters.Keys) {
    if ($option -notin $valid) { throw "Invalid option -$option for $key" }
}
$p = Import-BenchProfile $Profile
if (!$SessionRoot) { $SessionRoot = "$($p.RvRoot)\results" }
if ($Command -in 'init','run-preset' -and $Session) { throw 'Use -SessionRoot for a new session' }
$meta = $null
if ($Command -notin 'init','preflight','bias','run-preset') {
    $Session = Resolve-BenchSession $Session $SessionRoot -DryRun:$DryRun
    if ([IO.File]::Exists("$Session\session_meta.json")) {
        $meta = Read-BenchSessionMeta $Session
        if (!$Mode) { $Mode = $meta.mode }
        if ($Mode -ne $meta.mode) { throw 'Mode conflicts with session. Use init for a new mode.' }
    }
    if ($key -notin 'capture status','capture logs','capture stop') {
        Assert-BenchArchiveSafe $Session
        $logs = "$Session\logs"
        Assert-BenchArchiveSafe $logs
        if (!$DryRun) { [void][IO.Directory]::CreateDirectory($logs) }
    } else { $logs = "$Session\logs" }
}
if (!$Mode) { $Mode = $p.DefaultMode }
$cfg = Resolve-BenchModeConfig $p $Mode
$fullFrameSamples = 2124800000L # 33.2 ms at 64 GSa/s, aligned to 256 samples
$stamp = Get-Date -Format yyyyMMdd_HHmmssfff
$scripts = "$($p.FpgaRoot)\repo\script"
$allPorts = @($p.Dds.HostPort,$p.Hrrp.HostPort,$p.Count.HostPort)
if (!$PSBoundParameters.ContainsKey('DelayUs')) { $DelayUs = $p.DelayUs }
if (!$PSBoundParameters.ContainsKey('Samples')) { $Samples = $p.Samples }
if (!$PSBoundParameters.ContainsKey('LoOffsetUs')) { $LoOffsetUs = $p.LoOffsetUs }
if (!$PSBoundParameters.ContainsKey('RangeOffsetM')) { $RangeOffsetM = $p.RangeOffsetM }
if (!$PSBoundParameters.ContainsKey('SilenceMs')) { $SilenceMs = $p.SilenceMs }
if (!$PSBoundParameters.ContainsKey('Subframes')) { $Subframes = $p.Subframes }
if (!$PSBoundParameters.ContainsKey('RcmcRadius')) {
    $RcmcRadius = $cfg.DefaultRcmcRadius
    if ($meta -and $Mode -eq $meta.mode -and $meta.PSObject.Properties['rcmcRadius']) { $RcmcRadius = $meta.rcmcRadius }
}
foreach ($number in $RangeOffsetM,$LoOffsetUs,$DtSec,$SilenceMs,$TipGateOffset,$MaxBatchSamples) {
    if ([double]::IsNaN($number) -or [double]::IsInfinity($number)) { throw 'Non-finite input' }
}
if ($DtSec -lt 0) { throw 'Negative DtSec' }
$dtSpecified = $PSBoundParameters.ContainsKey('DtSec')
$relay = @{LoOffsetUs=$LoOffsetUs; RangeOffsetM=$RangeOffsetM; DtSec=$DtSec; UseSchedule=$UseSchedule
           MaxFrames=$MaxRvFrames; Smoke=($Command -eq 'dryrun')}
if (!$DryRun) {
    $env:XILINX_VITIS = $p.XilinxVitis
    $env:XILINX_VIVADO = $p.XilinxVivado
    $env:PYTHONIOENCODING = 'utf-8'
}
Write-Host "Mode=$($cfg.Mode) $($cfg.ExportDir) $($cfg.RelayLoMode) DryRun=$DryRun"

switch ($Command) {
    init {
        $dir = New-BenchSession $SessionRoot $Mode $Tag (Get-BenchPath $Profile) -DryRun:$DryRun
        Write-Output "SESSION=$dir"
    }
    preflight { Invoke-Preflight }
    bias {
        if (!$Com) { $Com = $p.BiasCom }
        Assert-BenchComSafe $Com
        $null = Invoke-Tool $p.Python @("$($p.CountRoot)\ddmzm_bias_ctl.py",$SubCommand,'--port',$Com,'--baud',$p.BiasBaud)
    }
    { $_ -in 'boot','arm' } {
        $targets = if ($Target -eq 'all') { 'count','hrrp' } else { $Target.ToLowerInvariant() }
        if ($Command -eq 'boot') { Write-Host 'Manually confirm .1 SD BOOT.BIN and .2 COM23 manual bias.' }
        $opts = @{RcmcRadius=$RcmcRadius; DelayUs=$DelayUs; Samples=$Samples; StatusOnly=$StatusOnly}
        foreach ($name in $targets) {
            $argv = Get-BenchBoardArguments $p $cfg $name $Command $opts
            if ($Command -eq 'boot') { Invoke-BoardBoot $name $argv; continue }
            $out = Invoke-Tool $p.Vivado $argv "$logs\$($name)_arm_$stamp.log"
            if ($StatusOnly) {
                Write-Host "$name $(Get-BenchVioSummary $out)"
                continue
            }
            $board = $p[$name]
            Write-Host "Get-NetNeighbor $($board.Ip) -> $($board.Mac)"
            if ($DryRun) { continue }
            $ok = if ($name -eq 'count') { Test-BenchCountArmLog $out $p }
                  else { Test-BenchHrrpArmLog $out $p $Mode $DelayUs $RcmcRadius }
            if (!$ok) { throw "VIO check failed for $name" }
            $nic = Get-NetIPAddress -IPAddress $p.HostIp -AddressFamily IPv4
            $arp = Get-NetNeighbor -InterfaceIndex $nic.InterfaceIndex -IPAddress $board.Ip
            if ($arp.LinkLayerAddress -ne $board.Mac.Replace(':','-') -or $arp.State -in 'Incomplete','Unreachable') {
                throw "ARP mismatch: $name"
            }
            if ($meta -and $name -eq 'hrrp' -and $cfg.PassRcmcRadius) {
                $meta | Add-Member -NotePropertyName rcmcRadius -NotePropertyValue $RcmcRadius -Force
                Save-BenchSessionMeta $Session $meta
            }
            Write-Host "$name VIO + ARP PASS"
        }
    }
    dds {
        $ticks = [Math]::Floor($SilenceMs*400000 + 0.5)
        if ($ticks -lt 1 -or $ticks -gt 16777215) { throw 'SilenceMs out of range' }
        if (!$ModelFile) { $ModelFile = $p.DefaultModelFile }
        if ($ModelFile -ne 'unity' -and ![IO.Path]::IsPathRooted($ModelFile)) { $ModelFile = "$($p.DdsRoot)\$ModelFile" }
        Assert-FreePorts @($p.Dds.HostPort)
        Write-Host 'Pause AWG B12 trigger before DDS setup.'
        Invoke-MatlabEntry bench_config_dds @{modelFile=$ModelFile; localAddress=$p.HostIp; boardAddress=$p.Dds.Ip
            cycleMethod=$cfg.DdsCycleMethod; silenceMs=$SilenceMs; subframes=$Subframes}
    }
    dryrun {
        Assert-FreePorts $allPorts
        $dir = "$Session\dryrun_$stamp"
        Assert-BenchSessionWritable $dir
        if (!$DryRun) { [void][IO.Directory]::CreateDirectory($dir) }
        $relay.MaxFrames = $MaxFrames
        $argv = Get-BenchRelayArguments $p $cfg $dir $relay
        $out = Invoke-Tool $p.Python $argv "$dir\relay.log"
        if (!$DryRun) {
            $summary = Parse-BenchDryRunSummary $out $dir $MaxFrames
            if (!$summary.Passed) { $summary | Format-List | Out-Host; throw "Dry run failed: $dir" }
            $summary
        }
    }
    capture { Invoke-Capture }
    awg {
        $options = @{waveform=$Waveform.ToLowerInvariant(); ipAddress=$p.AwgIp}
        if ($Waveform -eq 'multiframe') {
            if (!$Epochs) { $Epochs = '0:0.2:2.0' }
            $times = @(ConvertTo-BenchEpochs $Epochs -Multi)
            if ($ScheduleOnly -and $PSBoundParameters.ContainsKey('BatchIndex')) { throw 'Use ScheduleOnly or BatchIndex' }
            if ($MaxBatchSamples -lt 1 -or $MaxBatchSamples -gt 9007199254740992 -or
                [math]::Floor($MaxBatchSamples) -ne $MaxBatchSamples) { throw 'Invalid MaxBatchSamples' }
            $capacity = [math]::Floor($MaxBatchSamples/$fullFrameSamples)
            if ($capacity -lt 1) {
                $reason = "Full frame needs $fullFrameSamples samples. Check AWG capacity and set -MaxBatchSamples explicitly."
                if (!$DryRun) { throw $reason }
                Write-Warning $reason
                $capacity = 1
            }
            $perBatch = [math]::Min([double]$FramesPerBatch,$capacity)
            if ($BatchIndex -gt [math]::Ceiling($times.Count/$perBatch)) { throw 'BatchIndex exceeds batch count' }
            $options += @{targetModel=$TargetModel.ToLowerInvariant(); frameEpochsSec=$times; scheduleOnly=[bool]$ScheduleOnly
                batchIndex=$BatchIndex; framesPerBatch=$FramesPerBatch; firstFrameId=$FirstFrameId; maxBatchSamplesAwg=$MaxBatchSamples}
        }
        Invoke-MatlabEntry bench_awg_tx $options
    }
    eval-md {
        $bounds = @(ConvertTo-BenchNumbers $TipGateBounds TipGateBounds)
        if ($bounds.Count -ne 2 -or $bounds[0] -ge $bounds[1]) { throw 'TipGateBounds must be two increasing numbers' }
        $options = @{targetIds=@(ConvertTo-BenchIds $TargetIds TargetIds); tipGateSearchBoundsM=$bounds
            tipGateRangeOffsetM=$TipGateOffset; rcmcSearchRadiusBins=$RcmcRadius; noPlots=[bool]$NoPlots}
        if ($HrrpFrameIds) { $options.hrrpFrameIds = @(ConvertTo-BenchIds $HrrpFrameIds HrrpFrameIds) }
        if ($Epochs) { $options.frameEpochsSec = @(ConvertTo-BenchEpochs $Epochs) }
        if ($Epochs -and $HrrpFrameIds -and $options.frameEpochsSec.Count -ne $options.hrrpFrameIds.Count) {
            throw 'Epochs and HrrpFrameIds must have equal lengths'
        }
        Invoke-MatlabEntry bench_eval_md_zt $options
    }
    run-preset {
        . "$PSScriptRoot\lib\BenchPreset.ps1"
        Invoke-BenchPreset $PSCommandPath
    }
    ila { Invoke-Ila }
    uxr {
        $Channels = @(($Channels -join ',').Split(',') | ForEach-Object { $_.Trim().ToUpperInvariant() })
        if (($Channels | Where-Object { $_ -notin 'CH1','CH3' } | Measure-Object).Count -or
            @($Channels | Select-Object -Unique).Count -ne $Channels.Count) { throw 'Use CH1,CH3 without duplicates' }
        if (!$AllowWithoutRelay) {
            Write-Host 'Require running managed relay'
            $running = Get-BenchManagedProcesses $Session relay | Where-Object state -eq 'running'
            if (!$running -and (!$DryRun -or [IO.Directory]::Exists($Session))) { throw 'No running relay. Use -AllowWithoutRelay for standalone capture.' }
        }
        Invoke-MatlabEntry bench_uxr_capture @{channels=$Channels; doAssess=[bool]$Assess; waveform=$Waveform; ipAddress=$p.UxrIp}
    }
    eval-single {
        if ($BinFile -and $PSBoundParameters.ContainsKey('BinIndex')) { throw 'Use BinFile or BinIndex' }
        if ($BinFile) { $BinFile = Get-BenchPath $BinFile }
        Invoke-MatlabEntry bench_eval_single_frame @{binIndex=$BinIndex; binFile=$BinFile; waveform=$Waveform
            phaseComp=$PhaseComp; noPlots=[bool]$NoPlots; rcmcRadius=$RcmcRadius
            loTrackingMode=$cfg.MatlabLoTrackingMode; cropWindowMode=$cfg.MatlabCropWindowMode; fpgaRoot=$p.FpgaRoot}
    }
}
