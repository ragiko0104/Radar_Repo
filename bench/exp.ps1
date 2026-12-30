#requires -Version 5.1
[CmdletBinding(PositionalBinding=$false)]
param(
    [Parameter(Position=0)][ValidateSet('help','init','preflight','boot','bias','arm','fft-scale','dds','dds-push','lo-eval','dryrun','rv-error','capture','ila','uxr','eval-single','eval-latency','awg','awg-cache','eval-md','run-preset','raw','replay','oeo','mirror')]
    [string]$Command = 'help',
    [Parameter(Position=1)][Alias('Action')][string]$SubCommand,
    [string]$Profile,
    [ValidateRange(0,800)][double]$StartUs = 0,
    [double]$AuxStartUs = 46.075, [double]$AuxStopUs = 46.425,
    [double]$ProbeGain = 0.25, [double]$MaxAuxGain = 1,
    [ValidateNotNullOrEmpty()][string]$CaptureManifest,
    [string]$RawRoot, [string]$TxMatlab, [ValidateRange(1,9007199254740991)][long]$Sid,
    [string]$SessionRoot, [string]$Session, [string]$Tag,
    [ValidateRange(1,1023)][int]$CpiCount, [ValidateRange(0,1200)][int]$LeadUs,
    [string]$EchoCache, [switch]$LaserConfirmed, [double]$PhaseMinPowerDb = -6,
    [ValidateSet('Robust','Legacy')][string]$ReplayFocus = 'Robust',
    [ValidateNotNullOrEmpty()][string[]]$Sessions,
    [ValidateSet('last','all','cyclic')][string]$BatchFrameSelection = 'last', [double]$TrackGateM,
    [ValidateNotNullOrEmpty()][string]$TargetsJson, [ValidateNotNullOrEmpty()][string]$TargetIndices,
    [ValidateSet('A','B')][string]$Mode, [switch]$DryRun,
    [switch]$SkipJtag, [switch]$SkipInstruments,
    [ValidateSet('all','count','hrrp')][string]$Target = 'all',
    [ValidateSet('fixg5_d2','dly_d3','6us_d1')][string]$Image,
    [ValidateNotNullOrEmpty()][string]$BiasKhz,
    [ValidateNotNullOrEmpty()][string]$RangeFftScale, [ValidateNotNullOrEmpty()][string]$RcmcFftScale,
    [ValidateNotNullOrEmpty()][string]$RcmcIfftScale, [switch]$ClearOverflow,
    [switch]$CheckIla, [switch]$FailOnOverflow, [ValidateRange(0,60000)][int]$WatchMs = 0,
    [switch]$Interactive, [ValidateRange(0,1000)][int]$GrabFrames = 0, [switch]$RunMatlabEval,
    [switch]$SkipUartCheck, [ValidateRange(0,3600)][int]$BootSettleSec = 15,
    [ValidateRange(1,3600)][int]$UartWatchSec = 65,
    [Alias('BiasCom','Port')][string]$Com,
    [ValidateRange(0,1024)][int]$RcmcRadius, [ValidateRange(0,10000)][int]$DelayUs,
    [ValidateSet(0,200000,240000)][int]$Samples, [switch]$StatusOnly,
    [string]$ModelFile, [double]$SilenceMs, [ValidateRange(1,32)][int]$Subframes,
    [ValidateSet('motion','burst','single')][string]$CycleMode,
    [ValidateRange(1,2)][int]$Channel,
    [ValidateSet(40,50,64,80,128,160)][int]$SampleRateGSa, [double]$CaptureDurationMs, [double]$TimebaseDelayMs,
    [ValidateNotNullOrEmpty()][string]$PushedTableJson, [ValidateNotNullOrEmpty()][string]$CaptureMat,
    [ValidateRange(1,2147483647)][int]$MaxFrames = 3, [double]$DtSec = 0,
    [double]$LoOffsetUs, [double]$RangeOffsetM, [switch]$UseSchedule,
    [string]$RvCsv, [string]$JsonOut, [switch]$NoRvError, [double]$RvMatchGateM = 500,
    [ValidateRange(1,2147483647)][int]$RvErrorInterval,
    [switch]$CyclicPlayback, [double]$EpochStepSec = 0.2, [switch]$CompensateRvDelay,
    [ValidateSet('off','auto','force')][string]$CyclicMode = 'off', [double]$CyclicEpochStepSec,
    [ValidateSet('best_cycle','merge_cycles')][string]$CyclicStrategy = 'best_cycle',
    [ValidateRange(1,2147483647)][int]$ExpectedCycleLength,
    [ValidateSet('viewer','udp')][string]$Receiver = 'viewer',
    [switch]$ShowGui, [switch]$NoIsarRender, [ValidateSet('dominant','none')][string]$ViewerPhaseComp = 'dominant',
    [ValidateSet('auto','opencl','cpu')][string]$ComputeBackend = 'auto',
    [ValidateRange(0,2147483647)][int]$MaxCpiFrames = 0,
    [ValidateRange(0,2147483647)][int]$MaxRvFrames = 0, [switch]$SavePng, [switch]$NoSaveBin,
    [ValidateSet('receiver','relay','awg','all')][string]$Service = 'all',
    [ValidateSet('stdout','stderr')][string]$Stream = 'stdout',
    [ValidateRange(1,2147483647)][int]$Tail = 50, [switch]$Follow,
    [ValidateRange(1,2147483647)][int]$TimeoutSec = 120, [switch]$Immediate,
    [string[]]$Channels = @('CH1','CH2'), [switch]$Assess, [switch]$AllowWithoutRelay,
    [switch]$CycleEcho, [ValidateRange(1,100)][int]$CycleFrames = 20,
    [ValidateSet('none','rv','isar','both')][string]$Process = 'none',
    [ValidateSet('zxt4','rcs10','multiframe','rv_rf')][string]$Waveform = 'zxt4', [switch]$ApplyMicroMotion,
    [switch]$Stop, [ValidateSet('arb','sequence')][string]$PlaybackMode = 'arb',
    [switch]$CyclicSequence, [ValidateRange(0,2147483647)][int]$OverlapFrames = 0,
    [double]$EpochSec = 0,
    [ValidateSet('zxt4','rcs10')][string]$TargetModel = 'zxt4',
    [ValidateNotNullOrEmpty()][string]$LibraryDir, [ValidateNotNullOrEmpty()][string]$FromCacheDir,
    [ValidateSet('spin','coneSpin','swingSpin','coneSwingSpin','perTarget')][string]$MicroMotionMode = 'coneSwingSpin',
    [switch]$CompactZeroRuns, [double]$SpinHz, [double]$PrecessionHz, [double]$PrecessionAngleDeg,
    [double]$SwingHz, [double]$SwingMinDeg, [double]$SwingMaxDeg,
    [ValidateRange(1,256)][int]$MaxThreads, [switch]$Foreground,
    [ValidateNotNullOrEmpty()][string]$Epochs, [switch]$ScheduleOnly, [switch]$Background,
    [ValidateRange(1,2147483647)][int]$BatchIndex = 1,
    [ValidateRange(1,2147483647)][int]$FramesPerBatch = 1,
    [ValidateRange(0L,4294967295L)][long]$FirstFrameId = 0,
    [double]$MaxBatchSamples = 2e9,
    [string]$TargetIds = 'auto', [string]$TipGateBounds = '-0.85,-0.36', [double]$TipGateOffset = 0,
    [ValidateSet('prior','peak')][string]$TipGateRef, [double]$TipLeverM, [switch]$UseFittedVelocity,
    [double]$AdcDelayUs, [double]$DopplerCarrierGHz, [ValidateNotNullOrEmpty()][string]$HrrpFrameIds,
    [ValidateSet('single_zxt4','single_rcs10','multiframe','selftest_count','selftest_dds','selftest_hrrp')][string]$Preset,
    [ValidateNotNullOrEmpty()][string]$CalibrationJson,
    [ValidateNotNullOrEmpty()][string]$CountSelfTestSession, [ValidateNotNullOrEmpty()][string]$DdsSelfTestSession,
    [switch]$AutoCalibrate, [switch]$SkipPrereqCheck,
    [switch]$ColdBoot, [switch]$SkipAwg, [switch]$WithIla, [switch]$WithUxr, [switch]$AutoStop, [switch]$NoEval,
    [ValidateRange(1,2147483647)][int]$WaitTimeoutSec = 180, [switch]$Yes,
    [ValidatePattern('^(last|[1-9][0-9]*)$')][string]$BinIndex = 'last',
    [string]$BinFile, [ValidateSet('auto','model_ca','variance_unit','dominant')][string]$PhaseComp = 'auto', [switch]$NoPlots
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
if (!$Profile) { $Profile = "$PSScriptRoot\profiles\amd495_default.psd1" }
foreach ($module in 'BenchCommon','BenchParsers','BenchProcess') {
    Import-Module "$PSScriptRoot\lib\$module.psm1" -DisableNameChecking -Force
}

# Read the UTF-8 help explicitly, since Windows PowerShell assumes ANSI for BOM-less scripts.
<#
@help 全局使用 .\exp.ps1 命令 [动作] [-Profile 路径] [-Session 目录] [-Mode A|B] [-DryRun]
模式 A 默认移动本振、固定窗、半径 250。模式 B 固定本振、移窗、半径 80。
-DryRun 只预演，不操作硬件或写入文件。dryrun 命令本身会收包。用 help 命令名查看示例。
@mirror 单根 100 µs LFM 的 DAC0 镜像抵消。全部离线，不收发 UDP，不操作设备。见 docs/LO_MIRROR_GUIDE.md。
.\exp.ps1 mirror simulate [-ModelFile 路径] [-TxMatlab 目录] [-SessionRoot 目录]
.\exp.ps1 mirror prepare [-AuxStartUs 46.075 -AuxStopUs 46.425 -ProbeGain 0.25 -MaxAuxGain 1]
.\exp.ps1 mirror calibrate -Session 准备目录 -CaptureManifest 五组采集.json
.\exp.ps1 mirror verify -Session 标定目录 -CaptureManifest 复测采集.json
@replay 无人机/角反双机箱回放。先读 docs/RAW_ADC_REPLAY_GUIDE.md。replay run 会更换 AWG 序列。
.\exp.ps1 replay check [-TxMatlab 目录]  离线检查 4.5 µs 扫频限制和 100 µs 驱动
.\exp.ps1 replay prepare -LibraryDir 新目录 [-EchoCache 复 HRRP 缓存目录]  重建 100 µs 波形
.\exp.ps1 replay simulate -LibraryDir 波形目录 [-SessionRoot 目录] [-ReplayFocus Robust|Legacy]  离线生成 MARK 并仿真至 ISAR，预留 8 GB
.\exp.ps1 replay lo  只用帧标记，LO 经衰减接 CH2，输出 LO 自测目录
.\exp.ps1 raw boot  复用 a4_r2 接收镜像（首次先 raw prepare）
.\exp.ps1 replay calibrate -DdsSelfTestSession 目录 -LaserConfirmed [-LeadUs 0]
.\exp.ps1 replay run -CalibrationJson 标定文件 -LibraryDir 波形目录 -LaserConfirmed [-CpiCount 18] [-LeadUs 0] [-NoEval] [-ReplayFocus Robust|Legacy]
.\exp.ps1 replay eval -Session 采集目录 [-ReplayFocus Robust|Legacy]
默认 Robust 用 1–4 段稳健对齐、整窗相位和 Hamming 窗；Legacy 复算旧版，支持 -PhaseMinPowerDb -6。
.\exp.ps1 replay stop   停 AWG 并清 .1 队列。采集过程仍用 raw status|abort|verify。
各步支持 -DryRun、-Profile 和 -SessionRoot。激光器和 COM23 由现场人工确认。
@oeo Mirror 方案 A，12–18 GHz，200 µs，PRI 1 ms。先读 docs/OEO_A.md，实机前配置外参考。AWG 只启动一次，CH3 和 CH4 同沿。
.\exp.ps1 oeo run [-StartUs 0..800] [-TxMatlab Mirror目录] [-ModelFile 路径] [-Profile 路径] [-SessionRoot 目录] [-DryRun]
先在本机单独加载 .1，在 AMD495 准备 .2。运行中输入本振绝对起点（µs），输入 capture 采 152 组或 quit 停止。
.\exp.ps1 oeo verify -Session 目录
.\exp.ps1 oeo eval -Session 目录 [-AdcDelayUs 0]
.\exp.ps1 oeo stop    清 .1 并停 AWG。接收中止用 raw abort -Sid 当轮编号。
@raw 单 LFM 连续采集。先看 docs/RAW_ADC_ISAR_EXPERIMENT_GUIDE.md。
.\exp.ps1 raw prepare [-RawRoot 目录] [-DryRun]
.\exp.ps1 raw boot|status|abort [-RawRoot 目录] [-DryRun]  （abort 需要 -Sid）
.\exp.ps1 raw run [-CpiCount 1..1023] [-LeadUs 1200] [-ColdBoot] [-Sid 正整数] [-ModelFile 标定路径] [-TxMatlab 目录] [-DryRun]
.\exp.ps1 raw stop    手动停 AWG。成功采集后 AWG 继续循环。
.\exp.ps1 raw verify -Session 会话目录
@init 创建唯一会话并更新当前指针。后续可传 -Session 或使用同一 -SessionRoot。
.\exp.ps1 init -Mode A -Tag zxt4
.\exp.ps1 init -TargetIndices "1,3,5"  或  .\exp.ps1 init -TargetsJson .\motion.json
两者互斥，默认 10 个。-TargetIndices 也接受 "1..4"。会话归档 targets_truth.json。
JSON 示例 {"targets":[{"R0_m":12000,"v_radial_mps":15,"a_radial_mps2":-1},{"R0_m":18000,"v_Mach":1,"a_g":0}]}
awg、dds-push、lo-eval、启用处理的 uxr、dryrun、rv-error、capture start、eval-single、eval-md 继承该文件，-TargetsJson 可临时覆盖。
@preflight 检查服务器接口、10GbE、仪器、串口、JTAG 和端口占用。
.\exp.ps1 preflight [-SkipJtag] [-SkipInstruments]
.\exp.ps1 preflight -Preset selftest_count [-WithIla] [-SkipAwg]
.\exp.ps1 preflight -Preset selftest_dds [-SkipAwg]
selftest_dds 默认检查 AWG 和 UXR，-SkipAwg 仅检查 UXR。
@boot 仅启动 count 和 hrrp。.1 在本机单独加载，.2 COM23 仅手动调偏。
.\exp.ps1 boot -Target all -BootSettleSec 15 -UartWatchSec 65 [-SkipUartCheck] [-Image fixg5_d2|dly_d3|6us_d1]
@bias 仅显式控制 .3 COM13。支持 start 和 stop。
.\exp.ps1 bias start
.\exp.ps1 bias -Action stop
@arm 写入网络与 VIO 参数并核对 ARP。-StatusOnly 仅查询，不要求已使能或 ARP 就绪。
-Image fixg5_d2|dly_d3|6us_d1 只覆盖 .2 镜像。dly_d3 省略 -RcmcRadius。
6us_d1 默认延时 0、偏频 50000 kHz、半径 80。-BiasKhz 接受 1 个或 16 个逗号分隔的整数（1..100000）。
.\exp.ps1 arm -Target hrrp -Image 6us_d1 -RangeFftScale 0xaaa -RcmcFftScale 0 -RcmcIfftScale 0x2aa -ClearOverflow
.\exp.ps1 arm -DelayUs 1200 -Samples 240000 -RcmcRadius 600
.\exp.ps1 arm -Target hrrp -StatusOnly
@fft-scale 在线查看或调整 .2 的三路 FFT 缩放。请选与已烧录位流一致的 -Image，默认沿用会话模式。
.\exp.ps1 fft-scale [-Interactive] [-Image fixg5_d2|dly_d3|6us_d1]
.\exp.ps1 fft-scale -Image 6us_d1 -StatusOnly [-CheckIla] [-WatchMs 250] [-FailOnOverflow]
.\exp.ps1 fft-scale -Image 6us_d1 -RangeFftScale 0xaaa -RcmcFftScale +1 -RcmcIfftScale -1 -ClearOverflow -WatchMs 250
十六进制可带 0x，纯数字为十进制。+N/-N 根据当前值增减总右移位数。清零也会清除共享触发及主机状态。
.\exp.ps1 fft-scale -GrabFrames 3 -SavePng -ComputeBackend opencl -ViewerPhaseComp dominant -RunMatlabEval
快采需释放 UDP 12001 并保持 relay 运行。-AllowWithoutRelay 可强制直收。单用 -RunMatlabEval 评估当前会话最新完整 CPI。
SSH 可先用 capture start -MaxCpiFrames 1，接收器退出后保留 relay。快采始终无头，实时窗口须在服务器远程桌面 PowerShell 用 capture start -ShowGui 启动。
.\exp.ps1 fft-scale -GrabFrames 3 -NoSaveBin -SavePng -ComputeBackend opencl
-NoSaveBin 仅用于 -GrabFrames 或向导 [G]，保留成像指标和可选 PNG。快照不存 BIN 时无法用 [M] 或 -RunMatlabEval 精评该快照。
@dds 先暂停 AWG B12 外触发，再配置 .1 标定与周期。
.\exp.ps1 dds -SilenceMs 1.2 -Subframes 32 [-ModelFile 路径]
.\exp.ps1 dds -CycleMode single -Mode B
@dds-push 独立向 .1 下发真值本振表，保存 lo_pushed_table.json。保持 B12 暂停。
可用 -BiasKhz "18000,30000,42000,54000,66000" 指定循环偏置（1..16 项，每项 1..100000 kHz）。
.\exp.ps1 dds-push [-TargetsJson 路径] [-LoOffsetUs -0.095]
@lo-eval 默认将衰减后的本振临时接入 UXR CH2（DSOZ592A），40 GSa/s，背侧 AUX 负沿 0.4 V。可用 -CaptureMat 离线重算。
采样率可选 40、50、64、80、128、160 GSa/s。更改采样率时请核对实际采样率、存储深度和采集时长。
.\exp.ps1 lo-eval [-Channel 1..2] -SampleRateGSa 40 -CaptureDurationMs 1.0 -TimebaseDelayMs 1.2 -PushedTableJson 路径 [-NoPlots]
@dryrun 接收 RV 数据并验证打包，不向 .1 或 .2 发包。
-BiasKhz 接受 1..16 个逗号分隔的整数（1..100000 kHz），按槽循环计算本振时延。
.\exp.ps1 dryrun -MaxFrames 3 -DtSec 0 -RangeOffsetM -90 -LoOffsetUs -0.095
.\exp.ps1 dryrun -TargetsJson .\motion.json -RvMatchGateM 500 -RvErrorInterval 1
.\bench\exp.ps1 dryrun -CalibrationJson .\bench\profiles\selftest_calibration.json -DryRun
.\exp.ps1 dryrun -AutoCalibrate -CountSelfTestSession count01 -DdsSelfTestSession dds01 -DryRun
-CalibrationJson 自动启用校准。countSession 和 ddsSession 至少填一项（绝对路径或 -SessionRoot 下短名），命令行目录逐项优先。
.3 修正距离，.1 只取 -commonOffsetUs。
显式 -RangeOffsetM、-LoOffsetUs 分别优先。-DryRun 也读取真实校准文件。
默认打印距速误差，-NoRvError 可关闭。
@rv-error 离线评估 RV 平均误差和链路时延。默认优先会话 CSV，其次最新 dryrun 的 CSV。
.\exp.ps1 rv-error [-RvCsv 路径] [-TargetsJson 路径] [-RvMatchGateM 500] [-JsonOut 新路径]
.\exp.ps1 rv-error -RangeOffsetM -90 -LoOffsetUs -0.095 -DryRun
真值缺省取会话或 default10。按 t=0 比较，距离和本振两种校准建议不要同时应用。
@capture 先启动接收器，随后启动中继。单帧用 -DtSec 0，多帧可改用 -UseSchedule。
start 可用 -BiasKhz "18000,30000,42000,54000,66000" 指定循环偏置（1..16 项，每项 1..100000 kHz），保存到 logs\capture_meta.json。
实采中继自动追加 --drop-stale-backlog --high-priority，验包子命令 dryrun 不追加。
.\exp.ps1 capture start -Receiver viewer -SavePng -MaxCpiFrames 10 -MaxRvFrames 0
.\exp.ps1 capture wait -WithUxr -WithIla -AutoStop
wait 默认读取本会话 logs\capture_meta.json 的帧数，可用 -MaxCpiFrames 覆盖。-WaitTimeoutSec 默认 180 秒。
满帧后依次按需采集 CH1 ISAR（-WithUxr，可加 -NoPlots）和 .2 ILA（-WithIla）。-AutoStop 在成功或失败时停止本会话所有受管进程。
方案 2 推荐一步完成全周期 RV + ISAR 留存。满帧后先用示波器归档 CH1、CH2 原码，再由 -AutoStop 停中继。
.\bench\exp.ps1 capture wait -WithUxr -CycleEcho -CycleFrames 20 -AutoStop -Session $s
-CycleEcho 须配合 -WithUxr，按单通道模式依次归档 CH1 和 CH2，关闭处理。-CycleFrames 默认 20，受 CH1 连续窗 1 s 上限约束，最多 29 帧。
.\bench\exp.ps1 capture start -CalibrationJson .\bench\profiles\selftest_calibration.json -DryRun
.\exp.ps1 capture start -ShowGui -NoSaveBin -MaxCpiFrames 0 -AutoCalibrate -CountSelfTestSession count01 -DdsSelfTestSession dds01
-ShowGui 须在服务器远程桌面内直接打开的 PowerShell 中运行。VS Code Remote-SSH 受 Windows Session 0 隔离，窗口不可见，SSH 请保留默认 --no-gui。
-ShowGui 仅限 viewer，与 -NoIsarRender 互斥。长时间观摩加 -NoSaveBin（仅限 viewer）避免约 78 MB/s（4.7 GB/min）写盘。
默认保存 BIN。-NoSaveBin 传 --no-save-bin，仍可存 PNG。capture wait 按 BIN 计数，观摩结束用 capture stop。
-CalibrationJson 自动启用校准，也可用 -AutoCalibrate 加至少一个自测目录。覆盖规则同 dryrun。
.\exp.ps1 capture start -CyclicPlayback -EpochStepSec 0.2 -MaxCpiFrames 25 -ViewerPhaseComp dominant -ComputeBackend opencl
循环模式使用固定步长，不能同时用 -UseSchedule 或 -DtSec。-MaxCpiFrames 计完整 CPI。
可选 -CompensateRvDelay 只将中继 --dt-sec 增加 0.0012 秒，默认关闭。预设评估仍用 -EpochStepSec。
viewer 专用 -ViewerPhaseComp dominant|none、-ComputeBackend auto|opencl|cpu，首项为默认值。
-NoIsarRender 关闭默认开启的实时成像，与 -SavePng 互斥。以上成像参数不可用于 udp。
可选 -TargetsJson 路径、-RvMatchGateM 500、-RvErrorInterval 帧数或 -NoRvError。
.\exp.ps1 capture start -Receiver udp
.\exp.ps1 capture status
.\exp.ps1 capture logs -Service relay -Stream stderr -Tail 50 -Follow
.\exp.ps1 capture logs -Service awg -Tail 50
.\exp.ps1 capture stop -Service receiver
.\exp.ps1 capture stop -Service all
@ila 抓取 .2 或 .3 板内时延，默认 hrrp。
.\exp.ps1 ila -Target hrrp -TimeoutSec 120 -Immediate [-Image fixg5_d2|dly_d3|6us_d1]
.\exp.ps1 ila -Target count
@eval-latency 离线汇总板内、主机及到包时延到 latency_summary.json。
.\exp.ps1 eval-latency -Session 目录
@uxr 默认依次采集 DSOZ592A CH1 ISAR 拍频、CH2 RV 中频，背侧 AUX 负沿 0.4 V。独立采集可用 -AllowWithoutRelay。
.\exp.ps1 uxr -Channels CH1,CH2 -Assess -Waveform zxt4 -Process both
.\exp.ps1 uxr -Channels CH2 -Process rv -AllowWithoutRelay
.\exp.ps1 uxr -Channels CH1 -Process isar -NoPlots
-CycleEcho 逐通道归档 CH1 连续拍频和 CH2 分段 RV 原码，不能启用 -Assess 或处理。-CycleFrames 指定采集帧数（1..100，默认 20）。
DSOZ592A (OPT 050) 每路 50 Mpts，CH1 自动选 200/100/50 MSa/s，默认 20 帧用 50 MSa/s。含 CH1 时连续窗最长 1 s。
方案 2 推荐在停中继前用 capture wait -WithUxr -CycleEcho 一次完成。若 -AutoStop 已停中继，须保持 AWG 播放并加 -AllowWithoutRelay 补采。
.\bench\exp.ps1 uxr -CycleEcho -CycleFrames 20 -AllowWithoutRelay -Session $s
@eval-single 选最新完整帧或从 1 开始编号的完整帧，可改用 -BinFile 路径。
.\exp.ps1 eval-single -BinIndex last -Waveform rcs10 -PhaseComp model_ca -NoPlots
默认从会话加载目标，-TargetsJson 路径可覆盖本次参考场景。
@awg 单帧连续播放、分批单次播放或重叠循环播放。-PlaybackMode arb|sequence，非循环分批默认 ARB、上限 2e9 点。
.\exp.ps1 awg -Stop
-Stop 中止播放并关闭 CH1/3/4，与上传参数互斥。capture stop -Service awg 只管理进程。
zxt4 / rcs10 用 -EpochSec 指定单帧 RV 起始历元（秒，非负，默认 0），循环播放同一帧。
.\exp.ps1 awg -Waveform zxt4 [-EpochSec 0.2] [-Background] [-TargetsJson 路径]
.\exp.ps1 awg -Waveform rv_rf [-ApplyMicroMotion]
.\exp.ps1 awg -Waveform rcs10 [-EpochSec 0.2] -DryRun
.\exp.ps1 awg -Waveform multiframe -TargetModel zxt4 -Epochs "0:0.2:2.0" -FirstFrameId 0 -FramesPerBatch 1 -MaxBatchSamples 2124800000 -ScheduleOnly
计划确认后用 -BatchIndex 1 替换 -ScheduleOnly，按批次递增。
.\exp.ps1 awg -Waveform multiframe -TargetModel zxt4 -Epochs "0:0.2:2.0" -CyclicSequence -FramesPerBatch 3 -OverlapFrames 1 -ScheduleOnly
循环分批支持 zxt4 和 rcs10，默认 sequence、3 帧、重叠 1 帧、上限 8000000000 点。可用 -PlaybackMode arb 连续播放单段。
实板 MARK 单批须小于 2^32 点。默认上限和 4 帧用的 8589934592 均超出该边界，普通库 3、4 帧仅供计划预览。
.\exp.ps1 awg -FromCacheDir 目录 [-EpochSec 0.2] -Session $s
.\exp.ps1 awg -FromCacheDir 目录 -CyclicSequence -BatchIndex 1 -Session $b1 [-Epochs "0:0.2:2"] [-ScheduleOnly]
普通缓存单帧用 ARB，循环默认取全库，可选子集和 -PlaybackMode sequence|arb。不可覆盖库内模型、目标或微动。
.\exp.ps1 awg -FromCacheDir 目录 -CyclicSequence -Epochs '0:0.1:1.8' -FramesPerBatch 19 -OverlapFrames 0 -MaxBatchSamples 4290000000L -Session $b1 -ScheduleOnly
紧凑库单帧自动用 Sequence，循环也只支持 Sequence。每批至少 3 帧，重叠量从 0 到每批帧数减 1，容量按共享零段和有效段核算。
@awg-cache 离线生成波形库，独立于采集会话；默认后台 BelowNormal、半数逻辑核，-Foreground 前台等待。
.\exp.ps1 awg-cache start -LibraryDir 目录 -TargetModel zxt4 -MicroMotionMode coneSwingSpin -TargetsJson .\profiles\targets_h3_varvel10.json [-Epochs "0:0.2:2"] [-MaxThreads 8]
rcs10 请另选目录。微动模式为 spin、coneSpin、swingSpin、coneSwingSpin（默认）或 perTarget。
.\exp.ps1 awg-cache start -LibraryDir 目录 -MicroMotionMode perTarget -TargetsJson .\profiles\targets_multimode10_110km.json -Epochs "0:0.1:1.7" -CompactZeroRuns
perTarget 要求每个目标在 microMotion 中指定 bodyRotationMode，不能同时使用下列六个全局微动参数。
.\exp.ps1 awg-cache start -LibraryDir 目录 -TargetIndices 5 -Epochs "0:0.1:1.8" -CompactZeroRuns -SpinHz 1 -PrecessionHz 1.5 -PrecessionAngleDeg 8 -SwingHz 2.5 -SwingMinDeg -6 -SwingMaxDeg 6
六个微动数值均可省略，默认沿用工程配置。自旋频率和进动半角非负，进动与摆动频率为正，摆动上限须大于等于下限。紧凑库复用全零段，保留双标记。
.\exp.ps1 awg-cache status -LibraryDir 目录
.\exp.ps1 awg-cache logs -LibraryDir 目录 [-Stream stderr] [-Tail 30] [-Follow]
.\exp.ps1 awg-cache stop -LibraryDir 目录
停止时保留块断点；进程退出后原样重跑 start 接续。完成标志 AWG_CACHE_DONE。
@eval-md MD_ZT 多历元评估，默认从计划匹配时间，-Epochs 可指定各 CPI 的 ISAR 时刻。
-BiasKhz 接受 1..16 个逗号分隔的整数（1..100000 kHz），优先于各输入会话 logs\capture_meta.json 的 bias_khz。
省略时各批偏置须一致，全部缺省时沿用 MD_ZT 默认值 20000,45000 kHz。
默认 -TargetIds auto 按实测目标评估。可用 -TargetsJson 路径覆盖归档真值。
-TipGateBounds "[]" 关闭距离门。-LoOffsetUs 显式传入本振偏移，默认使用帧清单。
-AdcDelayUs <us> 扣除 .2 FPGA G2 截窗零点与实板 RF/LO 到达之间的公共硬件时延（有限实数，单位 µs，MD_ZT 默认 0）。实板参考值为 0.50 µs。
-DopplerCarrierGHz <GHz> 仅用于 eval-md，指定微动识别的软件等效多普勒载频（有限正数），省略时沿用 MD_ZT 默认值。rcs10 锥尖 G6 跟踪用 12 GHz。
-PhaseComp model_ca|variance_unit|dominant、-TipGateRef prior|peak，首项为默认值。
连续多帧微动识别用 -PhaseComp model_ca -UseFittedVelocity，距离二次拟合提供加速度和速度先验。
dominant 和 variance_unit 仅供离线排障对照。
-TipLeverM 指定锥尖力臂（正数，单位 m），rcs10 用 0.874，省略时沿用配套 MD_ZT 的默认值 1.8 m。
.\exp.ps1 eval-md -CyclicMode force -CyclicEpochStepSec 0.1 -ExpectedCycleLength 19 -PhaseComp model_ca -UseFittedVelocity -AdcDelayUs 0.50 -TipGateRef peak -TipGateBounds "-0.15,0.15" -TipLeverM 0.874 -DopplerCarrierGHz 12
-TrackGateM 设置航迹关联距离门（非负，默认 500 m），单会话和多会话均可用。
.\exp.ps1 eval-md -Session .\batch01 -Epochs "0:0.2:2" -TrackGateM 1000
-Sessions 按输入顺序合并独立会话，接受绝对路径或 -SessionRoot 下的短名。-Session 可指定新的输出目录。
多批外层帧号与清单完全错开时自动按全槽 Q5 和收发时间推断偏移。稳态时延超过 70 ms 时报告 bench:FifoLag 并继续评估。
-BatchFrameSelection 默认 last，每批取 CPI 最大的完整帧，all 取各批全部完整帧。两者需指定 -Epochs、-EpochStepSec 或 -CyclicEpochStepSec（秒）。
.\exp.ps1 eval-md -Sessions "b1,b2,b3,b4,b5" -BatchFrameSelection cyclic
cyclic 按各批 awg_cyclic_batch.json 解卷，剔除回卷错配与 LO 报错帧，重叠历元去重后联合识别，无需另传步长。
没有批次计划时按批号顺序传 -ExpectedCycleLength 3 -CyclicEpochStepSec 0.2（也可用 -EpochStepSec），-OverlapFrames 默认 1。
可加 -Epochs "0:0.2:2.0" 指定完整 RV 历元计划以还原前移尾批。-CyclicStrategy 作用于各批。
.\exp.ps1 eval-md -Sessions "batch01,batch02" -BatchFrameSelection all -EpochStepSec 0.2 -TrackGateM 800 -DryRun
.\exp.ps1 eval-md -Sessions batch01,batch02,batch03 -Epochs "0,0.2,0.4"
.\exp.ps1 eval-md -CyclicMode force -CyclicEpochStepSec 0.2 -CyclicStrategy best_cycle -ExpectedCycleLength 11
-CyclicMode off|auto|force 默认 off，-CyclicStrategy best_cycle|merge_cycles 默认 best_cycle。
.\exp.ps1 eval-md -TargetIds "0..9" -PhaseComp model_ca -UseFittedVelocity -TipGateRef peak -TipGateBounds "-0.95,-0.30" -RcmcRadius 600 -NoPlots
.\exp.ps1 eval-md -TargetIds "0,3,7" -HrrpFrameIds "4..6" -Epochs "0,0.2,0.4" -DryRun
@run-preset 新建会话，预检并依次配置、采集、评估。仅 -ColdBoot 烧录，-Yes 跳过确认。
.\exp.ps1 run-preset -Preset selftest_count [-ColdBoot] [-SkipAwg] [-WithIla] -DryRun
.\exp.ps1 run-preset -Preset selftest_dds [-Channel 1..2] [-SkipAwg] -DryRun
selftest_dds 默认使用 UXR CH2，40 GSa/s，AUX 负沿 0.4 V。推表后用 zxt4 恢复 33.2 ms 帧同步。已有外部 33.2 ms 触发或已播放 zxt4 时可用 -SkipAwg 跳过 AWG 预检与下发。
.\bench\exp.ps1 run-preset -Preset selftest_hrrp -CalibrationJson .\bench\profiles\selftest_calibration.json -DryRun
.\exp.ps1 run-preset -Preset selftest_hrrp -CountSelfTestSession 目录 -DdsSelfTestSession 目录 -DryRun
前置结果缺省时须确认两项自测均已通过，可用 -SkipPrereqCheck 显式跳过。
selftest_hrrp、single_zxt4、single_rcs10、multiframe 用 -CalibrationJson 自动校准验包和采集。
也可用 -AutoCalibrate 加至少一个自测目录。命令行目录和偏移逐项优先。仅传目录不会自动改偏移。
上述预设默认 --no-gui。-ShowGui 仅限服务器远程桌面 PowerShell 中的 viewer，与 -NoIsarRender 互斥。
.\exp.ps1 run-preset -Preset single_zxt4 -Mode A -Tag uxr -WithIla -WithUxr -MaxCpiFrames 20 -DryRun
.\exp.ps1 run-preset -Preset single_rcs10 -LoOffsetUs -0.095 -RangeOffsetM -90 -SkipAwg -NoEval -DryRun
.\exp.ps1 run-preset -Preset multiframe -Epochs "0:0.2:2.0" -TargetModel zxt4 -RcmcRadius 600 -DelayUs 1200 -WaitTimeoutSec 180 -DryRun
.\exp.ps1 run-preset -Preset multiframe -CyclicPlayback -EpochStepSec 0.2 -MaxCpiFrames 25 -ExpectedCycleLength 11 -CyclicStrategy best_cycle -TargetIndices "1..4" -DryRun
循环模式由外部 AWG 回放，默认采集 25 帧，-NoEval 跳过识别。可改用 -CyclicStrategy merge_cycles。
可选 -CompensateRvDelay 补偿中继的 1.2 ms RV 延时，自动评估仍使用真实历元步长。
预设支持 -TargetsJson 或 -TargetIndices，以及 -NoRvError、-RvMatchGateM、-RvErrorInterval。
普通采集预设支持 -Receiver、-NoIsarRender、-SavePng、-ViewerPhaseComp、-ComputeBackend。预设需保存 BIN，不支持 -NoSaveBin。
#>
if ($Command -eq 'help') {
    foreach ($name in 'BiasKhz','TipLeverM','AdcDelayUs','DopplerCarrierGHz','EpochSec','Stop','PlaybackMode','CyclicSequence','OverlapFrames','CompensateRvDelay','LibraryDir','FromCacheDir','MicroMotionMode','MaxThreads','Foreground',
        'CompactZeroRuns','SpinHz','PrecessionHz','PrecessionAngleDeg','SwingHz','SwingMinDeg','SwingMaxDeg','CycleEcho','CycleFrames') {
        if ($PSBoundParameters.ContainsKey($name)) { throw "Invalid option -$name for help" }
    }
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
    if ([IO.Path]::GetExtension($File) -in '.bat','.cmd') {
        # cmd.exe also splits unquoted batch arguments on commas, semicolons and equals signs.
        $Arguments = $Arguments -replace '^([^"]*[,;=][^"]*)$', '"$1"'
    }
    # Native stderr is diagnostic output. Check the actual native exit code separately.
    $writer = $null
    $previousPreference = $ErrorActionPreference
    try {
        if ($Log) {
            $writer = [IO.StreamWriter]::new($Log,$false,[Text.UTF8Encoding]::new($false))
            $writer.AutoFlush = $true
        }
        $ErrorActionPreference = 'Continue'
        $lines = @(& $File @Arguments 2>&1 | ForEach-Object {
            $line = "$_"
            if ($writer) { $writer.WriteLine($line) }
            Write-Host $line
            $line
        })
        $rc = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previousPreference
        if ($writer) { $writer.Dispose() }
    }
    if ($rc -ne 0) { throw "$File failed (exit $rc). $Log" }
    $lines -join [Environment]::NewLine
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

# Like the help block, these strings are read as UTF-8, independent of the Windows ANSI code page.
#fft.Image 选择镜像 1) fixg5_d2  2) dly_d3  3) 6us_d1（回车默认 {0}）
#fft.Menu [S] 刷新状态 / [W] 修改缩放并清零复读 / [C] 清零溢出并复读 / [G] 快采 N 帧 HRRP-UDP 并评估 ISAR / [M] 运行 MATLAB 精细评估 / [Q] 退出
#fft.Scale {0} 当前 {1}，输入十六进制、十进制或 +1/-1，回车保留
#fft.Unchanged 三路缩放均未改变，跳过写入。
#fft.Wait 等待旧 CPI 完成（50 ms），然后清零溢出并观察 250 ms。清零也会清除共享触发及主机状态。
#fft.Legacy 旧版镜像不支持在线清零溢出。
#fft.Status 镜像 {0}，距离 FFT {1} 点，VIO 原始值 {2}。逐级右移从第 0 级开始，总右移单位为 bit。
#fft.Row {0,-14} {1,-6}  逐级 [{2}]  总右移 {3}/{4} bit
#fft.Core 逐核溢出（1 表示溢出）  G4 Lane0={0}  G4 Lane1={1}  G6 FFT={2}  G6 IFFT={3}  G9 错误锁存={4}
#fft.Unknown 无逐核溢出探针，FFT 溢出未知。ILA isar_status[48]={0} 仅表示汇总错误，无法定位 FFT 核。建议切换至 6us_d1 排查。
#fft.Raise 建议将 {0} 增加 +1，再清零复读并比较 ISAR 信噪比。
#fft.Limit {0} 已达标准右移上限，请检查输入幅度和前级增益。
#fft.Sticky G9 有锁存错误，请清零复读，并检查触发和主机状态。
#fft.Normal 当前未见 FFT 溢出。可尝试单路 -1，清零复读后比较信噪比和熵。
#fft.Relative 预演：先读取当前有效缩放，再按 {0} {1} 调整总右移位数，写入计算得到的十六进制值。
#fft.Frames 快采帧数 1..1000（默认 3）
#fft.NoSaveBin 已启用 -NoSaveBin，本次快采不保存 BIN，仍可保存 PNG。
#fft.NoBin 当前目录没有 cpi_*.bin 文件，无法精评。请在未启用 -NoSaveBin 时用 [G] 快采。
#fft.Png 保存 PNG？[Y/n]
#fft.Targets 选择 MATLAB 目标（默认 all，可输入 1 或 1,3,5）
#fft.Relay relay 未运行，.2 上位机模式队列为空会忽略触发；请保持 capture 的 relay 运行，或加 -AllowWithoutRelay 强制直收
#fft.Snapshot 快照目录
#fft.Summary 最后完整 CPI={0}  backend={1}  compute_ms={2}
function Get-FftMessages {
    $messages = @{}
    foreach ($line in [IO.File]::ReadLines($PSCommandPath,[Text.Encoding]::UTF8)) {
        if ($line -match '^#fft\.(\w+) (.+)$') { $messages[$Matches[1]] = $Matches[2] }
    }
    $messages
}

function Read-FftImage {
    param([string]$Default)
    $names = 'fixg5_d2','dly_d3','6us_d1'
    while ($true) {
        $choice = ([string](Read-Host ($ui.Image -f $Default))).Trim()
        if (!$choice) { return $Default }
        if ($choice -match '^[123]$') { return $names[[int]$choice - 1] }
        if ($choice -in $names) { return $choice }
    }
}

function Get-FftSchedule {
    param($State, [string]$Key)
    if ($Key -eq 'RangeFftScale') { return ConvertFrom-BenchFftScale $State.EffectiveRangeFftScale $cfg.RangeFftPoints }
    ConvertFrom-BenchFftScale $State.$Key 2048
}

function Show-FftStatus {
    param($State)
    Write-Host ($ui.Status -f $cfg.ImageName,$cfg.RangeFftPoints,('0x{0:x4}' -f $State.RangeFftScale))
    foreach ($name in $scaleKeys) {
        $s = Get-FftSchedule $State $name
        Write-Host ($ui.Row -f $name,$s.Hex,($s.Stages -join ','),$s.TotalShift,$s.MaxTotalShift)
    }
    if (!$State.PerCoreAvailable) {
        $bit = if ($null -eq $State.IlaStatusBit48) { '?' } else { $State.IlaStatusBit48 }
        Write-Host ($ui.Unknown -f $bit)
        return
    }
    Write-Host ($ui.Core -f $State.G4Lane0Overflow,$State.G4Lane1Overflow,$State.G6FftOverflow,$State.G6IfftOverflow,$State.G9ErrorSticky)
    $overflow = @{RangeFftScale=($State.G4Lane0Overflow -or $State.G4Lane1Overflow)
        RcmcFftScale=$State.G6FftOverflow; RcmcIfftScale=$State.G6IfftOverflow}
    foreach ($name in $scaleKeys) {
        if (!$overflow[$name]) { continue }
        $s = Get-FftSchedule $State $name
        if ($s.TotalShift -lt $s.MaxTotalShift) { Write-Host ($ui.Raise -f $name) }
        else { Write-Host ($ui.Limit -f $name) }
    }
    if ($State.G9ErrorSticky) { Write-Host $ui.Sticky }
    elseif (!$State.OverflowDetected) { Write-Host $ui.Normal }
}

function Invoke-FftTransaction {
    param([hashtable]$Writes = @{}, [switch]$Clear, [int]$WaitMs = $WatchMs, [switch]$Baseline)
    $options = $Writes.Clone()
    $options.ClearOverflow = $Clear
    $options.WatchMs = $WaitMs
    $options.CheckIla = $CheckIla -or (!$wizard -and !$cfg.SupportsPerCoreOverflow)
    $options.FailOnOverflow = $FailOnOverflow -and !$Baseline
    $argv = Get-BenchFftScaleArguments $p $cfg $options
    $log = "$logs\fft_scale_$([guid]::NewGuid().ToString('N')).log"
    if (!$DryRun) { [void][IO.Directory]::CreateDirectory($logs) }
    $failure = $null
    try { $out = Invoke-Tool $p.Vivado $argv $log }
    catch {
        # -fail_on_overflow prints the diagnostic probes before Tcl exits without PASS.
        if (!$options.FailOnOverflow -or ![IO.File]::Exists($log)) { throw }
        $failure = $_
        $out = [IO.File]::ReadAllText($log)
    }
    if ($DryRun) { return }
    $state = Parse-BenchFftScaleLog $out $cfg.ImageName
    if ($null -ne $state.RangeFftScale -and $null -ne $state.RcmcFftScale -and $null -ne $state.RcmcIfftScale) {
        Show-FftStatus $state
        if ($options.FailOnOverflow -and $state.OverflowDetected) { throw "FFT overflow detected: $log" }
    }
    if ($failure) { throw $failure }
    if (!$state.Passed) { throw "Missing HRRP_FFT_SCALE_PASS or incomplete VIO readback: $log" }
    $state
}

function Resolve-FftWrites {
    param([hashtable]$Values, $State)
    $writes = @{}
    foreach ($name in $Values.Keys) {
        $points = if ($name -eq 'RangeFftScale') { $cfg.RangeFftPoints } else { 2048 }
        $token = $Values[$name]
        if ($Command -eq 'fft-scale' -and $token -match '^[+-][1-9][0-9]*$') {
            if ($DryRun) {
                Write-Host ($ui.Relative -f $name,$token)
                $writes[$name] = "<current$token>"
                continue
            }
            $old = Get-FftSchedule $State $name
            $writes[$name] = (Resolve-BenchFftScaleInput $token $old.Value $points).Hex
        } else {
            $writes[$name] = (Resolve-BenchFftScaleInput -InputText $token -Points $points).Hex
        }
    }
    $writes
}

function Invoke-FftGrab {
    param([ValidateRange(1,1000)][int]$Frames, [bool]$Png)
    Assert-FreePorts @($p.Hrrp.HostPort)
    if (!$AllowWithoutRelay -and !$DryRun) {
        if (!$Session -or !@(Get-BenchManagedProcesses $Session relay | Where-Object state -eq 'running').Count) {
            throw $ui.Relay
        }
    }
    $parent = if ($Session) { $Session } else { $SessionRoot }
    $snap = "$parent\fft_scale_snap_$(Get-Date -Format yyyyMMdd_HHmmssfff)_$([guid]::NewGuid().ToString('N').Substring(0,8))"
    Assert-BenchArchiveSafe $snap
    if (!$DryRun) {
        [void][IO.Directory]::CreateDirectory($parent)
        $null = New-Item -ItemType Directory -Path $snap -ErrorAction Stop
    }
    $argv = @("$scripts\hrrp_realtime_isar_viewer.py",'--bind',$p.HostIp,'--port',$p.Hrrp.HostPort,
        '--peer',$p.Hrrp.Ip,'--board',$p.Hrrp.BoardId,'--output',$snap,'--no-gui','--max-frames',$Frames)
    if ($NoSaveBin) { $argv += '--no-save-bin' }
    if ($Png) { $argv += '--save-png' }
    $argv += @('--phase-comp',$ViewerPhaseComp.ToLowerInvariant(),'--compute-backend',$ComputeBackend.ToLowerInvariant())
    Write-Host "$($ui.Snapshot) $snap"
    $out = Invoke-Tool $p.Python $argv "$snap\viewer.log"
    if (!$DryRun) {
        $summary = Parse-BenchViewerIsarSummary $out
        if (!$summary) { throw "No complete ISAR CPI summary in $snap\viewer.log" }
        Write-Host ($ui.Summary -f $summary.Cpi,$summary.Backend,$summary.ComputeMs)
        Write-Host ($summary.Targets | Format-Table -AutoSize | Out-String -Width 240)
        if ($Png) {
            $files = [IO.Directory]::GetFiles($snap,'*.png')
            if (!$files.Count) { Write-Warning "No PNG found in $snap" }
            foreach ($path in $files) { Write-Host "PNG $path" }
        }
    }
    $snap
}

function Invoke-FftEval {
    param([string]$Directory, [string]$Selection = 'all')
    if (!$Directory) { throw 'Specify -Session or use -GrabFrames before MATLAB evaluation' }
    Assert-BenchArchiveSafe "$Directory\hrrp_eval"
    $params = @{plotTargetIndex=$Selection; mode=$cfg.Mode}
    if ($Session -and [IO.File]::Exists("$Session\targets_truth.json")) { $params.targetsJson = "$Session\targets_truth.json" }
    $argv = Get-BenchMatlabArguments $p $Directory hil_hrrp_udp_eval $params -DryRun:$DryRun
    if (!$DryRun) { [void][IO.Directory]::CreateDirectory($logs) }
    $null = Invoke-Tool $p.Matlab $argv "$logs\fft_matlab_$([guid]::NewGuid().ToString('N')).log"
}

function Read-FftChanges {
    param($State)
    $values = @{}
    foreach ($name in $scaleKeys) {
        $current = if ($DryRun) { '?' } else { (Get-FftSchedule $State $name).Hex }
        $entry = ([string](Read-Host ($ui.Scale -f $name,$current))).Trim()
        if ($entry) { $values[$name] = $entry }
    }
    $writes = Resolve-FftWrites $values $State
    if (!$DryRun) {
        foreach ($name in $values.Keys) {
            if ($writes[$name] -eq (Get-FftSchedule $State $name).Hex) { $writes.Remove($name) }
        }
    }
    $writes
}

function Invoke-FftMenu {
    param($State, [string]$EvalDir)
    while ($true) {
        $action = Read-Host $ui.Menu
        if ($null -eq $action -or $action -eq 'Q') { return }
        try {
            switch ($action) {
                S { $State = Invoke-FftTransaction }
                W {
                    if ($StatusOnly) { throw '-StatusOnly prevents writes' }
                    if (!$State -and !$DryRun) { $State = Invoke-FftTransaction -Baseline }
                    $writes = Read-FftChanges $State
                    if (!$writes.Count) { Write-Host $ui.Unchanged; break }
                    # A failed commit may still have changed the VIO. Never reuse a stale baseline.
                    $State = $null
                    $null = Invoke-FftTransaction -Writes $writes -WaitMs 0 -Baseline
                    if ($cfg.SupportsPerCoreOverflow) {
                        Write-Host $ui.Wait
                        if (!$DryRun) { Start-Sleep -Milliseconds 50 }
                        $State = Invoke-FftTransaction -Clear -WaitMs 250
                    } else { $State = Invoke-FftTransaction }
                }
                C {
                    if ($StatusOnly) { throw '-StatusOnly prevents writes' }
                    if (!$cfg.SupportsPerCoreOverflow) { Write-Host $ui.Legacy; break }
                    $State = Invoke-FftTransaction -Clear -WaitMs 250
                }
                G {
                    if ($NoSaveBin) { Write-Host $ui.NoSaveBin }
                    $frames = ([string](Read-Host $ui.Frames)).Trim()
                    if (!$frames) { $frames = '3' }
                    if ($frames -notmatch '^[1-9][0-9]{0,2}$|^1000$') { throw 'GrabFrames must be in 1..1000' }
                    $png = (Read-Host $ui.Png) -notin 'n','no'
                    $EvalDir = Invoke-FftGrab $frames $png
                }
                M {
                    $unsavedGrab = $NoSaveBin -and $EvalDir -ne $Session
                    if ($unsavedGrab -or (!$DryRun -and $EvalDir -and
                        !(Get-ChildItem -LiteralPath $EvalDir -Filter 'cpi_*.bin' -File | Select-Object -First 1))) {
                        throw $ui.NoBin
                    }
                    $selection = ([string](Read-Host $ui.Targets)).Trim()
                    if (!$selection) { $selection = 'all' }
                    Invoke-FftEval $EvalDir $selection
                }
            }
        } catch { Write-Warning $_.Exception.Message }
    }
}

function Invoke-FftScale {
    if ($ClearOverflow -and !$cfg.SupportsPerCoreOverflow) { throw "-ClearOverflow $($ui.Legacy)" }
    $state = $null
    $evalDir = $Session
    $relative = @($scaleInputs.Values | Where-Object { $_ -match '^[+-][1-9][0-9]*$' }).Count -gt 0
    if ($hasScaleWrite -and ($relative -or $wizard)) { $state = Invoke-FftTransaction -Baseline -WaitMs 0 }
    if ($hasScaleWrite) {
        $writes = Resolve-FftWrites $scaleInputs $state
        $state = Invoke-FftTransaction -Writes $writes -Clear:$ClearOverflow
    } elseif ($wizard -or $StatusOnly -or $CheckIla -or $WatchMs -or $FailOnOverflow -or (!$GrabFrames -and !$RunMatlabEval)) {
        $state = Invoke-FftTransaction
    }
    if ($GrabFrames) { $evalDir = Invoke-FftGrab $GrabFrames $SavePng }
    if ($RunMatlabEval) { Invoke-FftEval $evalDir }
    if ($wizard) { Invoke-FftMenu $state $evalDir }
}

function Invoke-Preflight {
    $relayPath = "$scripts\rv_hrrp_host_relay.py"
    $ports = @($p.Count.Uart,$p.BiasCom,$p.Hrrp.Uart,$p.ForbiddenBiasCom)
    $boards = @($p.Count,$p.Hrrp)
    $instruments = @($p.AwgIp,$p.UxrIp)
    $udpPorts = $allPorts
    $checks = @{
        "$scripts\hrrp_board_arm.tcl" = @('-ltx','-status_only')
        "$scripts\rv_hrrp_host_relay.py" = @('step2x10','--lo-relock-first','--rv-truth','--eval-rv-csv')
        "$scripts\hrrp_realtime_isar_viewer.py" = @('--isar-render','--phase-comp','--compute-backend')
        "$($p.RvRoot)\functions\hil\hil_stream_isar_rf.m" = @('rcs_pulse_cache')
        "$($p.MdRoot)\functions\md_zt_eval_measured_session.m" = @('loStartSecPerPulse','tipGateSearchBoundsM','cyclicMode')
    }
    # Independent chassis checks must not require the other boards or MD_ZT.
    if ($Preset -eq 'selftest_count') {
        $ports = @($p.Count.Uart,$p.BiasCom)
        $boards = @($p.Count)
        $udpPorts = @($p.Count.HostPort)
        if ($SkipAwg) { $instruments = @($p.UxrIp) }
        $checks = @{
            $relayPath = @('--rv-truth','full_detect_frames','full_detect_rate','expected_targets_per_frame',
                'proc_latency_us','skipped_frame_ids','frame_dt_ms')
            "$scripts\count_board_arm.tcl" = @('-samples','-run_enable')
        }
        if ($WithIla) {
            $checks["$scripts\count_ila_export.tcl"] = @('-device','-timeout_ms')
            $checks["$scripts\count_stage_timing.py"] = @('--json-out','COUNT_ILA_TIMING_PASS')
        }
    } elseif ($Preset -eq 'selftest_dds') {
        $ports = @()
        $boards = @()
        $udpPorts = @($p.Dds.HostPort)
        if ($SkipAwg) { $instruments = @($p.UxrIp) }
        $checks = @{$relayPath = @('--push-lo-truth','--lo-push-out','LO_PUSH_PASS','lo_quantized_delays_us')}
    } elseif ($Preset -eq 'selftest_hrrp') {
        $checks.Remove("$($p.MdRoot)\functions\md_zt_eval_measured_session.m")
        $checks[$relayPath] += @('hrrp_tx_unix_ns','lo_tx_unix_ns','lo_ack_unix_ns')
        $checks["$scripts\hrrp_ila_export.tcl"] = @('-ltx')
        $checks["$scripts\hrrp_stage_timing.py"] = @('--out')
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
    if ($ports.Count) { Write-Host "Read-only [IO.Ports.SerialPort]::GetPortNames() $ports" }
    if (!$DryRun) {
        $ip = Get-NetIPAddress -AddressFamily IPv4 -IPAddress $p.HostIp
        $nic = Get-NetAdapter -InterfaceIndex $ip.InterfaceIndex
        $net = Get-NetIPInterface -InterfaceIndex $ip.InterfaceIndex -AddressFamily IPv4
        if ($ip.AddressState -ne 'Preferred' -or $ip.PrefixLength -ne 24 -or $nic.Status -ne 'Up' -or
            $nic.TransmitLinkSpeed -lt 10000000000 -or $nic.ReceiveLinkSpeed -lt 10000000000 -or
            $net.NlMtu -lt 9000) { throw '10GbE check failed' }
        if ($ports.Count) {
            $serialIds = @([IO.Ports.SerialPort]::GetPortNames())
            foreach ($port in $ports) { if ($port -notin $serialIds) { throw "Missing $port" } }
        }
    }
    Assert-FreePorts $udpPorts
    if (!$SkipInstruments) {
        foreach ($ip in $instruments) {
            Write-Host "Test-Connection $ip"
            if (!$DryRun -and !(Test-Connection -ComputerName $ip -Count 1 -Quiet)) { throw "Ping failed: $ip" }
        }
    }
    if (!$SkipJtag -and $boards.Count) {
        $out = Invoke-Tool $p.Xsct @('-eval','connect; puts [jtag targets]; exit')
        foreach ($board in $boards) {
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
            $null = $worker.Handle  # Keep the exit code available after the UART reader exits.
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

function Invoke-RvError {
    $csv = "$Session\rv_frames.csv"
    if ($RvCsv) { $csv = Get-BenchPath $RvCsv }
    elseif (![IO.File]::Exists($csv) -and [IO.Directory]::Exists($Session)) {
        $latest = Get-ChildItem -LiteralPath $Session -Directory -Filter 'dryrun_*' |
            ForEach-Object { Get-Item -LiteralPath "$($_.FullName)\rv_frames.csv" -ErrorAction SilentlyContinue } |
            Sort-Object LastWriteTimeUtc,FullName -Descending | Select-Object -First 1
        if ($latest) { $csv = $latest.FullName }
    }
    if (!$DryRun -and ![IO.File]::Exists($csv)) { throw "Missing RvCsv: $csv" }
    $output = [IO.Path]::Combine([IO.Path]::GetDirectoryName($csv),'rv_error_summary.json')
    if ($JsonOut) { $output = Get-BenchPath $JsonOut }
    elseif ([IO.File]::Exists($output)) { $output = "$Session\logs\rv_error_summary_$stamp.json" }
    Assert-BenchArchiveSafe $output
    if ([IO.File]::Exists($output)) { throw "JsonOut already exists: $output" }
    $truth = if ($TargetsJson) { $TargetsJson } else { 'default10' }
    $argv = @("$scripts\rv_hrrp_host_relay.py",'--eval-rv-csv',$csv,'--rv-truth',$truth,
        '--rv-match-gate-m',"$RvMatchGateM",'--range-offset-m',"$RangeOffsetM",
        '--lo-offset-us',"$LoOffsetUs",'--json-out',$output)
    $null = Invoke-Tool $p.Python $argv "$logs\rv_error_$stamp.log"
}

function Start-Capture {
    if ($UseSchedule -and $dtSpecified) { throw 'UseSchedule conflicts with DtSec' }
    if ($UseSchedule -and (!$DryRun -or [IO.Directory]::Exists($Session)) -and
        ![IO.File]::Exists("$Session\epoch_schedule.json")) { throw 'Missing epoch_schedule.json' }
    Assert-BenchSessionWritable $Session
    if (!$NoRvError -and [IO.File]::Exists("$Session\rv_error_summary.json")) {
        throw 'Existing capture summary: rv_error_summary.json'
    }
    Assert-FreePorts $allPorts
    $file = if ($Receiver -eq 'viewer') { 'hrrp_realtime_isar_viewer.py' } else { 'hrrp_udp_receive.py' }
    $rx = @("$scripts\$file",'--bind',$p.HostIp,'--port',$p.Hrrp.HostPort,
            '--peer',$p.Hrrp.Ip,'--board',$p.Hrrp.BoardId,'--output',$Session)
    if ($Receiver -eq 'viewer' -and !$ShowGui) { $rx += '--no-gui' }
    if ($NoSaveBin) { $rx += '--no-save-bin' }
    if ($SavePng) { $rx += '--save-png' }
    if ($MaxCpiFrames) { $rx += @('--max-frames',$MaxCpiFrames) }
    if ($Receiver -eq 'viewer') {
        if ($NoIsarRender) { $rx += '--no-isar-render' }
        $rx += @('--phase-comp',$ViewerPhaseComp.ToLowerInvariant(),'--compute-backend',$ComputeBackend.ToLowerInvariant())
    }
    $tx = Get-BenchRelayArguments $p $cfg $Session $relay
    $tx += $relayBiasArgs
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
        if (!$DryRun) {
            $captureMeta = [ordered]@{
                max_cpi_frames=$MaxCpiFrames; receiver=$Receiver; mode=$cfg.Mode; started_at=[datetime]::UtcNow.ToString('o')
            }
            if ($BiasKhz) { $captureMeta.bias_khz = $BiasKhz }
            Write-BenchText "$logs\capture_meta.json" (ConvertTo-Json -InputObject $captureMeta)
        }
    } catch {
        foreach ($name in $started) { Stop-BenchManagedProcess $Session $name }
        throw
    }
}

function Resolve-CaptureFrameTarget {
    if ($MaxCpiFrames -gt 0) { return $MaxCpiFrames }
    $path = "$logs\capture_meta.json"
    $hint = 'Specify a positive integer for -MaxCpiFrames on capture start or pass -MaxCpiFrames explicitly to capture wait.'
    if (![IO.File]::Exists($path)) {
        if ($DryRun) { return 'max_cpi_frames from capture_meta.json' }
        throw "Missing $path. $hint"
    }
    try {
        $captureMeta = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
        $frames = $captureMeta.max_cpi_frames
    } catch {
        throw "Cannot read max_cpi_frames from $path. $hint"
    }
    if (($frames -isnot [int] -and $frames -isnot [long]) -or $frames -lt 0 -or
        $frames -gt [int]::MaxValue -or (!$DryRun -and $frames -eq 0)) {
        throw "Invalid max_cpi_frames in $path. $hint"
    }
    return [int]$frames
}

function Wait-CompleteCpi {
    param([int]$TargetCpi)
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $previous = $null
    while ($true) {
        # Sample the viewer first so an exit after the last write cannot race an older CPI count.
        $active = @(Get-BenchManagedProcesses $Session | Where-Object state -eq 'running' |
            Select-Object -ExpandProperty service)
        $stats = Get-BenchCaptureStats $Session
        if (!$previous -or $stats.complete_cpi -ne $previous.complete_cpi -or $stats.lo_error -ne $previous.lo_error) {
            Write-Host "WAIT complete_cpi=$($stats.complete_cpi)/$TargetCpi lo_error=$($stats.lo_error)"
            $previous = $stats
        }
        if ($stats.lo_error -gt 0) { throw 'LO error during capture' }
        if ($active -notcontains 'relay') { throw "Relay exited during capture. Check $logs" }
        if ($stats.complete_cpi -ge $TargetCpi) { return }
        if ($active -notcontains 'receiver') { throw "Receiver exited before completion. Check $logs" }
        $remainingMs = 1000L * $WaitTimeoutSec - $timer.ElapsedMilliseconds
        if ($remainingMs -le 0) {
            throw "Timed out waiting for complete_cpi >= $TargetCpi (got $($stats.complete_cpi))"
        }
        Start-Sleep -Milliseconds ([Math]::Min(1000L,$remainingMs))
    }
}

function Wait-Capture {
    try {
        $targetCpi = Resolve-CaptureFrameTarget
        if ($WithUxr -and $TargetsJson) { $null = Resolve-BenchTargetsConfig -TargetsJson $TargetsJson }
        if ($DryRun) {
            Write-Host "WAIT complete_cpi >= $targetCpi timeout=$WaitTimeoutSec s"
        } else {
            Wait-CompleteCpi $targetCpi
        }
        if ($WithUxr) {
            if ($CycleEcho) {
                Invoke-UxrCapture -Channels @('CH1','CH2') -Process none -NoPlots ([bool]$NoPlots)
            } else {
                Invoke-UxrCapture -Channels @('CH1') -Process isar -NoPlots ([bool]$NoPlots)
            }
        }
        if ($WithIla) {
            if ($WithUxr -and !$DryRun -and !(Get-BenchManagedProcesses $Session relay | Where-Object state -eq 'running')) {
                throw "Relay exited before ILA. Check $logs"
            }
            Invoke-IlaCapture -Target hrrp
        }
    } finally {
        if ($AutoStop) {
            if ($DryRun) { Write-Host "Stop-BenchManagedProcess $Session all" }
            else { Stop-BenchManagedProcess $Session all }
        }
    }
}

function Invoke-Capture {
    switch ($SubCommand) {
        start { Start-Capture }
        wait { Wait-Capture }
        status {
            Write-Host "Get-BenchManagedProcesses, Get-BenchCaptureStats $Session (logs: $logs)"
            if (!$DryRun -or [IO.Directory]::Exists($Session)) {
                Get-BenchManagedProcesses $Session | Format-List
                Get-BenchCaptureStats $Session | Format-List
                $summary = "$Session\rv_error_summary.json"
                if ([IO.File]::Exists($summary)) {
                    try {
                        $errors = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($summary))
                        $errors | Format-List frame_count,matched_count,mean_range_err_m,mean_vel_err_mps,equiv_delay_err_us
                    } catch { Write-Warning "Cannot read $summary" }
                }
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

function Invoke-UxrCapture {
    param([string[]]$Channels, [string]$Process, [bool]$NoPlots)
    $options = $dsoOptions + @{channels=$Channels; doAssess=[bool]$Assess; waveform=$Waveform
        processMode=$Process.ToLowerInvariant(); noPlots=$NoPlots}
    if ($CycleEcho) {
        $options.cycleEcho = $true
        $options.cycleFrames = $CycleFrames
    }
    Invoke-MatlabEntry bench_uxr_capture $options
}

function Invoke-IlaCapture {
    param([string]$Target)
    $board = $Target.ToLowerInvariant()
    Assert-BenchArchiveSafe "$Session\ila"
    $base = "$Session\ila\ila_$stamp"
    if ($board -eq 'count') { $base = "$Session\ila\count_ila_$stamp" }
    $opts = @{Csv="$base.csv"; TimeoutSec=$TimeoutSec; Immediate=$Immediate}
    $argv = Get-BenchBoardArguments $p $cfg $board ila $opts
    $csv = "$($base)_timing.csv"
    if (!$DryRun) { [void][IO.Directory]::CreateDirectory("$Session\ila") }
    $logName = if ($board -eq 'count' -and $Image) { "count_ila_$stamp.log" } else { "ila_$stamp.log" }
    $null = Invoke-Tool $p.Vivado $argv "$logs\$logName"
    if ($board -eq 'count') {
        $json = "$Session\ila\count_ila_timing.json"
        if ([IO.File]::Exists($json)) { $json = "$($base)_timing.json" }
        $clock = ([double]$p.Count.IlaClockMHz).ToString('0.0###',[cultureinfo]::InvariantCulture)
        $out = Invoke-Tool $p.Python @("$scripts\count_stage_timing.py",$opts.Csv,
            '--clock-mhz',$clock,'--out',$csv,'--json-out',$json) "$logs\count_timing_$stamp.log"
        if ($DryRun) { return }
        if ($out -cnotmatch '\bCOUNT_ILA_TIMING_PASS\b' -or ![IO.File]::Exists($csv) -or
            ![IO.File]::Exists($json)) { throw "Incomplete count ILA timing: $json" }
        $timing = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($json))
        if ($timing.samples -lt 1) { throw "No valid count ILA samples: $json" }
        return
    }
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

function Invoke-DdsPush {
    $path = "$Session\lo_pushed_table.json"
    if ([IO.File]::Exists($path)) { throw "Existing LO table: $path. Use a new session." }
    Assert-FreePorts @($p.Dds.HostPort)
    $argv = Get-BenchLoPushArguments $p $cfg $Session $TargetsJson $LoOffsetUs
    $argv += $relayBiasArgs
    $out = Invoke-Tool $p.Python $argv "$logs\dds_push_$stamp.log"
    if ($DryRun) { return }
    if ($out -cnotmatch '\bLO_PUSH_PASS\b') { throw "Missing LO_PUSH_PASS. Check $logs" }
    $table = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
    $count = if ($TargetsJson) { $truthConfig.targets.Count } else { 10 }
    if ($table.lo_result -ne 0 -or $table.lo_mode -ne $cfg.RelayLoMode -or
        $table.lo_active_targets -ne $count -or @($table.lo_quantized_delays_us).Count -lt $count) {
        throw "LO push readback mismatch: $path"
    }
}

function Invoke-LoEval {
    $options = $dsoOptions + @{channel=$Channel; sampleRateHz=$SampleRateGSa*1e9; captureDurationSec=$CaptureDurationMs/1000
                 timebasePositionSec=$TimebaseDelayMs/1000; noPlots=[bool]$NoPlots}
    if ($PushedTableJson) { $options.pushedTableJson = Get-BenchPath $PushedTableJson }
    if ($CaptureMat) { $options.captureMatPath = Get-BenchPath $CaptureMat }
    Invoke-MatlabEntry bench_lo_eval $options
}

function Invoke-LatencyEval {
    $path = "$Session\latency_summary.json"
    Write-Host "Get-BenchLatencySummary $Session -> $path"
    if ($DryRun) { return }
    Assert-BenchArchiveSafe $path
    $summary = Get-BenchLatencySummary -Session $Session
    Write-BenchText $path (ConvertTo-Json -InputObject $summary -Depth 20)
    $summary
}

function Invoke-MatlabEntry {
    param([string]$Entry,[hashtable]$Options)
    $Options.mode = $cfg.Mode
    $Options.sessionDir = $Session
    if ($TargetsJson -and $Entry -in 'bench_awg_tx','bench_eval_single_frame','bench_eval_md_zt','bench_uxr_capture','bench_lo_eval') {
        $Options.targetsJson = $TargetsJson
    }
    $argv = Get-BenchMatlabArguments $p $Session $Entry $Options -DryRun:$DryRun
    if ($Background) {
        $argv = @('-wait') + $argv
        Write-Host "Start-Process awg $($p.Matlab) $(Join-BenchArguments $argv)"
        if (!$DryRun) { Start-BenchManagedProcess $Session awg $p.Matlab $argv | Format-List }
        return
    }
    $out = Invoke-Tool $p.Matlab $argv "$logs\$($Entry)_$stamp.log"
    if (!$DryRun -and $Entry -eq 'bench_lo_eval' -and $out -cnotmatch '\bLO_EVAL_PASS\b') {
        throw "LO evaluation failed. Check $Session\lo_eval_*.json"
    }
}

function Resolve-SelfTestSession {
    param([string]$Path)
    $Path = $Path.Trim()
    if (!$Path) { throw 'Empty self-test session path' }
    if (![IO.Path]::IsPathRooted($Path)) { $Path = [IO.Path]::Combine($SessionRoot,$Path) }
    Resolve-BenchSession $Path $SessionRoot -DryRun:($DryRun -and !$AutoCalibrate)
}

$Command = $Command.ToLowerInvariant()
$SubCommand = $SubCommand.ToLowerInvariant()
if ($Command -eq 'mirror') {
    . "$PSScriptRoot\lib\BenchRaw.ps1"
    . "$PSScriptRoot\lib\BenchMirror.ps1"
    $priorJava = $env:MATLAB_JAVA
    try { Invoke-MirrorExperiment $PSBoundParameters }
    finally { $env:MATLAB_JAVA = $priorJava }
    return
}
foreach ($key in 'AuxStartUs','AuxStopUs','ProbeGain','MaxAuxGain','CaptureManifest') {
    if ($PSBoundParameters.ContainsKey($key)) { throw "-$key requires mirror" }
}
if ($Command -eq 'oeo') {
    . "$PSScriptRoot\lib\BenchRaw.ps1"
    . "$PSScriptRoot\lib\BenchOeo.ps1"
    $priorJava = $env:MATLAB_JAVA
    try { Invoke-OeoExperiment $PSBoundParameters }
    finally { $env:MATLAB_JAVA = $priorJava }
    return
}
if ($PSBoundParameters.ContainsKey('StartUs')) { throw '-StartUs requires oeo run' }
if ($Command -eq 'replay') {
    . "$PSScriptRoot\lib\BenchRaw.ps1"
    . "$PSScriptRoot\lib\BenchReplay.ps1"
    $priorJava = $env:MATLAB_JAVA
    try { Invoke-ReplayExperiment $PSBoundParameters $PSCommandPath }
    finally { $env:MATLAB_JAVA = $priorJava }
    return
}
foreach ($key in 'EchoCache','LaserConfirmed','PhaseMinPowerDb','ReplayFocus') {
    if ($PSBoundParameters.ContainsKey($key)) { throw "-$key is for replay only" }
}
if ($Command -eq 'raw') {
    . "$PSScriptRoot\lib\BenchRaw.ps1"
    $priorJava = $env:MATLAB_JAVA
    try { Invoke-RawExperiment $PSBoundParameters }
    finally { $env:MATLAB_JAVA = $priorJava }
    return
}
if ($PSBoundParameters.ContainsKey('CpiCount') -or $PSBoundParameters.ContainsKey('LeadUs')) { throw 'CPI timing is for raw run and replay only' }
if ($Command -eq 'capture') {
    if ($SubCommand -notin 'start','wait','stop','status','logs') { throw 'Use capture start|wait|stop|status|logs' }
} elseif ($Command -eq 'awg-cache') {
    if ($SubCommand -notin 'start','status','stop','logs') { throw 'Use awg-cache start|status|stop|logs' }
    if (!$LibraryDir) { throw 'awg-cache requires -LibraryDir' }
} elseif ($Command -eq 'bias') {
    if ($SubCommand -notin 'start','stop') { throw 'Use bias start|stop' }
} elseif ($SubCommand) { throw "Unexpected action: $SubCommand" }

# Reject misplaced options so a typo cannot silently change a hardware command.
$rvOptions = 'TargetsJson LoOffsetUs RangeOffsetM RvMatchGateM'
$calibrationOptions = 'AutoCalibrate CalibrationJson CountSelfTestSession DdsSelfTestSession'
$liveOptions = "$rvOptions $calibrationOptions NoRvError RvErrorInterval"
$receiverOptions = 'Receiver SavePng ShowGui NoIsarRender ViewerPhaseComp ComputeBackend'
$scaleKeys = 'RangeFftScale','RcmcFftScale','RcmcIfftScale'
$scaleOptions = "Image StatusOnly $($scaleKeys -join ' ') ClearOverflow"
$allowed = @{
    init='Tag TargetsJson TargetIndices'; preflight='SkipJtag SkipInstruments Preset'; boot='Target Image SkipUartCheck BootSettleSec UartWatchSec'
    bias='Com'; arm="Target RcmcRadius DelayUs Samples BiasKhz $scaleOptions"; dds='ModelFile SilenceMs Subframes CycleMode'
    'fft-scale'="$scaleOptions CheckIla WatchMs FailOnOverflow Interactive GrabFrames NoSaveBin SavePng ViewerPhaseComp ComputeBackend AllowWithoutRelay RunMatlabEval"
    'dds-push'='TargetsJson LoOffsetUs BiasKhz'
    'lo-eval'='TargetsJson Channel SampleRateGSa CaptureDurationMs TimebaseDelayMs PushedTableJson CaptureMat NoPlots'
    'eval-latency'=''
    dryrun="MaxFrames DtSec BiasKhz $liveOptions"
    'rv-error'="RvCsv JsonOut $rvOptions"
    'capture start'="$receiverOptions NoSaveBin $liveOptions DtSec BiasKhz UseSchedule MaxCpiFrames MaxRvFrames CyclicPlayback EpochStepSec"
    'capture wait'='MaxCpiFrames WaitTimeoutSec WithUxr WithIla AutoStop NoPlots CycleEcho CycleFrames'
    'capture status'=''; 'capture logs'='Service Stream Tail Follow'; 'capture stop'='Service'
    ila='Target Image TimeoutSec Immediate'; uxr='Channels Assess Waveform AllowWithoutRelay Process TargetsJson NoPlots CycleEcho CycleFrames'
    'eval-single'='BinIndex BinFile Waveform RcmcRadius PhaseComp NoPlots TargetsJson'
    awg='Waveform Background TargetsJson PlaybackMode'
    'awg-cache start'='LibraryDir TargetModel MicroMotionMode TargetsJson TargetIndices Epochs MaxThreads Foreground CompactZeroRuns SpinHz PrecessionHz PrecessionAngleDeg SwingHz SwingMinDeg SwingMaxDeg'
    'awg-cache status'='LibraryDir'; 'awg-cache stop'='LibraryDir'; 'awg-cache logs'='LibraryDir Tail Follow Stream'
    'eval-md'='Sessions BatchFrameSelection TrackGateM EpochStepSec TargetIds TipGateBounds TipGateOffset PhaseComp TipGateRef TipLeverM UseFittedVelocity HrrpFrameIds Epochs RcmcRadius LoOffsetUs BiasKhz AdcDelayUs DopplerCarrierGHz NoPlots TargetsJson CyclicMode CyclicEpochStepSec CyclicStrategy ExpectedCycleLength'
    'run-preset'="Preset Tag ColdBoot SkipAwg NoEval RcmcRadius DelayUs WaitTimeoutSec Yes TargetIndices $receiverOptions $liveOptions"
}
$supportsEpochSec = $Command -eq 'awg' -and $Waveform -in 'zxt4','rcs10'
if ($supportsEpochSec) { $allowed.awg += ' EpochSec' }
if ($Command -eq 'awg' -and $Waveform -eq 'multiframe') {
    $allowed.awg += ' TargetModel Epochs ScheduleOnly BatchIndex FramesPerBatch FirstFrameId MaxBatchSamples CyclicSequence'
    if ($CyclicSequence) { $allowed.awg += ' OverlapFrames' }
} elseif ($Waveform -eq 'multiframe') { throw 'Use -Waveform multiframe only with awg' }
if ($Waveform -eq 'rv_rf') {
    if ($Command -notin 'awg','uxr') { throw 'Use -Waveform rv_rf only with awg or uxr' }
    $allowed.awg += ' ApplyMicroMotion'
}
if ($FromCacheDir -and $Command -eq 'awg') {
    $allowed.awg = 'FromCacheDir Background CyclicSequence'
    if ($CyclicSequence) {
        $allowed.awg += ' Epochs ScheduleOnly BatchIndex FramesPerBatch OverlapFrames MaxBatchSamples PlaybackMode'
        $Waveform = 'multiframe'
        $supportsEpochSec = $false
    } else { $allowed.awg += ' EpochSec' }
}
if ($Stop) { $allowed.awg = 'Stop' }
if ($CyclicPlayback) { $allowed['capture start'] += ' CompensateRvDelay' }
if ($BatchFrameSelection -eq 'cyclic') { $allowed['eval-md'] += ' OverlapFrames' }
if ($Command -eq 'ila') {
    if (!$PSBoundParameters.ContainsKey('Target')) { $Target = 'hrrp' }
    if ($Target -eq 'all' -and !$Image) { throw 'Use ila -Target count or hrrp' }
}
if ($Command -eq 'preflight' -and $Preset) {
    if ($Preset -notlike 'selftest_*') { throw 'preflight -Preset requires a selftest preset' }
    if ($Preset -eq 'selftest_count') { $allowed.preflight += ' WithIla SkipAwg' }
    if ($Preset -eq 'selftest_dds') { $allowed.preflight += ' SkipAwg' }
}
if ($Command -eq 'run-preset') {
    if (!$Preset) { throw 'Specify -Preset. See help run-preset' }
    $Preset = $Preset.ToLowerInvariant()
    if ($Preset -like 'selftest_*') {
        $allowed['run-preset'] = 'Preset Tag Yes TargetsJson TargetIndices NoPlots'
        switch ($Preset) {
            selftest_count { $allowed['run-preset'] += ' ColdBoot WithIla SkipAwg RvMatchGateM' }
            selftest_dds { $allowed['run-preset'] += ' LoOffsetUs Channel SampleRateGSa CaptureDurationMs TimebaseDelayMs SkipAwg' }
            selftest_hrrp {
                $allowed['run-preset'] += " ColdBoot RcmcRadius DelayUs WaitTimeoutSec MaxCpiFrames $calibrationOptions SkipPrereqCheck LoOffsetUs RangeOffsetM RvMatchGateM ShowGui"
                if (!$PSBoundParameters.ContainsKey('MaxCpiFrames')) { $MaxCpiFrames = 20 }
            }
        }
    } elseif ($Preset -eq 'multiframe') {
        $allowed['run-preset'] += ' CyclicPlayback'
        if ($CyclicPlayback) {
            $allowed['run-preset'] += ' MaxCpiFrames EpochStepSec ExpectedCycleLength CyclicStrategy CompensateRvDelay'
            if (!$PSBoundParameters.ContainsKey('MaxCpiFrames')) { $MaxCpiFrames = 25 }
        } else { $allowed['run-preset'] += ' Epochs TargetModel' }
    }
    else {
        $allowed['run-preset'] += ' MaxCpiFrames WithIla WithUxr'
        if (!$PSBoundParameters.ContainsKey('MaxCpiFrames')) { $MaxCpiFrames = 20 }
    }
    if (($Preset -notin 'multiframe','selftest_count','selftest_dds' -or $CyclicPlayback) -and !$MaxCpiFrames) {
        throw 'MaxCpiFrames must be positive for a preset'
    }
}
$key = if ($Command -in 'capture','awg-cache') { "$Command $SubCommand" } else { $Command }
$valid = ('Command SubCommand Profile SessionRoot Session Mode DryRun Verbose Debug ErrorAction ' + $allowed[$key]) -split ' '
if ($Command -eq 'awg-cache') { $valid = $valid | Where-Object { $_ -notin 'Session','Mode' } }
foreach ($option in $PSBoundParameters.Keys) {
    if ($option -notin $valid) { throw "Invalid option -$option for $key" }
}
if ($CycleEcho -and $key -eq 'capture wait' -and !$WithUxr) {
    throw 'capture wait -CycleEcho requires -WithUxr'
}
if ($CycleEcho -and ($Assess -or $Process -ne 'none')) {
    throw '-CycleEcho archives raw data only. Omit -Assess and use -Process none.'
}
# PhaseComp is shared with eval-single, where auto remains the default.
if ($PSBoundParameters.ContainsKey('PhaseComp')) {
    if ($key -eq 'eval-md' -and $PhaseComp -eq 'auto') { throw 'eval-md -PhaseComp requires model_ca, variance_unit or dominant' }
    if ($key -eq 'eval-single' -and $PhaseComp -notin 'auto','model_ca') { throw 'eval-single -PhaseComp requires auto or model_ca' }
}
if ($Image -and $Target -eq 'count') { throw '-Image is only valid for hrrp (-Target hrrp or all)' }
$scaleInputs = @{}
foreach ($keyName in $scaleKeys) {
    if ($PSBoundParameters.ContainsKey($keyName)) { $scaleInputs[$keyName] = $PSBoundParameters[$keyName].Trim() }
}
$hasScaleWrite = $scaleInputs.Count -gt 0 -or $ClearOverflow
if ($Command -eq 'fft-scale') {
    $wizard = $Interactive -or (!$DryRun -and !$StatusOnly -and !$hasScaleWrite -and
        !$PSBoundParameters.ContainsKey('GrabFrames') -and !$RunMatlabEval)
    if ($NoSaveBin -and !$GrabFrames -and !$wizard) { throw 'NoSaveBin requires -GrabFrames 1..1000 or interactive mode' }
    if ($NoSaveBin -and $GrabFrames -and $RunMatlabEval) { throw 'NoSaveBin conflicts with -RunMatlabEval: MATLAB requires .bin files' }
}
if ($StatusOnly -and ($hasScaleWrite -or $BiasKhz)) { throw '-StatusOnly conflicts with scale writes, -ClearOverflow or -BiasKhz' }
if ($Target -eq 'count' -and ($hasScaleWrite -or $BiasKhz)) { throw 'FFT scales, -ClearOverflow and -BiasKhz require hrrp' }
$relayBiasArgs = @()
if ($BiasKhz) {
    $biasItems = $BiasKhz.Split(',')
    if ($Command -eq 'arm' -and $biasItems.Count -notin 1,16) { throw '-BiasKhz requires one value or 16 comma-separated integers' }
    if ($biasItems.Count -gt 16) { throw '-BiasKhz requires 1..16 comma-separated integers' }
    $biasValues = @(foreach ($item in $biasItems) {
        $khz = 0
        if ($item.Trim() -notmatch '^[0-9]+$' -or ![int]::TryParse($item,[ref]$khz) -or $khz -lt 1 -or $khz -gt 100000) {
            throw '-BiasKhz requires integers in 1..100000'
        }
        $khz
    })
    $BiasKhz = $biasValues -join ','
    $relayBiasArgs = @('--bias-khz',$BiasKhz)
}
if ($CalibrationJson) {
    $calibrationConfig = Read-BenchCalibrationConfig (Get-BenchPath $CalibrationJson)
    $AutoCalibrate = $true
    if (!$PSBoundParameters.ContainsKey('CountSelfTestSession') -and $calibrationConfig.countSession) {
        $CountSelfTestSession = $calibrationConfig.countSession
    }
    if (!$PSBoundParameters.ContainsKey('DdsSelfTestSession') -and $calibrationConfig.ddsSession) {
        $DdsSelfTestSession = $calibrationConfig.ddsSession
    }
}
if ($AutoCalibrate -and !$CountSelfTestSession -and !$DdsSelfTestSession) {
    throw '-AutoCalibrate requires -CalibrationJson, -CountSelfTestSession or -DdsSelfTestSession'
}
if ($NoSaveBin -and $Receiver -ne 'viewer') { throw 'NoSaveBin requires -Receiver viewer' }
if ($ShowGui -and $Receiver -ne 'viewer') { throw 'ShowGui requires -Receiver viewer' }
if ($ShowGui -and $NoIsarRender) { throw 'ShowGui conflicts with NoIsarRender' }
if ($TargetsJson -and $TargetIndices) { throw 'TargetsJson conflicts with TargetIndices' }
if ($Command -eq 'awg-cache') {
    if ($MicroMotionMode -eq 'perTarget') {
        if (!$TargetsJson) { throw 'perTarget requires -TargetsJson with microMotion.bodyRotationMode for each target' }
        foreach ($name in 'SpinHz','PrecessionHz','PrecessionAngleDeg','SwingHz','SwingMinDeg','SwingMaxDeg') {
            if ($PSBoundParameters.ContainsKey($name)) { throw "perTarget conflicts with -$name" }
        }
    }
    . "$PSScriptRoot\lib\BenchAwgCache.ps1"
    Invoke-AwgCache -BuildOptions $PSBoundParameters
    return
}
if ($NoIsarRender -and $SavePng) { throw 'NoIsarRender conflicts with SavePng' }
if ($Receiver -eq 'udp' -and ($NoIsarRender -or $SavePng -or $PSBoundParameters.ContainsKey('ViewerPhaseComp') -or
    $PSBoundParameters.ContainsKey('ComputeBackend') -or ($key -eq 'capture start' -and $MaxCpiFrames))) {
    throw 'NoIsarRender, SavePng, ViewerPhaseComp, ComputeBackend and capture MaxCpiFrames require -Receiver viewer'
}
if ($CyclicPlayback -and ($UseSchedule -or $PSBoundParameters.ContainsKey('DtSec'))) {
    throw 'CyclicPlayback conflicts with UseSchedule or DtSec'
}
$mergeMd = $Command -eq 'eval-md' -and $PSBoundParameters.ContainsKey('Sessions')
if (!$mergeMd -and $PSBoundParameters.ContainsKey('BatchFrameSelection')) { throw 'BatchFrameSelection requires -Sessions' }
if (!$CyclicPlayback -and !$mergeMd -and $PSBoundParameters.ContainsKey('EpochStepSec')) {
    throw 'EpochStepSec requires CyclicPlayback or eval-md -Sessions'
}
if ([double]::IsNaN($TrackGateM) -or [double]::IsInfinity($TrackGateM) -or $TrackGateM -lt 0) {
    throw 'TrackGateM must be finite and nonnegative'
}
if ($PSBoundParameters.ContainsKey('TipLeverM') -and
    ([double]::IsNaN($TipLeverM) -or [double]::IsInfinity($TipLeverM) -or $TipLeverM -le 0)) {
    throw 'TipLeverM must be finite and positive'
}
if ([double]::IsNaN($AdcDelayUs) -or [double]::IsInfinity($AdcDelayUs)) {
    throw 'AdcDelayUs must be finite'
}
if ($PSBoundParameters.ContainsKey('DopplerCarrierGHz') -and
    ($DopplerCarrierGHz -le 0 -or [double]::IsNaN($DopplerCarrierGHz) -or [double]::IsInfinity($DopplerCarrierGHz * 1e9))) {
    throw 'DopplerCarrierGHz must be finite and positive after conversion to Hz'
}
if ($CyclicPlayback) {
    $DtSec = $EpochStepSec
    if ($CompensateRvDelay) { $DtSec += 0.0012 }
}
$p = Import-BenchProfile $Profile
if ($CyclicSequence) {
    if (!$PSBoundParameters.ContainsKey('PlaybackMode')) { $PlaybackMode = 'sequence' }
    if (!$PSBoundParameters.ContainsKey('OverlapFrames')) { $OverlapFrames = 1 }
    if (!$PSBoundParameters.ContainsKey('FramesPerBatch')) { $FramesPerBatch = 3 }
    if (!$PSBoundParameters.ContainsKey('MaxBatchSamples')) {
        $MaxBatchSamples = if ($p.ContainsKey('AwgMaxBatchSamplesMark')) { $p.AwgMaxBatchSamplesMark } else { 8000000000L }
    }
}
if (!$p.ContainsKey('DsoTriggerSource')) { $p.DsoTriggerSource = 'AUX' }
if (!$p.ContainsKey('DsoTriggerSlope')) { $p.DsoTriggerSlope = 'NEG' }
if (!$p.ContainsKey('DsoTriggerLevelV')) { $p.DsoTriggerLevelV = 0.4 }
$dsoOptions = @{dsoIp=$p.UxrIp; triggerSource=$p.DsoTriggerSource
                triggerSlope=$p.DsoTriggerSlope; triggerLevelV=$p.DsoTriggerLevelV}
if (!$SessionRoot) { $SessionRoot = "$($p.RvRoot)\results" }
if ($Command -in 'init','run-preset' -and $Session) { throw 'Use -SessionRoot for a new session' }
if ($CountSelfTestSession) { $CountSelfTestSession = Resolve-SelfTestSession $CountSelfTestSession }
if ($DdsSelfTestSession) { $DdsSelfTestSession = Resolve-SelfTestSession $DdsSelfTestSession }
if (!$PSBoundParameters.ContainsKey('LoOffsetUs')) { $LoOffsetUs = $p.LoOffsetUs }
if (!$PSBoundParameters.ContainsKey('RangeOffsetM')) { $RangeOffsetM = $p.RangeOffsetM }
if ($AutoCalibrate) {
    $cal = Get-BenchSelfTestCalibration -CountSession $CountSelfTestSession -DdsSession $DdsSelfTestSession
    $rangeRule = 'profile'
    $loRule = 'profile'
    if ($null -ne $cal.rangeOffsetM) {
        $rangeRule = "countSource='$($cal.countSource)' suggest_range_offset_m (fallback -range_err_m.mean)=$($cal.rangeOffsetM)"
        if (!$PSBoundParameters.ContainsKey('RangeOffsetM')) { $RangeOffsetM = [double]$cal.rangeOffsetM }
    }
    if ($null -ne $cal.loOffsetUs) {
        $loRule = "ddsSource='$($cal.ddsSource)' -commonOffsetUs=-($($cal.commonOffsetUs))=$($cal.loOffsetUs)"
        if (!$PSBoundParameters.ContainsKey('LoOffsetUs')) { $LoOffsetUs = [double]$cal.loOffsetUs }
    }
    if ($PSBoundParameters.ContainsKey('RangeOffsetM')) { $rangeRule += ' (CLI override)' }
    if ($PSBoundParameters.ContainsKey('LoOffsetUs')) { $loRule += ' (CLI override)' }
    $calibrationLog = "AUTO_CAL .3 $rangeRule | .1 $loRule | RangeOffsetM=$RangeOffsetM LoOffsetUs=$LoOffsetUs"
    if ($CalibrationJson) { $calibrationLog += " | calibrationJson='$($calibrationConfig.path)'" }
    Write-Host $calibrationLog
}
$meta = $null
$standaloneFft = $Command -eq 'fft-scale' -and !$Session -and ![IO.File]::Exists("$(Get-BenchPath $SessionRoot)\.current_session")
if ($standaloneFft) {
    $SessionRoot = Get-BenchPath $SessionRoot
    $logs = "$SessionRoot\fft_scale_logs"
    Assert-BenchArchiveSafe $logs
    if ($RunMatlabEval -and !$GrabFrames) {
        if (!$DryRun) { throw 'Run init first or specify -Session for -RunMatlabEval without -GrabFrames' }
        $Session = "$SessionRoot\session_preview"
    }
} elseif ($Command -notin 'init','preflight','bias','run-preset') {
    if ($mergeMd) {
        if ($BatchFrameSelection -ne 'cyclic' -and !$Epochs -and !$PSBoundParameters.ContainsKey('EpochStepSec') -and !$PSBoundParameters.ContainsKey('CyclicEpochStepSec')) {
            throw 'eval-md -Sessions requires -Epochs or -EpochStepSec (or -CyclicEpochStepSec)'
        }
        $sessionDirs = @(foreach ($part in ($Sessions -join ',').Split(',')) {
            $dir = $part.Trim()
            if (!$dir) { throw 'Empty entry in -Sessions' }
            if (![IO.Path]::IsPathRooted($dir)) { $dir = [IO.Path]::Combine($SessionRoot,$dir) }
            Resolve-BenchSession $dir $SessionRoot -DryRun:$DryRun
        })
        if (!$Session) {
            $Session = "$SessionRoot\eval_md_merged_$(Get-Date -Format yyyyMMdd_HHmmssfff)"
        }
        $Session = Get-BenchPath $Session
        if ([IO.Directory]::Exists($Session) -or [IO.File]::Exists($Session)) {
            throw "Merged output already exists. Specify a new -Session path: $Session"
        }
    } elseif ($Stop -and !$Session -and ![IO.File]::Exists("$(Get-BenchPath $SessionRoot)\.current_session")) {
        # A hardware stop must also work before the first acquisition session.
        $Session = Get-BenchPath $SessionRoot
    } else {
        $Session = Resolve-BenchSession $Session $SessionRoot -DryRun:$DryRun
    }
    if ([IO.File]::Exists("$Session\session_meta.json")) {
        $meta = Read-BenchSessionMeta $Session
        if (!$Mode) { $Mode = $meta.mode }
        if ($Mode -ne $meta.mode) { throw 'Mode conflicts with session. Use init for a new mode.' }
    }
    if (($key -eq 'awg' -and !$Stop -and !$FromCacheDir) -or $key -in 'dryrun','rv-error','capture start','eval-single','eval-md','dds-push','lo-eval' -or
        ($key -eq 'uxr' -and ($Process -ne 'none' -or $TargetsJson)) -or ($key -eq 'capture wait' -and $WithUxr -and !$CycleEcho)) {
        $archived = "$Session\targets_truth.json"
        if ($TargetsJson) { $TargetsJson = Get-BenchPath $TargetsJson }
        elseif ([IO.File]::Exists($archived) -or ($meta -and $meta.PSObject.Properties['targets_truth'])) {
            $TargetsJson = $archived
        }
        # Wait-Capture validates inside its AutoStop guard. Preset previews model init without creating the session.
        if ($TargetsJson -and $key -ne 'capture wait' -and
            !($DryRun -and $TargetsJson -eq $archived -and ![IO.Directory]::Exists($Session))) {
            $truthConfig = Resolve-BenchTargetsConfig -TargetsJson $TargetsJson
        }
    }
    if ($key -notin 'capture status','capture logs','capture stop') {
        Assert-BenchArchiveSafe $Session
        $logs = "$Session\logs"
        Assert-BenchArchiveSafe $logs
        if (!$DryRun -and !$mergeMd) { [void][IO.Directory]::CreateDirectory($logs) }
    } else { $logs = "$Session\logs" }
}
if (!$Mode) { $Mode = $p.DefaultMode }
$cfg = Resolve-BenchModeConfig $p $Mode $Image
if ($Command -eq 'fft-scale') {
    $ui = Get-FftMessages
    if ($wizard -and !$Image) {
        $Image = Read-FftImage $cfg.ImageName
        $cfg = Resolve-BenchModeConfig $p $Mode $Image
    }
}
$fullFrameSamples = 2124800000L # 33.2 ms at 64 GSa/s, aligned to 256 samples
$stamp = Get-Date -Format yyyyMMdd_HHmmssfff
$scripts = "$($p.FpgaRoot)\repo\script"
$allPorts = @($p.Dds.HostPort,$p.Hrrp.HostPort,$p.Count.HostPort)
if (!$PSBoundParameters.ContainsKey('DelayUs')) {
    $DelayUs = if ($Image) { $cfg.DefaultDelayUs } else { $p.DelayUs }
}
if ($Command -eq 'arm' -and !$BiasKhz -and $cfg.DefaultBiasKhz) { $BiasKhz = $cfg.DefaultBiasKhz }
if (!$PSBoundParameters.ContainsKey('Samples')) { $Samples = $p.Samples }
if (!$PSBoundParameters.ContainsKey('SilenceMs')) { $SilenceMs = $p.SilenceMs }
if (!$PSBoundParameters.ContainsKey('Subframes')) { $Subframes = $p.Subframes }
if ($Command -eq 'lo-eval' -or $Preset -eq 'selftest_dds') {
    if (!$PSBoundParameters.ContainsKey('Channel')) { $Channel = if ($p.ContainsKey('LoChannel')) { $p.LoChannel } else { 2 } }
    if (!$PSBoundParameters.ContainsKey('SampleRateGSa')) {
        $SampleRateGSa = if ($p.ContainsKey('LoSampleRateGSa')) { $p.LoSampleRateGSa } else { 40 }
    }
    if (!$PSBoundParameters.ContainsKey('CaptureDurationMs')) { $CaptureDurationMs = $p.LoCaptureDurationMs }
    if (!$PSBoundParameters.ContainsKey('TimebaseDelayMs')) { $TimebaseDelayMs = $p.LoTimebaseDelayMs }
    if ($CaptureDurationMs -le 0) { throw 'CaptureDurationMs must be positive' }
}
if (!$PSBoundParameters.ContainsKey('RcmcRadius')) {
    $RcmcRadius = $cfg.DefaultRcmcRadius
    if (!$Image -and $meta -and $Mode -eq $meta.mode -and $meta.PSObject.Properties['rcmcRadius']) { $RcmcRadius = $meta.rcmcRadius }
} elseif ($Command -eq 'arm' -and !$cfg.PassRcmcRadius) {
    throw "arm -RcmcRadius is not supported by $($cfg.ImageName). Omit -RcmcRadius for this board."
}
foreach ($number in $RangeOffsetM,$LoOffsetUs,$DtSec,$SilenceMs,$TipGateOffset,$MaxBatchSamples,$RvMatchGateM,$EpochSec,$EpochStepSec,$CyclicEpochStepSec,$CaptureDurationMs,$TimebaseDelayMs) {
    if ([double]::IsNaN($number) -or [double]::IsInfinity($number)) { throw 'Non-finite input' }
}
if ($RvMatchGateM -lt 0) { throw 'RvMatchGateM must be nonnegative' }
if ($EpochSec -lt 0) { throw 'EpochSec must be non-negative' }
if ($EpochStepSec -le 0) { throw 'EpochStepSec must be positive' }
if ($PSBoundParameters.ContainsKey('CyclicEpochStepSec') -and $CyclicEpochStepSec -le 0) { throw 'CyclicEpochStepSec must be positive' }
if ($DtSec -lt 0) { throw 'Negative DtSec' }
$dtSpecified = $PSBoundParameters.ContainsKey('DtSec')
$relay = @{LoOffsetUs=$LoOffsetUs; RangeOffsetM=$RangeOffsetM; DtSec=$DtSec; UseSchedule=$UseSchedule
           TargetsJson=$TargetsJson; NoRvError=$NoRvError; RvMatchGateM=$RvMatchGateM; RvErrorInterval=$RvErrorInterval
           MaxFrames=$MaxRvFrames; Smoke=($Command -eq 'dryrun')}
if (!$DryRun) {
    $env:XILINX_VITIS = $p.XilinxVitis
    $env:XILINX_VIVADO = $p.XilinxVivado
    $env:PYTHONIOENCODING = 'utf-8'
}
Write-Host "Mode=$($cfg.Mode) $($cfg.ExportDir) $($cfg.RelayLoMode) DryRun=$DryRun"

switch ($Command) {
    init {
        $dir = New-BenchSession $SessionRoot $Mode $Tag (Get-BenchPath $Profile) -DryRun:$DryRun -TargetsJson $TargetsJson -TargetIndices $TargetIndices
        Write-Output "SESSION=$dir"
    }
    preflight { Invoke-Preflight }
    fft-scale { Invoke-FftScale }
    bias {
        if (!$Com) { $Com = $p.BiasCom }
        Assert-BenchComSafe $Com
        $null = Invoke-Tool $p.Python @("$($p.CountRoot)\ddmzm_bias_ctl.py",$SubCommand,'--port',$Com,'--baud',$p.BiasBaud)
    }
    { $_ -in 'boot','arm' } {
        $targets = if ($Target -eq 'all') { 'count','hrrp' } else { $Target.ToLowerInvariant() }
        if ($Command -eq 'boot') { Write-Host 'Confirm .1 startup separately on the local PC and .2 COM23 manual bias.' }
        $opts = @{RcmcRadius=$RcmcRadius; DelayUs=$DelayUs; Samples=$Samples; StatusOnly=$StatusOnly}
        if ($Command -eq 'arm') {
            $opts.BiasKhz = $BiasKhz
            $opts.ClearOverflow = $ClearOverflow
            $opts += Resolve-FftWrites $scaleInputs
        }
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
                  else { Test-BenchHrrpArmLog $out $p $Mode $DelayUs $RcmcRadius -Image $cfg.ImageName -PassRcmcRadius $cfg.PassRcmcRadius }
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
        if ($CycleMode -eq 'single') {
            if ($PSBoundParameters.ContainsKey('Subframes') -or ($PSBoundParameters.ContainsKey('SilenceMs') -and $SilenceMs -ne 0)) {
                throw 'Single burst requires zero silence and no Subframes option'
            }
            $SilenceMs = 0
        } elseif ($ticks -lt 1 -or $ticks -gt 16777215) { throw 'SilenceMs out of range' }
        if (!$ModelFile) { $ModelFile = $p.DefaultModelFile }
        if ($ModelFile -ne 'unity' -and ![IO.Path]::IsPathRooted($ModelFile)) { $ModelFile = "$($p.DdsRoot)\$ModelFile" }
        Assert-FreePorts @($p.Dds.HostPort)
        Write-Host 'Pause AWG B12 trigger before DDS setup.'
        $options = @{modelFile=$ModelFile; localAddress=$p.HostIp; boardAddress=$p.Dds.Ip
            silenceMs=$SilenceMs; subframes=$Subframes}
        if ($CycleMode) { $options.cycleMode = $CycleMode.ToLowerInvariant() }
        else { $options.cycleMethod = $cfg.DdsCycleMethod }
        Invoke-MatlabEntry bench_config_dds $options
    }
    dds-push { Invoke-DdsPush }
    lo-eval { Invoke-LoEval }
    eval-latency { Invoke-LatencyEval }
    dryrun {
        Assert-FreePorts $allPorts
        $dir = "$Session\dryrun_$stamp"
        Assert-BenchSessionWritable $dir
        if (!$DryRun) { [void][IO.Directory]::CreateDirectory($dir) }
        $relay.MaxFrames = $MaxFrames
        $argv = Get-BenchRelayArguments $p $cfg $dir $relay
        $argv += $relayBiasArgs
        $out = Invoke-Tool $p.Python $argv "$dir\relay.log"
        if (!$DryRun) {
            $summary = Parse-BenchDryRunSummary $out $dir $MaxFrames
            if (!$summary.Passed) { $summary | Format-List | Out-Host; throw "Dry run failed: $dir" }
            $summary
        }
    }
    rv-error { Invoke-RvError }
    capture { Invoke-Capture }
    awg {
        if ($Stop) {
            Invoke-MatlabEntry bench_awg_tx @{stopOutput=$true; ipAddress=$p.AwgIp}
            break
        }
        $options = @{waveform=$Waveform.ToLowerInvariant(); ipAddress=$p.AwgIp}
        if ($FromCacheDir) {
            $options = @{fromCacheDir=(Get-BenchPath $FromCacheDir); ipAddress=$p.AwgIp}
            if (!$DryRun -and ![IO.File]::Exists("$($options.fromCacheDir)\waveform_library.json")) { throw 'Missing waveform_library.json' }
        }
        if ($CyclicSequence -or $PSBoundParameters.ContainsKey('PlaybackMode')) {
            $options.playbackMode = $PlaybackMode.ToLowerInvariant()
        }
        if ($supportsEpochSec) { $options.epochSec = $EpochSec }
        if ($Waveform -eq 'rv_rf') { $options.applyMicroMotion = [bool]$ApplyMicroMotion }
        if ($Waveform -eq 'multiframe') {
            if (!$Epochs -and !$FromCacheDir) { $Epochs = '0:0.2:2.0' }
            $times = @()
            if ($Epochs) { $times = @(ConvertTo-BenchEpochs $Epochs -Multi) }
            if (!$CyclicSequence -and $ScheduleOnly -and $PSBoundParameters.ContainsKey('BatchIndex')) { throw 'Use ScheduleOnly or BatchIndex' }
            if ($MaxBatchSamples -lt 1 -or $MaxBatchSamples -gt 9007199254740992 -or
                [math]::Floor($MaxBatchSamples) -ne $MaxBatchSamples) { throw 'Invalid MaxBatchSamples' }
            $capacity = [math]::Floor($MaxBatchSamples/$fullFrameSamples)
            if ($CyclicSequence) {
                if (($Epochs -and $times.Count -lt 3) -or $FramesPerBatch -lt 3) { throw 'CyclicSequence needs at least 3 Epochs and FramesPerBatch >= 3' }
                if ($FromCacheDir -and $Epochs -and $times[0] -lt 0) { throw 'Cache needs nonnegative Epochs' }
                if ($OverlapFrames -ge $FramesPerBatch) { throw 'OverlapFrames must be less than FramesPerBatch' }
                # A dry run may precede the build. MATLAB checks each compact batch against its run indices.
                $fullFrames = !$FromCacheDir -or $PlaybackMode -eq 'arb'
                if ($FromCacheDir) {
                    . "$PSScriptRoot\lib\BenchAwgCache.ps1"
                    $library = Read-CacheJson "$($options.fromCacheDir)\waveform_library.json"
                    if ($library) {
                        $fullFrames = !$library.PSObject.Properties['storageFormat'] -or $library.storageFormat -eq 'raw'
                        if (!$fullFrames -and $PlaybackMode -ne 'sequence') { throw 'Compact cache requires -PlaybackMode sequence' }
                    }
                }
                if ($fullFrames -and $FramesPerBatch -gt $capacity) { throw "FramesPerBatch exceeds MaxBatchSamples capacity ($capacity frames)" }
                $stride = $FramesPerBatch - $OverlapFrames
                $batchCount = 1 + [math]::Ceiling([math]::Max(0,$times.Count-$FramesPerBatch)/$stride)
                $options += @{cyclicSequence=$true; overlapFrames=$OverlapFrames}
            } else {
                if ($capacity -lt 1) {
                    $reason = "Full frame needs $fullFrameSamples samples. Check AWG capacity and set -MaxBatchSamples explicitly."
                    if (!$DryRun) { throw $reason }
                    Write-Warning $reason
                    $capacity = 1
                }
                $perBatch = [math]::Min([double]$FramesPerBatch,$capacity)
                $batchCount = [math]::Ceiling($times.Count/$perBatch)
            }
            if ($Epochs -and $BatchIndex -gt $batchCount) { throw 'BatchIndex exceeds batch count' }
            if (!$FromCacheDir) { $options.targetModel = $TargetModel.ToLowerInvariant() }
            if ($Epochs) { $options.frameEpochsSec = $times }
            $options += @{scheduleOnly=[bool]$ScheduleOnly
                batchIndex=$BatchIndex; framesPerBatch=$FramesPerBatch; firstFrameId=$FirstFrameId; maxBatchSamplesAwg=$MaxBatchSamples}
        }
        Invoke-MatlabEntry bench_awg_tx $options
    }
    eval-md {
        $bounds = @()
        if ($TipGateBounds.Trim() -ne '[]') {
            $bounds = @(ConvertTo-BenchNumbers $TipGateBounds TipGateBounds)
            if ($bounds.Count -ne 2 -or $bounds[0] -ge $bounds[1]) { throw 'TipGateBounds must be [] or two increasing numbers' }
        }
        $options = @{targetIds='auto'; tipGateSearchBoundsM=$bounds
            cyclicMode=$CyclicMode.ToLowerInvariant(); cyclicStrategy=$CyclicStrategy.ToLowerInvariant()
            tipGateRangeOffsetM=$TipGateOffset; rcmcSearchRadiusBins=$RcmcRadius; noPlots=[bool]$NoPlots}
        if ($TargetIds -ne 'auto') {
            $options.targetIds = @(ConvertTo-BenchIds $TargetIds TargetIds)
            if (($options.targetIds | Measure-Object -Maximum).Maximum -gt 9) { throw 'TargetIds must be auto or 0..9' }
        }
        if ($PSBoundParameters.ContainsKey('LoOffsetUs')) { $options.loOffsetUs = $LoOffsetUs }
        if ($BiasKhz) { $options.frequencyBiasHz = [double[]]@(foreach ($khz in $biasValues) { $khz * 1000 }) }
        if ($PSBoundParameters.ContainsKey('AdcDelayUs')) { $options.adcDelayUs = $AdcDelayUs }
        if ($PSBoundParameters.ContainsKey('DopplerCarrierGHz')) { $options.dopplerCarrierHz = $DopplerCarrierGHz * 1e9 }
        if ($PSBoundParameters.ContainsKey('PhaseComp')) { $options.phaseCompensationMode = $PhaseComp.ToUpperInvariant() }
        if ($PSBoundParameters.ContainsKey('TipGateRef')) { $options.tipGateReference = $TipGateRef.ToLowerInvariant() }
        if ($PSBoundParameters.ContainsKey('TipLeverM')) { $options.tipLeverM = $TipLeverM }
        if ($UseFittedVelocity) { $options.useFittedVelocityPrior = $true }
        if ($CyclicEpochStepSec) { $options.cyclicEpochStepSec = $CyclicEpochStepSec }
        if ($ExpectedCycleLength) { $options.expectedCycleLength = $ExpectedCycleLength }
        if ($HrrpFrameIds) { $options.hrrpFrameIds = @(ConvertTo-BenchIds $HrrpFrameIds HrrpFrameIds) }
        if ($Epochs) { $options.frameEpochsSec = @(ConvertTo-BenchEpochs $Epochs) }
        if ($Epochs -and $HrrpFrameIds -and $options.frameEpochsSec.Count -ne $options.hrrpFrameIds.Count) {
            throw 'Epochs and HrrpFrameIds must have equal lengths'
        }
        if ($PSBoundParameters.ContainsKey('TrackGateM')) { $options.associationGateM = $TrackGateM }
        if ($mergeMd) {
            $options.sessionDirs = $sessionDirs
            $options.batchFrameSelection = $BatchFrameSelection.ToLowerInvariant()
            if ((!$Epochs -or $BatchFrameSelection -eq 'cyclic') -and $PSBoundParameters.ContainsKey('EpochStepSec')) {
                $options.epochStepSec = $EpochStepSec
            }
            if ($PSBoundParameters.ContainsKey('OverlapFrames')) { $options.overlapFrames = $OverlapFrames }
            # Reserve the new output only after validation. Never update .current_session.
            if (!$DryRun) { $null = New-Item -ItemType Directory -Path $Session }
        }
        Invoke-MatlabEntry bench_eval_md_zt $options
    }
    run-preset {
        . "$PSScriptRoot\lib\BenchPreset.ps1"
        Invoke-BenchPreset $PSCommandPath
    }
    ila {
        if ($Target -eq 'all') { Invoke-IlaCapture count; Invoke-IlaCapture hrrp }
        else { Invoke-IlaCapture -Target $Target }
    }
    uxr {
        $Channels = @(($Channels -join ',').Split(',') | ForEach-Object { $_.Trim().ToUpperInvariant() })
        if (($Channels | Where-Object { $_ -notin 'CH1','CH2' } | Measure-Object).Count -or
            @($Channels | Select-Object -Unique).Count -ne $Channels.Count) { throw 'Use CH1,CH2 without duplicates' }
        if (!$AllowWithoutRelay) {
            Write-Host 'Require running managed relay'
            $running = Get-BenchManagedProcesses $Session relay | Where-Object state -eq 'running'
            if (!$running -and (!$DryRun -or [IO.Directory]::Exists($Session))) { throw 'No running relay. Use -AllowWithoutRelay for standalone capture.' }
        }
        Invoke-UxrCapture -Channels $Channels -Process $Process -NoPlots ([bool]$NoPlots)
    }
    eval-single {
        if ($BinFile -and $PSBoundParameters.ContainsKey('BinIndex')) { throw 'Use BinFile or BinIndex' }
        if ($BinFile) { $BinFile = Get-BenchPath $BinFile }
        Invoke-MatlabEntry bench_eval_single_frame @{binIndex=$BinIndex; binFile=$BinFile; waveform=$Waveform
            phaseComp=$PhaseComp; noPlots=[bool]$NoPlots; rcmcRadius=$RcmcRadius
            loTrackingMode=$cfg.MatlabLoTrackingMode; cropWindowMode=$cfg.MatlabCropWindowMode; fpgaRoot=$p.FpgaRoot}
    }
}
