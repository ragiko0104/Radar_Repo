# 三机箱参数化联调实验流程与注意事项

适用于通过 SSH 登录 `amd495`、使用 Windows PowerShell 5.1 的台架操作员。日常联调按本文执行。恢复接线、检查底层 Tcl、MATLAB 或仪器指令时查[原版底层操作手册](THREE_CHASSIS_END_TO_END_EXPERIMENT_GUIDE.md)，查单项参数见 [bench 速查](../bench/README.md)。

> **先停触发，再配 DDS。** `.1` 只从 SD 卡启动。`.2 COM23` 只允许手动调偏。严禁提高 AWG CH3、CH4 电平。每轮正式采集用新会话，任一步报错先停下核查。
> **换机后重新标定**　先重跑 `.3` 的 `selftest_count` 和 `.1` 的 `selftest_dds`。核实两次实测结果后，将新会话分别填入 `bench/profiles/selftest_calibration.json` 的 `countSession` 和 `ddsSession`，再用 `-CalibrationJson` 联调。旧会话仅供历史复核。

| 本轮目的 | 手工路线 | 预设入口 |
|---|---|---|
| 采集中调 `.2` 缩放、查溢出 | [第 3.3 节](#33-在线调节三路-fft-缩放) | `fft-scale`，直接看实时图或快采对比 |
| 已知目标距离、速度，免 `.3` 回放 6 µs 回波 | [第 3.4 节](#34-双机箱宽带回放) | `boot`、`arm` 指定 `-Image 6us_d1`，再用 Python 直推 |
| 分机定位故障，再三机联调 | [三机箱分步自测流程](#三机箱分步自测流程) | `selftest_count` → `selftest_dds` → `selftest_hrrp` |
| 阶段 2 · 单帧成像验证（P0-1 / P0-2） | 第 2–5 节，`awg -Waveform zxt4` 或 `rcs10`，可加 `-EpochSec` | 第 5.3 节，`single_zxt4` / `single_rcs10` |
| 阶段 2 · 3–4 帧重叠循环（P0-3） | 第 6.4 节，`-CyclicSequence` 分批上传，逐批采满停播 | `eval-md -Sessions … -BatchFrameSelection cyclic` 联合识别 |
| P0-3 已有多帧循环源 | 第 2–3 节，按第 4 节校准后走第 6.1 节 | 第 6.1 节，外部循环播放 |
| P0-3 按单帧 ARB 分批 | 第 2–3 节，按第 4 节校准后走第 6.4 节逐历元循环 | 第 6.2 节为计划单播，先核对模式 A 失步风险 |

**手工和预设二选一。** 预设自行新建会话、预检并配置参与本轮的设备。两条路线都要完成人工确认和第 7 节收尾。下文按实操分步核对。`exp.ps1 -DryRun` 只打印计划，第 3.4 节 Python `--dry-run` 会写离线摘要。

## 1. 系统速查

### 1.1 接线和电平

示波器为 Keysight **DSOZ592A**（59 GHz，最高 160 GSa/s）。本机实测 `OPT: 050`，物理上限 **50 Mpts/ch**。超深度请求可能导致示波器卡死。`uxr` 命令、`UxrIp` 和 `uxr/` 目录沿用原名。AWG 为 Keysight **M8195A**（M9502A 机箱，选件 `004,16G,SEQ`）。单帧默认 ARB，循环分批默认 Sequence。

单帧 33.2 ms，由 1.2 ms RV 和 32 个 1 ms ISAR 脉冲周期组成。两种模式均用 AWG CH3、CH4 的 `frame_sync`，在帧头触发。

| 起点 | 连接与用途 | 必查设置 |
|---|---|---|
| AWG CH1 | 射频前端功分，去斜拍频至 `.2`，带通下变频至 `.3` | **0.5 Vpp / 0 V** |
| AWG CH3+ | 正相端直连 `.1 B12`（`trigger0`），不经功分 | **0.8 Vpp / +0.4 V**，上升沿 |
| AWG CH3- | 反相端直连 DSOZ592A 背侧 `AUX` | **NEG 下降沿，0.4 V** |
| AWG CH4 | 一分二功分至 `.3` 和 `.2` 外触发 | **1.0 Vpp / +0.5 V**，上升沿，核对实际负载下功分后电平 |
| `.1` 合路 RF | 射频前端去斜混频器 LO 口 | 12–18 GHz 本振 |
| 拍频 / RV 监视 | `.2` 前级 −20 dB 耦合抽头至示波器 CH1，`.3` 前级 RV 中频抽头至 CH2 | 两路 DC50，`.1` 本振自测时 CH2 临时改接衰减后的合路 RF |
| 10 MHz 参考源 | 功分至 AWG、DSOZ592A、射频前端和三台 47DR | 确认全部共参考 |

> **LVCMOS18 红线**　AWG CH3、CH4 严守表中幅度和偏置。无触发时先查正反相端、功分、负载与触发沿，禁止加压试通。

### 1.2 固定网络、JTAG 和串口

| 设备 / 板号 | IP 与端口 | MAC | AMD 端 UDP | JTAG SN / 启动 | 固定 COM |
|---|---|---|---|---|---|
| AMD 服务器 | `192.168.10.100/24` | 光口实际 MAC | 12000–12002 | SSH `183.173.108.62` | USB 连接 `.2`、`.3` |
| `.1` DDS / 1 | `192.168.10.1:5000` | `02:00:00:00:00:01` | 12000 LO / ACK | **仅 SD 卡 `BOOT.BIN`** | COM31–35 预留 |
| `.2` HRRP / 2 | `192.168.10.2:5000` | `02:00:00:00:00:02` | 12001 HRRP | `47DRHRRP0002` | COM21 UART，22 备用，**COM23 仅手动调偏**，24 PL2303GT，25 预留 |
| `.3` count / 3 | `192.168.10.3:5000` | `02:00:00:00:00:03` | 12002 RV | `47DRCOUNT001` | COM11 UART，12 备用，**COM13 脚本调偏**，14/15 CH342 |
| 仪器 LAN | M8195A `192.168.1.3`，DSOZ592A `192.168.1.2` | — | — | 千兆仪器网 | — |

三板经同一 10GbE 交换机接服务器光口，全路径开 Jumbo，MTU ≥ 9000。JTAG 枚举串为表中 SN 加 `A`。COM11、COM21 均为 115200 8N1，COM13 为 9600 bps。

### 1.3 模式与派生参数

在 `init` 或 `run-preset` 选 `-Mode`，后续命令从会话继承。映射来自 [amd495_default.psd1](../bench/profiles/amd495_default.psd1)，由 [BenchCommon.psm1](../bench/lib/BenchCommon.psm1) 派生板卡和中继参数。

| `-Mode` | `.2` BIT / LTX 导出目录 | `.1` DDS 周期方法 | 中继 `--lo-mode` | 本振 / HRRP 截窗 | RCMC 半径（bin） |
|---|---|---|---|---|---|
| A（默认） | `fixg5_d2` | `setMotionCycle` | `step2x10` | 400 MHz 量化步进 / 固定首脉冲窗 | 默认 250，多帧推荐 `arm -RcmcRadius 600`，可写 0–1024 |
| B（兼容） | `dly_d3` | `setBurstCycle` | `burst` | 固定首脉冲本振 / 随速度移窗 | 评估默认 80，`arm` 不写半径 |

切换模式要新建会话并确认 `.2` 已加载对应镜像。模式 A 成功写入的半径会记入 `session_meta.json`，供后续评估读取。

## 2. 登录、预检和目标配置

### 2.1 进入服务器并预检

本地终端登录，进入远端默认的 `cmd.exe` 后再启动 PowerShell。

```powershell
ssh amd495
```

```powershell
powershell.exe -NoProfile
```

在远端 PowerShell 执行。确认版本为 5.1，`.2`、`.3` 已供电且 USB 可枚举，保持 AWG 触发暂停。

```powershell
$PSVersionTable.PSVersion
Set-Location 'M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\RV_ISAR_Path'
.\bench\exp.ps1 help
.\bench\exp.ps1 run-preset -Preset single_zxt4 -Mode A -Tag p01 -WithUxr -DryRun
.\bench\exp.ps1 preflight
```

| 检查 | 放行条件 |
|---|---|
| 10GbE | `192.168.10.100/24` 为 `Preferred`，网卡 `Up`，收发均 ≥ 10 Gbps，IPv4 MTU ≥ 9000（台架设 9000） |
| 仪器与 JTAG | AWG、DSOZ592A 均能 ping 通，XSCT 列出 `47DRCOUNT001A` 和 `47DRHRRP0002A`。ping 通过后仍须看实际仪器回读 |
| 串口与端口 | 只读枚举 COM11、13、21、23，UDP 12000、12001、12002 全空闲 |
| 服务器 P1 接口 | HRRP Tcl 有 `-ltx`、`-status_only`，中继有 `step2x10`、`--lo-relock-first`、`--rv-truth`、`--eval-rv-csv`，viewer 有成像、相位及后端开关，RV 有 `rcs_pulse_cache`，MD_ZT 有 `loStartSecPerPulse`、`tipGateSearchBoundsM`、`cyclicMode` |

`preflight` 对 P1 做源码关键字检查。出现 `Missing` 时先核对服务器部署版本和配置路径。无报错再继续，GPU 是否启用以采集日志为准。

### 2.2 选择 1–10 个目标

手工路线从以下三种配置中**只选一种**。预设路线直接把同样的目标选项加到 `run-preset`。

**默认 10 目标**

```powershell
$s = (.\bench\exp.ps1 init -Mode A -Tag full10) -replace '^SESSION=', ''
```

**从默认列表选择 3 个目标**

```powershell
$s = (.\bench\exp.ps1 init -Mode A -Tag subset -TargetIndices "1,3,5") -replace '^SESSION=', ''
```

**自定义运动参数**，先按下方模板保存 `motion.json`。

```powershell
$s = (.\bench\exp.ps1 init -Mode A -Tag custom -TargetsJson .\motion.json) -replace '^SESSION=', ''
```

[默认 10 目标](../bench/profiles/targets_default10.json)按文件顺序如下。`-TargetIndices` 使用 **一基** 索引，不可重复，也可写 `"1..4"`。`"1,3,5"` 保留真值标签 `0,2,4`。该参数与 `-TargetsJson` 互斥。

| 默认量 | 依次对应 `id` 0–9 |
|---|---|
| `R0_m`（m） | 10050，20050，30050，40050，50050，65050，75050，85050，100050，120050 |
| `v_radial_mps`（m/s） | 全部 3468 |
| `a_radial_mps2`（m/s²） | −150，−120，−110，−108，−106，−103，−102，−101，−101，−101 |

将下面的模板保存为 UTF-8 无 BOM。也可以省去外层对象，直接使用顶层数组。

```json
{
  "targets": [
    {"id": 0, "R0_m": 12000, "v_radial_mps": 150, "a_radial_mps2": -2.5},
    {"id": 1, "R0_m": 24500, "v_Mach": 1.25, "a_g": -0.3},
    {"id": 2, "R0_m": 37000, "v_radial_mps": -50}
  ]
}
```

- `R0_m` 必填、非负。速度必填，正值表示远离。加速度默认 0。数值须有限，`id` 为唯一非负整数，省略时按行从 0 编号。
- 速度和加速度分别优先取径向字段。另一种写法按 `v_Mach × 340 × cos(45°)` 和 `a_g × 10 × cos(45°)` 换算成径向量。

### 2.3 固定会话

正式 `init` 或 `run-preset` 打印 `SESSION=...`，在新目录补齐两种单位并归档 `SESSION\targets_truth.json`。`session_meta.json` 记录 `mode`、`targets_truth` 和 `target_count`。各手工窗口应使用同一个会话目录。若当前窗口尚未设置 `$s`，以下命令会从 `.\results\.current_session` 读取路径。请核对回显的路径和两个 JSON 文件的内容。

**多开第二个 SSH 窗口**时，若担心他人同时新建会话，请先在第二个窗口执行 `$s = 'M:\...\session_xxx'`，将单引号内的示例路径替换为首窗口打印的 `SESSION=` 等号右侧的绝对路径，无需 `Read-Host`。

```powershell
if (-not $s) { $s = (Get-Content -LiteralPath '.\results\.current_session' -Raw).Trim() }
Write-Host "SESSION=$s"
Get-Content -LiteralPath "$s\session_meta.json" -Encoding UTF8
Get-Content -LiteralPath "$s\targets_truth.json" -Encoding UTF8
```

下文 `$s` 始终指本轮目录。`awg`、`dds-push`、`lo-eval`、启用处理的 `uxr`、`dryrun`、`rv-error`、`capture start`、`eval-single`、`eval-md` 自动继承该文件，单条命令的 `-TargetsJson` 只覆盖本次。`eval-md` 用真值归档，识别依据实测数据。旧会话缺省按默认场景处理。

> 默认根目录为服务器 RV 工程的 `results`。`-SessionRoot` 可另设根目录。每次新建都会更新该根目录的 `.current_session`。不要给 `init` 或 `run-preset` 传 `-Session`。多窗口操作用 `-Session $s` 防止跟到别人的会话。

## 三机箱分步自测流程

按 **1. 运动参数测量机箱 `selftest_count` → 2. 波形产生机箱 `selftest_dds` → 3. 匹配滤波机箱 `selftest_hrrp`** 逐项验收。每项可独立预演，例如 `.\bench\exp.ps1 run-preset -Preset selftest_dds -DryRun`。预设只需运行该项的一键命令，手动排查时改用相应代码块。独立自测从第 2.1 节完成登录后用下列分项预检，避免要求无关机箱在线。

**换线前暂停触发、关闭相关 RF 输出。** 保持第 1.1 节的共参考、负载和电平，AWG CH3− 始终接示波器背侧 AUX，触发为 NEG、0.4 V。每轮保留 `SESSION=` 目录。预设在该目录生成 `selftest_count_result.json`、`selftest_dds_result.json` 或 `selftest_hrrp_result.json`。只在 `passed=true` 时进入下一步。失败时查看 `error` 与 `logs`。手动路线按相同判据检查分步产物。

### 1. 运动参数测量机箱 `.3`

AWG CH1 经前端至 RV 支路，示波器 CH2 取 RV 中频，AWG CH4 经功分触发 `.3`。隔离 `.1` 的 B12，短帧期间避免给它连续触发。`rv_rf` 默认 4 散射点、10 目标，每帧 1.2 ms，共 76,800,000 点，双 `frame_sync`。仅手动 `awg -Waveform rv_rf -ApplyMicroMotion` 时开启该短帧微动。

一键执行 `.\bench\exp.ps1 run-preset -Preset selftest_count -WithIla`。需要烧录时加 `-ColdBoot`，仅作用于 `.3`。有等效外部短帧源时可用 `-SkipAwg`。不抓 ILA 时去掉 `-WithIla`，并省略手动流程中的 `ila`。

```powershell
$s = (.\bench\exp.ps1 init -Mode A -Tag count) -replace '^SESSION=', ''
.\bench\exp.ps1 preflight -Preset selftest_count -WithIla
# 冷启动时先执行 .\bench\exp.ps1 boot -Target count -Session $s
.\bench\exp.ps1 arm -Target count -Session $s
.\bench\exp.ps1 awg -Waveform rv_rf -Session $s
.\bench\exp.ps1 uxr -Channels CH2 -Process rv -AllowWithoutRelay -Session $s
.\bench\exp.ps1 dryrun -MaxFrames 10 -Session $s
.\bench\exp.ps1 ila -Target count -Session $s
```

**验收**　先看 `uxr\uxr_*.json` 的 `processing.rv`，默认检出数、匹配数均为 10，匹配率为 1。复核距离和速度的有符号均值与 RMS。再看 `dryrun_*\rv_error_summary.json`，要求 `frame_count=full_detect_frames=10`、`expected_targets_per_frame=10`、`full_detect_rate=1`、`skipped_frame_ids=0`、`frame_dt_ms.count=9`、`proc_latency_us.count=10`。`dryrun` 实收 UDP 12002，不向其他板发包。选抓 ILA 时需 `COUNT_ILA_TIMING_PASS`，对照 `ila\count_ila_timing.json` 的 200 MHz 计时和 UDP 时延分布。

#### MATLAB 离线复核与示波器实采调参

**A. 会话目录离线复核**　[`code/hil_inspect_uxr_capture.m`](../code/hil_inspect_uxr_capture.m)

上文 `.\bench\exp.ps1 uxr -Channels CH2 -Process rv ...` 落盘后，默认以 `channelMode='rv'` 只读加载会话中最新的 `uxr\*_ch2.mat`。排除 `lo_debug_*` 后，若无 CH2 记录则回退到历史 `*_ch3.mat`。查看原始波形、单边功率谱、6 段脉压和 CFAR 峰，对照真值检查距速解算误差。有 CH1 记录时可设 `channelMode='isar'` 复核距离像和成像结果。

- `sessionDir` 可填绝对路径或 `results/` 下的短目录名，留空默认读 `results/.current_session`。切换通道时设 `captureMatPath=''`，从第 2 节重跑。
- `rvSpectrumMode` 默认 `'floating'`，可改为 `'fixedPoint'` 或 `'idealTime'`。`doStandardPlot=true` 加画标准图，`enableSave=true` 导出 PNG 到会话的 `uxr\manual_inspect`，两项默认均为 `false`。

**桌面 MATLAB**　打开脚本，核对 `sessionDir`，保留 `figVisible='on'`，按 `Ctrl+Enter` 依次运行第 1–5 节。两个脚本均优先使用已有工作区变量。改值时选中赋值语句（如 `rvSpectrumMode='fixedPoint';`）按 `F9`，或先 `clear rvSpectrumMode` 再重跑已修改的第 1 节。

**SSH 导出 PNG**　在服务器工程根目录用 Windows PowerShell 5.1 执行。沿用上面的 `$s`，一键自测时先将其设为打印的 `SESSION=` 右侧路径。

```powershell
& 'M:\Software\Matlab2026b\bin\matlab.exe' -batch "sessionDir='$s'; channelMode='rv'; figVisible='off'; enableSave=true; run('$PWD\code\hil_inspect_uxr_capture.m')"
```

**B. 示波器直采与测速测距调参**　[`code/hil_rv_live_debug.m`](../code/hil_rv_live_debug.m)

**实采前确认 AWG 正在循环播放 `rv_rf`，背侧 AUX 触发和 CH2 中频信号均已正常接入。** 脚本将单帧回波送入 RV 链路，可查看原始时域波形、单边功率谱、时频图及 6 段脉压与 CFAR 检测结果。

- `captureSource` 默认 `'live'` 直采，`'file'` 读文件，`'workspace'` 复用内存中的 `dsoCapture`。此脚本的 `sessionDir` 留空时不读会话指针，默认用工程场景。
- 示波器默认 `dsoIp='192.168.1.2'`、`dsoChannel=2`、`dsoSampleRateHz=200e6`、`dsoNumSamples=260000`。采样率也可从 `[1 40 50 64 80 128 160]*1e9` 中选一档，改档时先核对存储深度能否覆盖 1.2 ms。40–160 GSa/s 自动抗混叠降采样后送入 RV 链路，保留原始波形绘图。
- 触发默认 `dsoTriggerSource='AUX'`、`dsoTriggerSlope='NEG'`、`dsoTriggerLevelV=0.4`。`dsoTimebasePositionSec` 设置记录起点相对触发沿的偏移，默认 0 秒。
- 默认 `enableSaveCapture=true`，仅实采时按时间戳另存 `.mat`。`figVisible` 取 `'on'`（默认）或 `'off'`。`enableSaveOutputs` 默认 `false`，设为 `true` 导出 3 张 PNG 和 `assess_rv_measurement_p1.csv`。指定会话后默认输出到 `uxr\rv_debug\<时间戳>`，未指定时输出到 `results\rv_debug\<时间戳>`。

**桌面 MATLAB**　打开脚本，将 `sessionDir` 设为本轮会话路径，确认 `captureSource='live'`、`saveDir=''`。按 `Ctrl+Enter` 依次运行第 1–4 节。仅第 2 节的 `'live'` 分支连接示波器。采完后在命令窗口执行 `cfarOverrides = struct('falseAlarmProbability',1e-5);`。每次改值后**只重跑第 3、4 节**，对比同一帧的 `rvAssessTable` 和图形，无需重采。

第 3 节可调 `rvSpectrumMode`、`useTimeOrigin`（默认 `true`，按首点时刻对齐）、`segmentOffsetSec`（默认 0，正值向后取窗）。`cfarOverrides` 支持 `rvpath_cfar_peaks` 的 13 个字段，见 `rvCfarFields`。用 `scene.cfgRV.rvConsistency.*` 调节解算一致性，`solveOptions` 仅支持 `printSummary`。

**SSH 无头实采并导出 PNG/CSV**

```powershell
& 'M:\Software\Matlab2026b\bin\matlab.exe' -batch "sessionDir='$s'; captureSource='live'; figVisible='off'; enableSaveOutputs=true; run('$PWD\code\hil_rv_live_debug.m')"
```

**SSH 离线回放并导出 PNG/CSV**　默认优先查找会话中最新的 `rv_debug_ch2_*.mat` 或 `uxr_*_ch2.mat`，排除 `lo_debug_*`。无 CH2 回波时才回退到历史 `*_ch3.mat`。可在 `run` 前将 `captureMatPath` 设为具体文件的绝对路径。

```powershell
& 'M:\Software\Matlab2026b\bin\matlab.exe' -batch "sessionDir='$s'; captureSource='file'; figVisible='off'; enableSaveOutputs=true; run('$PWD\code\hil_rv_live_debug.m')"
```

> 两个脚本均不覆盖历史 `.mat` 和既有会话报告。同一目录重复导出会更新同名调试图表。服务器桌面卡顿时优先用 SSH `-batch` 导出 PNG 查看。

### 2. 波形产生机箱 `.1`

**停触发并关闭相关 RF 输出，断开 CH2 的 `.3` RV 中频抽头，临时将 `.1` 合路 12–18 GHz 射频经衰减器接至示波器 CH2。** CH1 保持接拍频抽头。核对衰减量、输入量程和通带。`lo-eval` 和 `run-preset -Preset selftest_dds` 仅接受 `-Channel 1..2`，改用 CH1 时同步调整接线。

**先在 M8195A 面板点 Stop，接好 AWG CH3+ → `.1` B12 并保持连线。** 热插拔 B12 产生的接触抖动沿可能让 `.1` 锁在随机相位。预设提示 `reconnected` 时只需确认连线，切勿拔插。运行前确认 `.1` 已从 SD 启动、AWG 已停止输出、射频接线就绪。

保持 AWG 停止输出，依次运行 `dds` 和 `dds-push`。`dds` 载入 `chassis18_H.mat` 时若遇到旧循环（`busy=1`），会自动停止旧循环，等板卡空闲后清队列并重试一次配置。`dds-push` 只用 UDP 12000 向 `.1` 下发表，模式 A 用 `step2x10`，模式 B 用 `burst`。同一会话不会覆盖已下发的表。

- **已载入 `zxt4`（推荐）**　按下方分步操作，或一键执行 `.\bench\exp.ps1 run-preset -Preset selftest_dds -SkipAwg`。确认 `LO_PUSH_PASS` 后在 M8195A 面板点 **Run**，核对 33.2 ms 帧同步、背侧 AUX 负沿 0.4 V 和采集通道，再执行 `lo-eval`。外部 33.2 ms 触发源也可用 `-SkipAwg`，同样在推表成功后才开启。
- **仍是 `.3` 自测的 1.2 ms 短帧**　执行 `.\bench\exp.ps1 run-preset -Preset selftest_dds`。分步时去掉下方 `preflight` 的 `-SkipAwg`，确认 `LO_PUSH_PASS` 后执行 `.\bench\exp.ps1 awg -Waveform zxt4 -Session $s`。该命令自动启动 33.2 ms 输出，无需再点 Run。

```powershell
$s = (.\bench\exp.ps1 init -Mode A -Tag dds) -replace '^SESSION=', ''
.\bench\exp.ps1 preflight -Preset selftest_dds -SkipAwg
# zxt4 已载入，AWG 为 Stop，B12 保持连接
.\bench\exp.ps1 dds -Session $s
.\bench\exp.ps1 dds-push -Session $s
if ((Read-Host '确认 LO_PUSH_PASS 后启动 33.2 ms 输出，核对 背侧 AUX 负沿 0.4 V 和 CH2 本振输入就绪后输入 YES') -ne 'YES') { throw '暂停采集' }
.\bench\exp.ps1 lo-eval -Session $s -SampleRateGSa 40 -CaptureDurationMs 1.0 -TimebaseDelayMs 1.2 -PushedTableJson "$s\lo_pushed_table.json"
```

**采样窗口**　`lo-eval` 默认跳过 1.2 ms 静默窗，在 CH2 以 **40 GSa/s** 采满 PRI 0 的 1.0 ms，共 40 Mpts，低于本机每路 50 Mpts 上限。40 GSa/s 是原生档位（160/4），高于 12–18 GHz 本振所需的 36 GSa/s，且是 200 MSa/s 的 200 倍。请求 64 GSa/s 可能被量化到 80 GSa/s，导致记录截断。改档时按实际采样率和可用存储深度核对时长。

**验收**　表内 `lo_result=0`，默认 10 个活动槽。`lo_eval_*.json` 中 `matchedCount=expectedCount=10`、`missingCount=extraCount=0`，`maxAbsErrUs≤0.5`、`maxRelErrUs≤0.05`，控制台打印 `LO_EVAL_PASS`。相对误差已去除公共偏置，同时查看 `rmsRelErrUs`。

`-PushedTableJson` 优先使用活动槽的量化起点，已含偏置。省略时按初距、交替频偏与调频斜率推算。`-CaptureMat` 读取离线波形，首点时间为 0 的离线记录按已截到 PRI 0 处理。无静默窗需另开模式 B 会话，使用 `dds -CycleMode single`、`dds-push`、稀疏外触发及 `lo-eval -TimebaseDelayMs 0`。`-SampleRateGSa` 可取 40、50、64、80、128、160。离线报告优先记录采集文件中的实际通道。

#### MATLAB 手动直采 1 ms 本振与时频/脉压对比

[`code/hil_lo_live_debug.m`](../code/hil_lo_live_debug.m)

手动采集一个 1 ms 射频合路本振周期（PRI 0），也可回放 `.mat` 或复用内存中的同一帧。查看局部时域波形、10–20 GHz 时频图和 8–22 GHz 分段功率谱（40 GSa/s 时仅 20 GHz 以内有效），直接核对 12.0–14.8 GHz（DAC1 第二奈奎斯特区）与 14.8–18.0 GHz（DAC0 第一奈奎斯特区）的平均功率及差值 `loBandDiffDb`（DAC1 − DAC0）。在全带脉压包络上对照实测峰与理想起始时延，用 `loDelayTable` 逐目标核对绝对误差和扣除公共偏置后的相对误差。

- `captureSource='live'` 默认直采，`'file'` 回放文件，`'workspace'` 复用工作区中的 `dsoCapture`。`sessionDir` 可填绝对路径或 `results/` 下的短目录名。脚本优先读取会话内的 `lo_pushed_table.json`，没有量化表时自动读取 `targets_truth.json`。
- 示波器默认 `dsoChannel=2`、`dsoSampleRateHz=40e9`、`dsoCaptureDurationSec=1e-3`（4000 万点）。`dsoTimebasePositionSec=1.2e-3` 跳过静默窗，单次突发无静默窗时设为 `0`。
- 触发默认 `dsoTriggerSource='AUX'`、`dsoTriggerSlope='NEG'`、`dsoTriggerLevelV=0.4`（背侧 AUX 负沿，0.4 V）。
- 4000 万点单精度波形约占 160 MB，默认 `enableSaveCapture=false`。需归档原始 `.mat` 时，在实采前设为 `true`。
- 默认 `enableSaveOutputs=false`，设为 `true` 导出 `lo_tf_spectrum.png`、`lo_pulse_compression_eval.png`、`lo_delay_table.csv` 和 `lo_band_power.csv`。指定会话后默认输出到 `uxr\lo_debug\<时间戳>`，重复导出遇到同名文件时另建时间戳子目录，不覆盖历史结果。

**桌面 MATLAB**　打开 `code/hil_lo_live_debug.m`，将 `sessionDir` 设为本轮会话路径，确认 `captureSource='live'`，按 `Ctrl+Enter` 依次运行第 1–4 节完成一帧实采。仅第 2 节的 `'live'` 分支连接示波器。

采完后可调脉压窗 `loWindowType`（`'hamming'`、`'hann'` 或 `'rect'`）、时延容差 `loAbsToleranceUs` 和 `loRelToleranceUs`、硬件时延 `loHardwareDelaySec`，以及时频窗起点 `stftStartUs` 和时长 `stftDurationUs`。工作区已有值优先，改值后选中赋值语句按 `F9`，再**只重跑第 3、4 节**，即可对比同一帧的结果，无需重采。

**SSH 无头实采并导出 PNG/CSV**　在服务器工程根目录用 Windows PowerShell 5.1 执行。沿用上面的 `$s`，一键自测时先将其设为打印的 `SESSION=` 右侧路径。

```powershell
& 'M:\Software\Matlab2026b\bin\matlab.exe' -batch "sessionDir='$s'; captureSource='live'; figVisible='off'; enableSaveOutputs=true; run('$PWD\code\hil_lo_live_debug.m')"
```

**SSH 离线回放已保存的 `.mat`**　设 `captureSource='file'`，脚本优先找 `lo_debug_ch2_*.mat`，只接受实际采样率高于 36 GSa/s 的记录，跳过 200 MSa/s 的 RV 文件。用 `captureMatPath` 指定绝对路径可回放历史 CH4 文件。

```powershell
& 'M:\Software\Matlab2026b\bin\matlab.exe' -batch "sessionDir='$s'; captureSource='file'; figVisible='off'; enableSaveOutputs=true; run('$PWD\code\hil_lo_live_debug.m')"
```

### 3. 匹配滤波机箱 `.2` 与三机箱联调

**停触发并关闭相关 RF 输出，将 `.1` 合路 RF 接回混频器 LO 口，将 `.3` RV 中频抽头接回示波器 CH2，核对 CH1 仍接拍频 −20 dB 抽头。** 恢复 AWG CH4 功分至 `.3` 和 `.2`，手动确认 COM23 偏压，DDS 配置完成前暂停 B12。此轮用 33.2 ms 的完整 `zxt4`。

推荐将前两项 `SESSION=` 的目录短名分别填入 [selftest_calibration.json](../bench/profiles/selftest_calibration.json) 的 `countSession`（`.3`）和 `ddsSession`（`.1`）。联调时只需指定这个文件，无需反复输入两个长目录名。

```powershell
.\bench\exp.ps1 run-preset -Preset selftest_hrrp -CalibrationJson .\bench\profiles\selftest_calibration.json
```

上例将第 4.4 节的距偏和本振校准值同时用于验包和采集。`selftest_hrrp` 两步的外推时间均为 `0`，不接受 `-DtSec`。需补偿帧内 `1.2 ms` 时用下方手工流程。已有自测报告须有布尔值 `passed=true`。未指定目录或自动校准时只有原始测量文件，按提示人工确认。单独传 `-CountSelfTestSession` 和 `-DdsSelfTestSession` 时只检查前置报告，缺报告会停止。

`-SkipPrereqCheck` 显式跳过前置检查。`-ColdBoot` 可重烧 `.3` 和 `.2`。仅在服务器远程桌面内直接打开的 PowerShell 中加 `-ShowGui`，SSH 保持默认无头模式。预设需保留 BIN，长时间观摩请按第 3.3 节单独运行 `capture start -DtSec 0.0012 -ShowGui -NoSaveBin -MaxCpiFrames 0`。

手动时先核验前两项。接收器可在收满后退出，中继须保留至 UXR 和 ILA 都完成。

```powershell
$s = (.\bench\exp.ps1 init -Mode A -Tag hrrp) -replace '^SESSION=', ''
.\bench\exp.ps1 preflight -Preset selftest_hrrp
# 冷启动时先执行 .\bench\exp.ps1 boot -Target all -Session $s
.\bench\exp.ps1 arm -Session $s
.\bench\exp.ps1 dds -Session $s
.\bench\exp.ps1 awg -Waveform zxt4 -Session $s
.\bench\exp.ps1 dryrun -MaxFrames 3 -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $s
.\bench\exp.ps1 capture start -MaxCpiFrames 20 -DtSec 0.0012 -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $s
.\bench\exp.ps1 capture wait -WithUxr -WithIla -AutoStop -Session $s
.\bench\exp.ps1 eval-single -Waveform zxt4 -Session $s
.\bench\exp.ps1 eval-latency -Session $s
```

`zxt4` 复合波形的 RV 段与间隙共占 `1.2 ms`，ISAR 首脉冲从 `t = 1.2 ms` 开始。单帧联调时，在 `capture start` 中传入 `-DtSec 0.0012`，中继将 `.3` 在 `t = 0` 测得的距离前推 `v × 1.2 ms`，供 `.1` 和 `.2` 使用，避免拍频整体偏高。暂不用自测校准文件时，两条命令均可去掉 `-CalibrationJson` 及其路径，沿用默认偏移或显式指定 `-RangeOffsetM`、`-LoOffsetUs`。

`capture wait` 自动读取上一行 `capture start` 设置的 `-MaxCpiFrames`，如需分步观察，仍可随时用 `capture status` 查看进度、`capture stop` 手动停采。

**验收**　`complete_cpi` 达到 `-MaxCpiFrames`（默认 20），无 LO 错误。`processing.isar.validCount` 覆盖全部目标，`eval_single` 有逐目标 2D NCC 与位移。有效图像只表示有可用信号，聚焦程度需对照预览图和基准 NCC，未设统一 NCC 分值门槛。`.2` 的 `processing start to MAC complete` 最大耗时不得超过 33.2 ms。

#### MATLAB 手动直采 32 ms 拍频与成像评估

[`code/hil_isar_live_debug.m`](../code/hil_isar_live_debug.m)

闭环中继开始下发表后，用示波器 CH1 观察去斜拍频。默认由背侧 AUX 下降沿 0.4 V 触发，按 **200 MSa/s 采集 33.3 ms**（666 万点），覆盖 1.2 ms 的 RV 段与间隙、32 ms ISAR 和 0.1 ms 余量。

- `sessionDir` 填联调会话绝对路径或 `results` 下短名。`captureSource='live'` 实采并默认保存 MAT，`'file'` 读取会话内最新 CH1 MAT（可用 `captureMatPath` 指定），`'workspace'` 复用工作区的 `dsoCapture`。
- `motionSource='auto'` 依次尝试 `'manifest'`（`frame_manifest.jsonl` 下发值）、`'rv_csv'`（`rv_frames.csv` 实测值）和 `'truth'`（场景真值）。可显式指定来源，用 `motionFrameIndex` 选对应帧，默认 `'last'`。清单已含中继距偏，勿用 `motionRangeOffsetM` 再补一次。
- `plotTargetIndex` 可取标量（默认 `1`）、向量（`1:10`、`[1 3 5]`）或 `'all'`。多目标时按网格绘制各目标的二维 ISAR 图。`plotRangeHalfWidthM=[]` 时，单目标显示完整距离轴，多目标按各自主峰 `±3 m` 放大。设为 `Inf` 显示全轴，正标量指定半宽（米）。只调显示参数时，重跑第 4 节即可。

**桌面 MATLAB**　按 `Ctrl+Enter` 依次运行第 1–4 节，只有第 2 节的 `'live'` 分支连接示波器。选中 `rcmcRadiusBins`、`phaseCompMode` 或 `motionRangeOffsetM` 的新赋值按 `F9`，**只重跑第 3、4 节**即可在同一帧上比较 HRRP、ISAR 图像与逐目标指标。

**SSH 无头导出**　在工程根目录将 `$s` 设为本轮 `SESSION=` 对应的路径。下面实采一帧，离线复算时改用 `captureSource='file'`。

```powershell
& 'M:\Software\Matlab2026b\bin\matlab.exe' -batch "sessionDir='$s'; captureSource='live'; motionSource='auto'; figVisible='off'; enableSaveOutputs=true; run('$PWD\code\hil_isar_live_debug.m')"
```

结果写入会话的 `uxr\isar_debug\<时间戳>`，包括 `isar_raw_hrrp.png`、`isar_image_eval.png`、`isar_metrics.csv` 和 `isar_motion_prior.csv`。

#### MATLAB 评估上位机 HRRP-UDP 矩阵（特显点补偿与 ISAR 成像）

[`code/hil_hrrp_udp_eval.m`](../code/hil_hrrp_udp_eval.m) 读取上位机保存的完整 CPI 帧（`32×1024×N`，脉冲×距离单元×目标），逐目标补偿相位、成像并评估聚焦质量。

- `sessionDir` 填会话绝对路径或 `results` 下短名。`binFile` 可直接指定 `.bin` 文件，留空时按 `binFrameIndex` 从会话的 `cpi_*.bin` 中选帧。默认 `'last'` 取最新完整帧，正整数按写入时间从早到晚计数，从 1 开始。
- 默认用 `phaseCompMode='VARIANCE_UNIT'` 做特显点补偿，设为 `'NONE'` 可对比未补偿结果。特显点最低平均功率 `phaseMinPowerDb` 默认相对最强格 `-6` dB，方差诊断门限 `phaseThreshold` 默认 `0.12`（超限仍补偿），方位窗 `windowType` 默认 `'NO'`（不加窗）。
- `plotTargetIndex` 可取 `1`、`1:10`、`[1 3 5]` 或 `'all'`。`plotRangeHalfWidthM=[]` 时单目标显示全轴，多目标网格按各自主峰 `±3 m` 放大。`Inf` 显示全轴，正标量指定半宽（米）。缩放仅作用于二维 ISAR 图。

**桌面 MATLAB**　脚本沿用工作区变量，从直采脚本切换时建议使用新工作区。设置 `sessionDir` 后按 `Ctrl+Enter` 逐节运行第 1–4 节。选中新赋值按 `F9`，同帧改补偿或窗函数只重跑第 3、4 节，仅改显示只重跑第 4 节。

**SSH 无头导出**　在工程根目录沿用本轮会话 `$s`。下例适用于 10 目标帧，目标数不足 10 时改用 `plotTargetIndex='all'`。

```powershell
& 'M:\Software\Matlab2026b\bin\matlab.exe' -batch "sessionDir='$s'; plotTargetIndex=1:10; figVisible='off'; enableSaveOutputs=true; run('$PWD\code\hil_hrrp_udp_eval.m')"
```

脚本默认不保存结果。上例将结果写入会话的 `hrrp_eval\<时间戳>`，包括 `hrrp_profile.png`、`hrrp_isar_eval.png` 和全帧逐目标指标 `hrrp_isar_metrics.csv`。

### 时延结果怎么读

`eval-latency` 可在停采后重复执行。核对 `latency_summary.json` 中的 `sources`、`missing`、`invalid_rows`。联调通过需要下表四类数据，`.3` 的 ILA 可选。各段测量起点不同，不直接相加。

| 字段 | 来源和口径 |
|---|---|
| `proc_latency_us` | `rv_error_summary.json` 的板内处理时延。停采未写出汇总时从同次 `rv_frames.jsonl` 补算。仅无正式采集日志时回退最新干跑目录 |
| `host` | `frame_manifest.jsonl` 内按行先做整数纳秒差，再换算 µs。包括 RV 接收到 HRRP 发出、LO 发出、LO 应答，以及 LO 发出至应答 |
| `ila` | `hrrp_ms` 按阶段汇总最新 `ila\*_timing.csv` 的有效记录，`count` 保留同会话的 count 解码结果 |
| `hrrp` | `hrrp_frames.jsonl` 中完整帧重组完成的首末时间戳、帧数与 `arrival_dt_ms` 间隔。该时间戳不能代表第一个 UDP 分片的到达时刻 |

## 3. 冷启动与板卡配置

### 3.1 人工确认和烧录

1. 暂停 AWG 输出和 B12 触发，按第 1 节核对接线、参考时钟和供电。`.1` 插好正确的 SD 卡，选择 SD 启动，上电等 **5–10 s**。不要对 `.1` 做 JTAG 下载。
2. 确认 `.2` 偏压板拨码在手动模式，人工调好并确认偏置点。释放 COM11、COM21 的串口监视器。
3. 仅冷启动时执行 `boot`。默认按会话选 `.2` 镜像，Mode A → `fixg5_d2`，Mode B → `dly_d3`。也可用 `-Image fixg5_d2|dly_d3|6us_d1` 指定其中一套。已确认初始化正常且镜像匹配时直接查状态。

```powershell
# 三机箱按模式依次烧录 .3 和 .2
.\bench\exp.ps1 boot -Target all -Session $s
```

若只烧录 `.2`，改用下行（以第 3.4 节的 6 µs 回放为例）。

```powershell
.\bench\exp.ps1 boot -Target hrrp -Image 6us_d1 -Session $s
```

`-Image` 只覆盖本次的 `.2` 镜像，不改变会话模式。后续 `arm`、`ila` 和 `fft-scale` 读写板卡时也要选同一镜像以匹配 LTX。`6us_d1` 烧录通过后转第 3.4 节，跳过第 3.2 节。需要抓取板内时延时用 `.\bench\exp.ps1 ila -Target hrrp -Image 6us_d1 -Session $s`。

`boot` 下载 BIT 并执行 FSBL、初始化 ELF。`logs` 下保存 XSCT 和 UART 日志。默认 `-BootSettleSec 15`、`-UartWatchSec 65`，后者须大于前者。

| 板卡 | 继续条件 |
|---|---|
| `.3` / COM11 | XSCT 有 `COUNT_PS_INIT_LAUNCH_PASS`，LMK 双 PLL 锁定，UART 有 `Successfully ran MTS Example`，终端显示 `count boot PASS` |
| `.2` / COM21 | 同一 XSCT 成功标志，UART 有 `PL_UDP_INIT_READY`、`TileState=0x0F`，核对 ADC0/1 最终状态，无 `ERROR expected TileState`，终端显示 `hrrp boot PASS` |

如需开启 `.3` 自动偏压锁定，单独执行下行。预设不代做偏压操作。

```powershell
.\bench\exp.ps1 bias start
```

### 3.2 读状态、使能与 DDS 装表

冷启动排障先只读，再正式使能。`-StatusOnly` 允许尚未使能或 ARP 未就绪，仅供诊断。

```powershell
.\bench\exp.ps1 arm -StatusOnly -Session $s
.\bench\exp.ps1 arm -Session $s
```

- `arm` 自动给 `.2` 绑定同模式 LTX，**不带 `-program`**。`.3` 默认 `-Samples 240000`，查 `udp_link_up=1`、`udp_configured=1`、`udp_cfg_fault=0`、`ARP_peer_ready=1`。
- `.2` 默认 `-DelayUs 1200`，查 DDR 就绪值 3、`enabled=1`、`host_mode=1`、`delay_us=1200`。模式 A 再核对 `rcmc_radius` 与 `effective_radius` 一致。两板均应显示 `VIO + ARP PASS`，邻居 MAC 对照第 1 节。原始读回见 `logs\*_arm_*.log`。

**再次确认 B12 已停且 UDP 12000 空闲。** `dds` 只打印暂停提示，需操作员实际停触发。

```powershell
.\bench\exp.ps1 dds -SilenceMs 1.2 -Subframes 32 -Session $s
```

默认装载 `DdsRoot` 下的 `build\compress_20261207_232359\chassis18_H.mat`，按模式设置静默窗和周期。查 `logs\result_dds_*.json` 中 `digitalDac=1`、`rfReady=1`、`rfFault=0`、`configured=1` 及 `burstStatus`。看到 `DDS_COLDBOOT_CONFIG_PASS` 且 MATLAB 退出后，才恢复相应回放。

### 3.3 在线调节三路 FFT 缩放

采集中用 `fft-scale`，不停触发、不改网络。`arm` 用于初始化，只写显式传入的缩放项，**省略三路参数不会覆盖已设值**。只有冷启动 `boot` 重烧 BIT 才自动恢复上电默认值。

#### 选镜像、读状态和调参

```powershell
.\bench\exp.ps1 fft-scale -Session $s
```

默认进入交互向导，也可显式加 `-Interactive`。按板上 BIT 选 `1`（`fixg5_d2`）、`2`（`dly_d3`）、`3`（`6us_d1`），回车沿用模式默认值。传入 `-Image` 可跳过选镜像。

- `[S]` 刷新状态，`[W]` 依次修改三路，回车保留该路。`6us_d1` 写入后等 50 ms 让旧 CPI 结束，再清零并观察 250 ms 后复读。旧版写入后直接复读，不清零。
- `[C]` 清零溢出并复读（仅 `6us_d1`），`[G]` 快采并评估 ISAR，`[M]` 运行 MATLAB 精细评估，`[Q]` 退出。

**非交互单行**　下例仅用于 `6us_d1`。先读状态，若仅 G6 FFT 溢出，再执行第二行增加 1 bit 右移。每轮只改一路，保存原值以便回退。

```powershell
.\bench\exp.ps1 fft-scale -Image 6us_d1 -StatusOnly -Session $s
.\bench\exp.ps1 fft-scale -Image 6us_d1 -RcmcFftScale +1 -ClearOverflow -WatchMs 250 -Session $s
```

| PowerShell 参数 | 对应核 | `fixg5_d2` / `dly_d3` 默认值 | `6us_d1` 默认值 |
|---|---|---|---|
| `-RangeFftScale` | G4 距离 FFT，lane 0/1 共用 | `0x6AAA`（32768 点） | `0x0AAA`（4096 点，取低 12 位） |
| `-RcmcFftScale` | G6 RCMC 正向 FFT，2048 点 | `0x000` | `0x000` |
| `-RcmcIfftScale` | G6 RCMC 逆向 IFFT，2048 点 | `0x2AA` | `0x2AA` |

**XFFT 右移规则**　从最低位开始，每 2 bit 编码一级，第 0 级取 `[1:0]`。`00/01/10/11` 分别右移 0/1/2/3 bit，各级相加得到总右移量。例如 `0x2AA` 从第 0 级起为 `[2,2,2,2,2,0]`，合计 10 bit。

绝对值可用 `0x` 十六进制或纯数字十进制。`fft-scale` 的 `+N/-N` 按当前**总右移量**增减，增加从输入端开始，减少从末级开始。32768 / 4096 / 2048 点的相对调节上限依次为 15 / 12 / 11 bit。

**按镜像判读溢出**

- `6us_d1` 读 VIO `probe_in4[9:5]`。位 5、6、7、8 依次为 G4 lane 0、G4 lane 1、G6 FFT、G6 IFFT，任一为 1 即 `overflow_detected=1`，可用 `-FailOnOverflow` 让命令在溢出时报错。位 9 是 G9 总错误锁存，须单独排查。`-ClearOverflow` 也清触发和主机参数粘滞状态。`-WatchMs 250` 等待 250 ms 后读一次，确认期间有新 CPI。`HRRP_FFT_SCALE_PASS` 只表示脚本执行成功。
- `fixg5_d2` / `dly_d3` 可调缩放，读状态自动带 Tcl `-check_ila`（PowerShell 可显式加 `-CheckIla`）。`isar_status[48]` 只报汇总错误，无法逐核定位或在线清零。`unknown` 不能视为无溢出，勿并发抓取同一 ILA。

#### 改完直接看 ISAR

**无需重跑 `init`、`arm`、`dds`、`awg`。** 三机箱连续回放时保持本会话的 `relay` 运行，持续给 `.2` 下发参数。上位机模式下 4 级 FIFO 为空时，`.2` 会忽略触发。以下两种接收方式二选一。

**桌面实时刷新**　用下列命令启动持续采集，返回提示符后可在原窗口运行 `fft-scale` 调参。新值从下一个 CPI 生效，窗口随完整帧刷新（帧周期约 33 ms）。此时 viewer 占用 UDP 12001，勿同时快采。

**必须在服务器远程桌面内直接打开的 PowerShell 窗口中运行 `-ShowGui`。不要在 VS Code Remote-SSH 终端里启动，Windows Session 0 隔离会使 GUI 窗口不可见。不加 `-NoSaveBin` 时，viewer 默认保存 BIN，约按 78 MB/s（4.7 GB/min）持续写盘，容易占满存储。**

```powershell
.\bench\exp.ps1 capture start -ShowGui -NoSaveBin -MaxCpiFrames 0 -DtSec 0.0012 -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $s
```

`-NoSaveBin` 仅适用于 `capture start` 的默认 `-Receiver viewer` 和 `fft-scale` 快采。它向 viewer 传 `--no-save-bin`，仍会写日志，可用 `-SavePng` 另存图像。`run-preset` 不接受 `-NoSaveBin`。

`capture wait` 和 `complete_cpi` 按落盘的 `cpi_*.bin` 计数。无 BIN 时看窗口或接收器日志中的 `ISAR_TIMING`，观摩结束用 `capture stop -Session $s` 停采。

**SSH 无头快采**　在工程根目录打开**一个 PowerShell 窗口**，依次执行以下 **4 步**。`capture start` 在后台启动接收器和 `relay`，两者就绪后就返回命令提示符。**第 2 步和第 3 步之间不要运行 `capture stop`。**

**若本会话已在持续采集**，沿用原 `$s`，跳过第 1、2 步。用 `.\bench\exp.ps1 capture stop -Service receiver -Session $s` 仅停接收器，释放 UDP 12001 并保留 `relay`，然后从第 3 步继续。

```powershell
# 1. 建新会话
$s = (.\bench\exp.ps1 init -Mode A -Tag fft) -replace '^SESSION=', ''

# 2. 后台启动 relay 和接收器。接收器收满 1 帧后自动退出并释放 UDP 12001。
#    relay 继续给 .2 下发参数，此时不要运行 capture stop。
.\bench\exp.ps1 capture start -MaxCpiFrames 1 -DtSec 0.0012 -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $s

# 3. 等约 1 秒，在同一窗口进入向导。循环按 [W] 改缩放 → [G] 快采 3 帧看 OpenCL 指标和 PNG。
#    可按 [M] 做 MATLAB 精评，全部调完按 [Q] 退出。
.\bench\exp.ps1 fft-scale -Session $s

# 4. 退出向导后，最后再停止后台 relay
.\bench\exp.ps1 capture stop -Session $s
```

不使用校准文件时，桌面和 SSH 示例都可去掉 `-CalibrationJson` 及其后的文件路径。

**另开第二个窗口跟踪同一会话（可选）**　桌面观摩或分屏调参时，在新窗口进入同一工程根目录。若未再执行 `init` 或 `run-preset`，可直接省略 `-Session $s`，脚本会读取 `results\.current_session`。也可先运行 `$s = (Get-Content .\results\.current_session -Raw).Trim()` 恢复 `$s`，再用 `-Session $s` 固定会话。

**非交互快采**　用下列任一行替代第 3 步，调完仍执行第 4 步。第一行只看 OpenCL 指标和 PNG，不保存快照 BIN。第二行保留 BIN 并做 MATLAB 16 列精评。

```powershell
.\bench\exp.ps1 fft-scale -GrabFrames 3 -NoSaveBin -SavePng -ComputeBackend opencl -Session $s
.\bench\exp.ps1 fft-scale -GrabFrames 3 -SavePng -ComputeBackend opencl -RunMatlabEval -Session $s
```

向导中 `[G]` 可采 1–1000 帧，默认采 3 帧并存 PNG。若只看指标和 PNG，第 3 步可用 `.\bench\exp.ps1 fft-scale -Interactive -NoSaveBin -ComputeBackend opencl -Session $s`。省略 `-ComputeBackend opencl` 时默认 `auto`，可回退 CPU。

终端显示最后一个完整 CPI 的逐目标信噪比、熵等指标，`viewer.log` 和 PNG 存入 `$s\fft_scale_snap_<yyyyMMdd_HHmmssfff>_<8位随机串>`。连续来帧时，默认 10 目标快采 3 帧预计不到 1 秒。

**MATLAB 16 列精评**　对快照做精评时，`[M]` 需要 `[G]` 保存的 BIN，启动向导时请勿加 `-NoSaveBin`。非交互模式下 `-NoSaveBin` 需要正数 `-GrabFrames`，不能同时加 `-RunMatlabEval`。

精评在快照的 `hrrp_eval\<时间戳>` 下导出 `hrrp_isar_metrics.csv` 和两张图。单独运行 `.\bench\exp.ps1 fft-scale -RunMatlabEval -Session $s` 取会话根目录最新完整 CPI，不会自动搜索快照子目录。

### 3.4 双机箱宽带回放

**离线验证已通过，新增在线调参与双机箱流程尚未真机上板实测。** 本节直接用已知目标初距和径向速度，免 `.3` 测速测距。按[完整指南第 12 节](THREE_CHASSIS_END_TO_END_EXPERIMENT_GUIDE.md#第-12-节-双机箱宽带回放)准备回放源、固件和触发，跳过 `boot -Target all`、常规 `arm`、`dds`、`dryrun` 和 `capture start`。

1. **匹配波形。** 6 µs / 10–18 GHz 回波与 4.5 µs / 12–18 GHz 本振的斜率均为 1333.33 MHz/µs。回波扫到 12 GHz 的时刻为到达后 +1.5 µs。推荐 +50 MHz 偏置，实际本振相对起点为 +1.4625 µs，由 Python 自动计算。200 MS/s 下 4096 点 FFT 截取 1024 个 bin，距离窗宽 5.625 m。
2. **准备 `.1`。** 暂停 B12，沿用 SD 卡固件，无需重编。MATLAB 侧仅把 `compileChassis18` 的脉宽配置为 4.5 µs，再装载波形与标定表。纯 ISAR 单次触发可选 `setBurstMode(true)` 配 `--lo-mode burst`。步进本振用 `step2x10`，若保留 1.2 ms 静默窗，须让 B12 提前相应时间。两种方式的 AWG CH4 都对齐 ISAR 起点。退出 MATLAB 释放 12000。
3. **初始化 `.2`。** 暂停触发，手动调偏，勿向 COM23 发命令。第一行仅冷启动时执行，已按第 3.1 节烧好 `6us_d1` 可跳过。核对 XSCT、COM21 和 `hrrp boot PASS` 后再执行第二行。

```powershell
.\bench\exp.ps1 boot -Target hrrp -Image 6us_d1 -Session $s
.\bench\exp.ps1 arm -Target hrrp -Image 6us_d1 -DelayUs 0 -BiasKhz 50000 -RcmcRadius 80 -RangeFftScale 0x0AAA -RcmcFftScale 0x000 -RcmcIfftScale 0x2AA -ClearOverflow -Session $s
```

`arm -Image 6us_d1` 调用 `hrrp_board_arm.tcl`，默认延时 0 µs、16 槽统一偏频 50000 kHz、半径 80 bin。上例显式写入三路缩放并清零。核对 `ready=3`、`host_mode=1`、`ARP_peer_ready=1`、`effective_radius=80` 和缩放回读。`delay_us=0 enabled=0` 表示延迟门旁路。

**先离线预演推表。** 下面用内置十目标检查步进本振报文，重复两帧的间隔仅作打包示例。每次用新目录。

```powershell
$cfg = Import-PowerShellDataFile .\bench\profiles\amd495_default.psd1
$plan = ".\results\plan_6us_$(Get-Date -Format 'yyyyMMdd_HHmmss_fff')"
& $cfg.Python "$($cfg.FpgaRoot)\repo\script\rv_hrrp_host_relay.py" --push-rv default10 --push-to both `
    --waveform-profile 6us_8ghz_lo4p5us --lo-mode step2x10 `
    --lo-bind 192.168.10.100 --lo-local-port 12000 --lo-sync-status --lo-relock-first `
    --push-frames 2 --push-period-ms 32 --dry-run --output $plan
Get-Content -Encoding UTF8 -Raw "$plan\rv_push_summary.json" | ConvertFrom-Json
```

- `--push-rv` 也可指定已有真值 JSON，按回放源填写 `R0_m`、`v_radial_mps`。不监听 12002，不带 `--dt-sec`、`--epoch-schedule` 或 `--rv-truth`。检查预演摘要中 `dry_run=true`、`lo_delays_us`、`lo_ticks_per_pulse`、`hrrp_frame_ids`，首目标 10050 m 应为 68.4625 µs。
- `--push-to both` 先向 `.1` 推一张表并等 ACK，再给 `.2` 发参数。`lo` 只发本振表，`hrrp` 只发距离和速度（去掉 `--lo-*`）。`--push-frames` 默认 1，仅重复相同的 HRRP 参数并递增帧号。`--push-period-ms` 默认 0，超过 4 帧时必须为正，按实际触发消耗速度设置。
- **实推**先按完整指南第 7 节窗口 1 单独启动接收器。确认目标文件、出波模式、帧数和间隔匹配，单次触发只推 1 帧。去掉 `--dry-run`，换新 `--output`。确认 `RV_PUSH_PASS`、`lo_result=0` 和发送帧数后再给触发。`.2` 无 ACK，须查完整 CPI、参数拒收及第 3.3 节溢出位。收尾时在接收窗口按 `Ctrl+C`，按第 7 节停输出。

**离线复核**　在 RV 工程根目录运行 MATLAB `startup_project; summary = sim_verify_6us_partial_lo();`（[入口](../code/sim_verify_6us_partial_lo.m)），核对 `partial_moving_q400_4096` 的有效带宽 6 GHz、距离窗 5.625 m。10 m/s 低速用例与 `default10` 的高速打包示例分开评估。

## 4. RV 平均误差检查与链路时延校准

### 4.1 用同一初始历元做基准

以下两种上传方式任选一种。`zxt4` 为四散射点模型，`rcs10` 为 RCS 查表模型。两者均连续重播同一个 `t=0` 帧，目标数量取会话真值。加 `-Background` 后台上传，省略时前台等待。

```powershell
.\bench\exp.ps1 awg -Waveform zxt4 -Session $s
```

使用 RCS 模型并在后台上传时改用下行。

```powershell
.\bench\exp.ps1 awg -Waveform rcs10 -Background -Session $s
```

后台上传先按第 5.1 节查 `awg` 日志。确认 `AWG_TX_DONE`、`logs\result_awg_*.json` 中的目标数、电平和点数，再验包。本步 `dryrun` 固定用 `-DtSec 0`，只核对 `.3` 在 `t=0` 的测速测距与真值，不下发本振。第 5.1 节手工采集要补偿同帧 RV 到 ISAR 的 `1.2 ms`，传 `-DtSec 0.0012`。

```powershell
.\bench\exp.ps1 dryrun -MaxFrames 3 -DtSec 0 -RvMatchGateM 500 -RvErrorInterval 1 -Session $s
.\bench\exp.ps1 rv-error -Session $s
```

| 步骤 | 实际动作与判据 |
|---|---|
| `dryrun` | 实收 `.3` 的 RV 并检查打包，不向 `.1`、`.2` 转发。默认 3 帧。看 `Passed=True`、`frames=3` 和末条 `rv_frame_id`，`invalid`、`stale`、`skipped`、`hrrp_sent`、`lo_sent`、`lo_errors` 均应为 0。验包通过仍需看匹配数 |
| `rv-error` | 仅读 CSV，不开套接字。优先读 `$s\rv_frames.csv`，没有才读最近修改的 `dryrun_*\rv_frames.csv`。摘要默认写 CSV 同级 `rv_error_summary.json`，重名则转存 `logs\rv_error_summary_时间戳.json`。`-JsonOut` 必须指向新文件 |

自定义 1–10 个目标时，若 `init` 已归档对应真值，直接用上两行。需要显式指定时用下例，确保文件与发射波形一致。在已有正式采集的会话中，复算验包数据时用 `-RvCsv` 指定那一轮的文件。

```powershell
.\bench\exp.ps1 dryrun -TargetsJson .\motion.json -MaxFrames 3 -Session $s
$check = Get-ChildItem -LiteralPath $s -Directory -Filter 'dryrun_*' | Sort-Object Name -Descending | Select-Object -First 1
.\bench\exp.ps1 rv-error -RvCsv "$($check.FullName)\rv_frames.csv" -TargetsJson .\motion.json -Session $s
```

### 4.2 读懂 `RV_ERR_SUMMARY`

在 `dryrun_*\relay.log` 和中继输出中，`RV_ERR` 是单帧，`RV_ERR_SUMMARY` 是汇总。默认距离门限 `-RvMatchGateM 500`（m，允许 0）。逐帧在门内按绝对距离差从小到大一对一匹配，所有匹配对等权，`std` 为总体标准差。验包和离线默认每帧打印，正式采集每 10 帧打印。在线可用 `-RvErrorInterval` 设正整数间隔，`-NoRvError` 关闭统计。

| 输出 | 含义与判断 |
|---|---|
| `frames`、`matched`、`measured` | `matched` 为配对数 / 各帧真值总数。默认 10 目标、3 帧全匹配为 `30/30`。零匹配时无校准建议，先查场景与历元 |
| `mean_dR` / `mean_dv` | 原始实测减 `t=0` 真值，单位 m / m/s。先看匹配覆盖和离散程度。时延补偿不改变测速值 |
| `equiv_delay` | 双程等效时延，`2 × mean_dR / 3e8 × 1e6` µs，即 `mean_dR / 150`。正值表示测距偏远 |

JSON 中对应的三个字段为 `mean_range_err_m`、`mean_vel_err_mps`、`equiv_delay_err_us`。先看 `matched_count`，无匹配时均值和校准建议为 `null`。

> **只用固定初始历元定标。** 中继对比原始 RV，偏移参数不会改变这组误差。多帧运动会进入差值，不能把整段均值当链路时延，也不要反复累加建议值。

### 4.3 同一误差只补一次

[服务器配置](../bench/profiles/amd495_default.psd1)给 `exp.ps1` 的默认组合为 `-RangeOffsetM -90 -LoOffsetUs -0.095`。直接调用 Python 中继时，这两个偏移默认均为 0。按误差来源选一条路线。

| 用途 | PowerShell / 中继参数 | 取值方法 |
|---|---|---|
| HRRP 与 LO 共同距偏 | `-RangeOffsetM` / `--range-offset-m` | 用 `suggest_range_offset_m`（即 `−mean_dR`）**直接替换旧距偏**，保留正负号。中继先修正预测距离，`.2` 参数与 `.1` LO 起点同时受影响。保留独立确认的 LO 微调 |
| 仅改 LO 起点 | `-LoOffsetUs` / `--lo-offset-us` | 中继的 LO 单独校准建议以 **`-RangeOffsetM 0`** 为前提，`suggest_lo_offset_us` 为当前 LO 偏移减 `equiv_delay`。HRRP 距离不随此参数改变 |

例如 `mean_dR=+90 m` 对应 `+0.6000 µs`。若当前 LO 偏移为 `-0.095 µs`，共同校准用 `-RangeOffsetM -90 -LoOffsetUs -0.095`，仅校 LO 才用 `-RangeOffsetM 0 -LoOffsetUs -0.695`。**禁止组合 `-90` 与 `-0.695` 重复扣除这 0.6 µs。**

`rv-error` 只给建议，不回写配置。后续命令可显式传入偏移或按第 4.4 节自动换算，离线复算也传当轮值。共同距偏确定后，仅用独立的拍频和图像残差微调 LO，见第 5.3 节。

### 4.4 用前两机箱自测结果自动校准

`dryrun`、`capture start` 和 `run-preset` 的 `selftest_hrrp`、`single_zxt4`、`single_rcs10`、`multiframe` 均可用 `-CalibrationJson` 自动启用校准。`countSession` 和 `ddsSession` 至少填一项，支持 `-SessionRoot` 下的短目录名或绝对路径。先用 `-DryRun` 读取真实结果，核对 `AUTO_CAL` 中的配置文件、报告来源、公式和生效值。

```powershell
.\bench\exp.ps1 dryrun -Session $s -CalibrationJson .\bench\profiles\selftest_calibration.json -DryRun
```

`-CountSelfTestSession` 和 `-DdsSelfTestSession` 可逐项覆盖 JSON 中的目录。不用 JSON 时，仍可用 `-AutoCalibrate` 加其中一个或两个目录。

- `.3` 优先读 `selftest_count_result.json` 的 `rv`，否则取最新的 `dryrun_*\rv_error_summary.json`。`RangeOffsetM` 直接采用 `suggest_range_offset_m`，缺字段时取 `-range_err_m.mean`。
- `.1` 优先读 `selftest_dds_result.json` 的 `lo`，否则取最新的 `lo_eval_*.json`。`LoOffsetUs = -commonOffsetUs`，仅补偿硬件公共时延。中继已将 `.3` 距偏用于 HRRP 和 LO，**不要再扣一次等效时延**。
- 例如距偏建议为 `-32.55 m`、公共时延为 `0.141 µs` 时，结果为 `-RangeOffsetM -32.55 -LoOffsetUs -0.141`。显式参数逐项优先，追加 `-LoOffsetUs -0.2` 只替换 LO。未提供自测的另一侧沿用显式值或配置默认值。

分步执行时，验包和采集各自传入同一组校准参数。预设只换算一次，两步共用生效值。

## 5. 场景一 · 单帧闭环与参考评估（P0-1 / P0-2）

### 5.1 启动并监看实时特显点 ISAR

沿用第 4 节验包通过的会话、自测校准文件和 `zxt4` 连续波形。`capture start` 的 `-DtSec` 默认为 `0`，仅做零外推基线对比或纯链路联测时保留该值。手工传 `-DtSec 0.0012` 将 RV 测距结果外推 1.2 ms 至 ISAR 首脉冲，采集 20 个完整 CPI 供第 5.2 节评估。需要手动调整时，可用 `-RangeOffsetM`、`-LoOffsetUs` 逐项覆盖校准值。

```powershell
.\bench\exp.ps1 capture start -DtSec 0.0012 -MaxCpiFrames 20 -ComputeBackend auto -ViewerPhaseComp dominant -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $s
```

先启动接收器（`READY HRRP`），再启动中继（`READY RV`）。首轮转发自动重新锁定 LO。默认情况下，接收器先写完整 `cpi_*.bin` 和 `hrrp_frames.jsonl`，独立进程读取已关闭的 BIN 成像。

实采中继自动带 `--drop-stale-backlog --high-priority`，积压时丢弃过时的 RV 参数并尝试提高进程优先级。核对服务器上的 `rv_hrrp_host_relay.py` 已支持这两个选项。清单中 `status=dropped_backlog` 表示该帧已被更新的 RV 帧取代。验包子命令 `dryrun` 使用 `--dry-run`，不加这两个选项。`capture start -DryRun` 会预览完整实采命令。

| `capture start` 选项 | 对应 viewer 行为 |
|---|---|
| `-Receiver viewer`（默认） | 默认传 `--no-gui`。Python 的 `--isar-render` 默认开启，SSH 下输出成像指标，无弹窗 |
| `-ShowGui` | 须在服务器远程桌面内直接打开的 PowerShell 中运行。SSH 保留默认 `--no-gui`。与 `-Receiver udp`、`-NoIsarRender` 互斥 |
| `-NoSaveBin` | viewer 默认保存 BIN。长时间观摩用 `-ShowGui -NoSaveBin -MaxCpiFrames 0`，可另加 `-SavePng` 存图。预设不支持 `-NoSaveBin` |
| `-ViewerPhaseComp dominant` / `none` | `--phase-comp` 默认 `dominant` 做特显点补偿，`none` 保留成像并关闭该补偿 |
| `-ComputeBackend auto` / `opencl` / `cpu` | `--compute-backend` 默认先试 OpenCL GPU，`auto` 遇 OpenCL 错误可回退 CPU。显式 `opencl` 失败会报错，`cpu` 强制走 CPU |
| `-SavePng` | 额外用 Matplotlib 保存处理到的图像，默认关闭 |
| `-NoIsarRender` | 传 `--no-isar-render`，高速纯落盘，不启动成像进程，与 `-SavePng` 互斥 |
| `-MaxCpiFrames` / `-MaxRvFrames` | 分别限制 viewer 的完整 CPI 数和中继的 RV 帧数。手工启动时均默认 0，即不限。`-MaxCpiFrames` 达标不会停中继 |

需要改变采集方式时，**在新会话中**选用下列一种方式。`-Receiver udp` 不接受 viewer 成像参数，也不能在手工启动时指定 `-MaxCpiFrames`。

**桌面实时查看**　在服务器远程桌面新开系统自带的 Windows PowerShell，进入 RV 工程根目录。若默认执行策略为 `Restricted`，会拦截 `.ps1` 脚本。先用 `Process` 仅放行当前进程，如需对当前用户持续生效，可将 `Process` 换成 `CurrentUser`。若旧会话的 `relay` 仍在运行，先用 `capture stop -Session <旧会话路径>` 释放端口。

**分步执行，观摩结束后再执行第 4 步。** 持续查看用 `-MaxCpiFrames 0 -NoSaveBin`，不写 `cpi_*.bin`，仍保留日志。如需保存 20 帧供第 5.2 节评估，去掉 `-NoSaveBin` 并改用 `-MaxCpiFrames 20`，采满后按第 5.2 节保留中继并完成采集，再停采。第 4.4 节列出的四种预设也可加 `-ShowGui`。

```powershell
# 1. 新开的服务器远程桌面 PowerShell 窗口先放行脚本执行策略
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass

# 2. 若旧会话的 relay 仍在运行，先执行 .\bench\exp.ps1 capture stop -Session <旧会话路径> 释放端口

# 3. 建新会话并开启零落盘实时刷新窗口（持续刷新，不占硬盘）
$s = (.\bench\exp.ps1 init -Mode A -Tag gui) -replace '^SESSION=', ''
.\bench\exp.ps1 capture start -Receiver viewer -ShowGui -NoSaveBin -MaxCpiFrames 0 -DtSec 0.0012 -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $s

# 4. 观摩结束后停采
.\bench\exp.ps1 capture stop -Session $s
```

强制 OpenCL，做特显点补偿并存图。

```powershell
.\bench\exp.ps1 capture start -ComputeBackend opencl -ViewerPhaseComp dominant -SavePng -MaxCpiFrames 20 -DtSec 0.0012 -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $s
```

强制 CPU，并关闭实时相位补偿。

```powershell
.\bench\exp.ps1 capture start -ComputeBackend cpu -ViewerPhaseComp none -MaxCpiFrames 20 -DtSec 0.0012 -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $s
```

只写 BIN 和日志。

```powershell
.\bench\exp.ps1 capture start -NoIsarRender -MaxCpiFrames 20 -DtSec 0.0012 -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $s
```

按需查看状态和日志。`awg` 仅用于本会话托管的后台上传。`-Follow` 持续读取时按 Ctrl+C 结束查看。

```powershell
.\bench\exp.ps1 capture status -Session $s
.\bench\exp.ps1 capture logs -Service receiver -Tail 50 -Session $s
.\bench\exp.ps1 capture logs -Service receiver -Stream stderr -Tail 30 -Session $s
.\bench\exp.ps1 capture logs -Service relay -Tail 30 -Session $s
.\bench\exp.ps1 capture logs -Service awg -Tail 30 -Session $s
```

看 `complete_cpi` 增长、`rv_frame_id` 推进、`lo_error=0` 和 `invalid_rows=0`。在 receiver 日志核实 `ISAR backend=opencl`、设备名和 `phase_comp=dominant`。AMD 服务器 Radeon 8065S（`gfx1151`）的台架实测参考为 10 目标纯计算约 **22 ms < 33.2 ms**。实际后端和耗时以本轮 `ISAR_TIMING` 为准，见第 7 节。

### 5.2 P0-1 · 保留中继抓 ILA / UXR，再做单帧评估

等 `complete_cpi` 达到 20，优先让限帧 viewer 自行完成。若接收器仍在运行且已完成所需落盘，先仅停接收器。**保持 AWG 连续播放及 relay 运行**，直至两项采集完成。

```powershell
.\bench\exp.ps1 capture stop -Service receiver -Session $s
.\bench\exp.ps1 capture status -Session $s
.\bench\exp.ps1 ila -TimeoutSec 120 -Session $s
.\bench\exp.ps1 uxr -Channels CH1,CH2 -Assess -Waveform zxt4 -Session $s
.\bench\exp.ps1 capture stop -Service all -Session $s
.\bench\exp.ps1 eval-single -BinIndex last -Waveform zxt4 -PhaseComp auto -Session $s
```

| 产物 | 查什么 |
|---|---|
| `ila\*_timing.csv` | `processing start to MAC complete` 必须有有效记录。脚本打印的余量为 33.2 ms 减该段用时 |
| `uxr\*.mat`、`uxr\*.json` | 200 MSa/s 依次采 CH1 33.3 ms、CH2 1.3 ms，各含 0.1 ms 余量。`-Assess` 统计 CH1 的 32 个 ISAR 脉冲和 CH2 的 1.2 ms RV 整段。`complete` 计 SNR ≥ 25 dB 的段数，同时看 `minSnrDb`、`peakHz` 和 `passed` |
| `eval_single` 下 CSV、JSON、PNG | `EVAL_SINGLE_DONE` 后按 `truthId` 对照，`targetId` 为实测零基槽。全检按初距排序匹配，漏检按最近初距，缺描述符按配置顺序。用会话真值生成参考，基础 MATLAB 的 FFT 二维归一化循环互相关（2D NCC）无需图像处理工具箱 |
| 单帧指标 | `ncc` 为相关峰值，`shiftRgBins`、`shiftAzBins` 为实测相对参考的有符号距离、方位偏移。`alignRgBins`、`alignAzBins` 才是对实测图施加的循环移位 |

`-BinIndex last` 默认取按写入时间排序的最新完整帧，`-BinIndex 1` 取首个完整帧。离线 `-PhaseComp auto` 对 `zxt4` 使用 `VARIANCE_UNIT`，对 `rcs10` 使用 `MODEL_CA`。换成 RCS 波形时同步改 `uxr` 和 `eval-single` 的 `-Waveform`。可显式选 `-PhaseComp model_ca`，`-NoPlots` 跳过离线绘图。

### 5.3 一键闭环与 P0-2 快速扫 LO

先按第 3 节完成现场人工项并暂停 B12。下方两种预设任选一种。冷启动时加 `-ColdBoot`。不加时要求 `.2`、`.3` 已完成匹配模式的初始化。核对提示后输入 `YES`。

```powershell
.\bench\exp.ps1 run-preset -Preset single_zxt4 -Mode A -Tag p01 -MaxCpiFrames 20 -WithIla -WithUxr
```

使用 RCS 查表模型时改用下行。

```powershell
.\bench\exp.ps1 run-preset -Preset single_rcs10 -Mode A -Tag rcs -WithIla -WithUxr
```

单帧预设依次新建会话、预检、人工确认、可选烧录、`arm`、`dds`、上传单帧、实收 3 帧验包、启动接收器和中继。默认等 20 个完整 CPI，按选项抓 ILA、UXR，停采后评估最后一个完整帧。`-NoEval` 可跳过评估。若用 `-SkipAwg` 复用已核实的连续波形，须在 DDS 完成后自行恢复触发。

`single_zxt4`、`single_rcs10` 和 `selftest_hrrp` 均不接受独立的 `-DtSec`，验包和采集均沿用 `--dt-sec 0`。需精确补偿 `1.2 ms` 时，按第 5.1 节手工执行 `capture start -DtSec 0.0012`。

**P0-2** 固定模式、目标、波形和已校准的距偏。每轮结束先停 AWG 输出，下一轮 DDS 前再次核对 B12。下例用相同距偏分别试两个 LO 偏移。

```powershell
.\bench\exp.ps1 run-preset -Preset single_zxt4 -Tag lo095 -RangeOffsetM -90 -LoOffsetUs -0.095 -WithUxr
```

记录上一轮结果，停 AWG 输出并确认 B12 已停后，再执行第二轮。

```powershell
.\bench\exp.ps1 run-preset -Preset single_zxt4 -Tag lo070 -RangeOffsetM -90 -LoOffsetUs -0.070 -WithUxr
```

按两个 `SESSION` 记录同一 `truthId` 的 `shiftRgBins`、`shiftAzBins` 和 `ncc`，结合 CH1 的 `peakHz` 与 20 / 45 MHz 拍频位置判断。优先比较距离偏移绝对值是否缩小，同时确认 NCC 和脉冲完整性未变差。

## 6. 场景二 · 多帧采集与微动识别（P0-3）

**阶段 2 先验证单帧，再做多历元识别。** M8195A `004,16G,SEQ` 在 64 GSa/s 下每帧 33.2 ms，共 2,124,800,000 点。DSOZ592A 按第 5 节检查拍频与触发。单帧使用 `zxt4` 或 `rcs10`，`-EpochSec` 为 RV 起始时刻，默认 0 s。以下示例在完成配置的新会话 `$s` 中验证一帧，换模型时同步修改发波与评估命令。

```powershell
.\bench\exp.ps1 awg -Waveform zxt4 -EpochSec 0.2 -Session $s
.\bench\exp.ps1 capture start -DtSec 0.0012 -MaxCpiFrames 10 -NoRvError -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $s
.\bench\exp.ps1 capture wait -AutoStop -Session $s
.\bench\exp.ps1 awg -Stop -Session $s
.\bench\exp.ps1 eval-single -Waveform zxt4 -BinIndex last -Session $s
```

**单目标实板按下方紧凑 19 帧流程执行。** 普通库 3 帧已超过本机 `MARK` 单批边界。多目标可按第 6.4 节逐历元单帧采集后合并。第 6.1 节适用于已有外部循环源的单会话，第 6.2 节保留计划单播流程。

路径 A / B 区分播放方式，板卡模式见第 1 节。手工采集均从**新会话**开始，先完成第 2–3 节并沿用已确认的校准值。

**连续多帧微动识别必须使用纯 `MODEL_CA`。** 本节所有 `eval-md` 路线都要传 `-PhaseComp model_ca -UseFittedVelocity`。配套 MD_ZT 默认对距离做稳健二次拟合，用拟合加速度和各帧首脉冲的拟合速度先验补偿平动，再直接提取锥尖。禁止用特显点补偿做微动识别，`DOMINANT` 和 `VARIANCE_UNIT` 仅供离线排障对照。`-TipGateRef peak` 只用主峰定位距离门，保留锥尖微动相位。viewer 的相位选项只影响预览。

**可选：预生成两版 H3 波形，替换单帧和第 6.4 节的在线发波**

离线步骤不需要会话、仪器或 UDP。`targets_h3_varvel10.json` 保留 10 个目标的初距和加速度，径向速度逐目标递增（3468–3808 m/s）。两个模型各用一个目录，11 帧每版约 46.75 GB。建议依次生成，未传 `-MaxThreads` 时后台默认使用约一半逻辑核，低于普通优先级。加 `-Foreground` 可同步等待。

```powershell
$truth = '.\bench\profiles\targets_h3_varvel10.json'
$zxt = '.\cache\h3_zxt4'; $rcs = '.\cache\h3_rcs10'
$h3 = @{MicroMotionMode='coneSwingSpin'; TargetsJson=$truth; Epochs='0:0.2:2.0'; MaxThreads=8}
.\bench\exp.ps1 awg-cache start -LibraryDir $zxt -TargetModel zxt4 @h3
.\bench\exp.ps1 awg-cache status -LibraryDir $zxt
.\bench\exp.ps1 awg-cache logs -LibraryDir $zxt -Tail 30
# 可选：中断，等待进程退出，再用完全相同的命令续传
.\bench\exp.ps1 awg-cache stop -LibraryDir $zxt
.\bench\exp.ps1 awg-cache start -LibraryDir $zxt -TargetModel zxt4 @h3
# 在另一个目录后台生成 FEKO 版，查询和续传时也改用 $rcs、rcs10
.\bench\exp.ps1 awg-cache start -LibraryDir $rcs -TargetModel rcs10 @h3
```

首帧精确扫描后，全库统一使用首帧峰值的 1.20 倍。`status` 显示帧、块、ETA 与字节数；`stop` 在块边界退出，保留 `.bin.part` 与 `.state.json`，重启按已提交字节截尾。不要改动目标、历元或模型后复用旧库。检查 `AWG_CACHE_DONE`、`progress.json` 的 `completed` 和 `waveform_library.json` 中各帧的 `clippedSamples`。

回放时每批用相同真值初始化新会话，例如 `.\bench\exp.ps1 init -Mode A -Tag h3_b1 -TargetsJson $truth`，将输出的 `SESSION` 路径记为 `$b1`。`$s` 是另建的单帧会话。以下只替换发波命令，板卡配置和采集步骤不变：

```powershell
.\bench\exp.ps1 awg -FromCacheDir $zxt -EpochSec 0.2 -Session $s
# 单帧采集完毕后停播
.\bench\exp.ps1 awg -Stop -Session $s
# 本机 MARK 下普通库 3 帧超限，仅预览计划
$play = @{FromCacheDir=$rcs; CyclicSequence=$true; FramesPerBatch=3; OverlapFrames=1; BatchIndex=1; Session=$b1}
.\bench\exp.ps1 awg @play -ScheduleOnly
```

上述普通库单帧固定 ARB。循环默认按全库历元写 `awg_cyclic_batch.json`，可用 `-Epochs` 指定库内子集。计划通过后仍要按实际硬件边界复核 `samplesAwg`。

### 单目标紧凑 19 帧微动实测标准固化流程

**实板结论。M8195A `MARK` 模式单批实际存储点数必须满足 `samplesAwg < 2^32 = 4,294,967,296` 点（4 GiSa，约 4.295 GSa）。** 按紧凑库共享零段和有效段合计，检查 `awg_cyclic_batch.json` 中的 `samplesAwg`。`logicalSamplesAwg` 是展开后的播放长度。现有配置默认上限高于硬件边界，务必显式指定 `-MaxBatchSamples 4290000000L`。

| 单目标紧凑库 | 单批存储量 | 实板结果 |
|---|---|---|
| **19 帧（推荐）** | **4.262 GSa** | 剔除回卷首帧后有 18 个完整成像历元，每历元 32 脉冲 |
| 20 帧 | 4.486 GSa | 第 20 帧 ISAR 第 4 脉冲处截断 |
| 22 帧 | 4.935 GSa | 末 2 帧丢失 |

**1. 建库并核对计划。** 默认列表第 5 个目标采用 `-Epochs '0:0.1:1.8' -FramesPerBatch 19 -MaxBatchSamples 4290000000L`。RV 末历元为 1.8 s，给 `.3` 的 `>57 km` 测距边界留余量。换目标时复核全程距离与实际存储点数。首次建库用新目录，复测可复用同一完好库，每轮另建会话。

下例建 `zxt4` 库。测 FEKO 锥体时，改用 `-TargetModel rcs10` 和独立目录（如 `$lib = '.\cache\h3_rcs10_t5_19'`），第 3 步按实际播放模型选择评估命令。

```powershell
$lib = '.\cache\h3_t5_19'
.\bench\exp.ps1 awg-cache start -LibraryDir $lib -TargetModel zxt4 -TargetIndices 5 -MicroMotionMode coneSwingSpin -CompactZeroRuns -Epochs '0:0.1:1.8' -Foreground
$s = (.\bench\exp.ps1 init -Mode A -Tag h3_t5_19 -TargetIndices 5) -replace '^SESSION=', ''
$play = @{FromCacheDir=$lib; Session=$s; CyclicSequence=$true; PlaybackMode='sequence'
          Epochs='0:0.1:1.8'; FramesPerBatch=19; OverlapFrames=0; MaxBatchSamples=4290000000L}
.\bench\exp.ps1 awg @play -ScheduleOnly
```

确认 `AWG_CACHE_DONE`、无削波，核对计划中 `numBatches=1`、`cycleLength=19`、`epochStepSec=0.1` 和 `samplesAwg ≤ 4290000000`。18 个有效成像历元对应 RV 时刻 0.1–1.8 s。

**2. 记录今日居中校准。** 按第 3–5 节配置台架，用独立单帧会话检查居中，保留 `$s` 专供本轮循环采集。更新校准文件中的 `countSession`、`ddsSession`，在 `$s\logs` 中记录日期、两次自测目录、`AUTO_CAL` 生效的 `RangeOffsetM` 和 `LoOffsetUs`、居中前后主峰 bin 及手动微调值。若有微调，在验包和采集时显式传入相同的最终值。评估默认读取帧清单，避免重复扣除偏移。

**Mode A 多帧实验推荐将 `.2` 的 RCMC 半径设为 600 bin。** 在本轮 `arm` 步骤使用下列命令，配合居中标定使首脉冲主峰靠近第 512 列。`g6_rcmc` 硬件最高支持 1024 bin。`step2x10` 量化残余会使拍频在 32 个脉冲内持续漂移，增大半径可减少在默认 ±250 bin 处限幅的风险。核对 `rcmc_radius` 和 `effective_radius` 均为 600。

```powershell
.\bench\exp.ps1 arm -Target hrrp -DelayUs 1200 -RcmcRadius 600 -Session $s
```

同一会话的 `eval-md` 从会话元数据继承板端半径。固定首脉冲截窗时，MD_ZT 按逐脉冲拍频相对首脉冲的整数距离门偏移自动估计 RCMC 移位，并按该半径限幅。评估历史数据或合并独立会话时，按采集时的实际设置指定 `-RcmcRadius`。

**3. 播放、采集并评估。** 确认 `AWG_TX_DONE` 后启动采集，收 45 个完整 CPI 以覆盖两个周期。中继补偿帧内 1.2 ms，解卷步长仍为 0.1 s。

**方案 2 推荐用一条 `capture wait` 完成全周期 RV + ISAR 原始回波留存和停采。** 满帧后保持 AWG 播放和中继运行，示波器按单通道模式依次采集 CH1、CH2 原码，再由 `-AutoStop` 停止中继。此路径自动归档两路，无需另跑 `uxr`。

```powershell
.\bench\exp.ps1 awg @play
.\bench\exp.ps1 capture start -Session $s -CyclicPlayback -EpochStepSec 0.1 -CompensateRvDelay -MaxCpiFrames 45 -NoRvError -CalibrationJson .\bench\profiles\selftest_calibration.json
.\bench\exp.ps1 capture wait -WithUxr -CycleEcho -CycleFrames 20 -AutoStop -Session $s
```

`-CycleFrames` 设置示波器采集帧数（1–100，默认 20）。本例采 20 帧，覆盖 19 帧播放周期并多留一帧。AWG 的 `-FramesPerBatch` 和解卷的 `-ExpectedCycleLength` 均保持 19，接收器的 `-MaxCpiFrames` 仍为 45。

**仅在停中继后需要补采时执行。** 若 `-AutoStop` 已停止中继，须保持 AWG 播放，单独调用 `uxr -CycleEcho` 时加 `-AllowWithoutRelay`，否则会触发 `No running relay`。该开关只跳过中继检查，不能恢复已停播的信号。

```powershell
.\bench\exp.ps1 uxr -CycleEcho -CycleFrames 20 -AllowWithoutRelay -Session $s
```

核对 `lo_error=0` 和双通道归档后再停播。

```powershell
.\bench\exp.ps1 awg -Stop -Session $s
```

**公共硬件时延。** 下列两种模型均以实板参考值 `-AdcDelayUs 0.50`（µs）评估。MD_ZT 通过 `options.adcDelayUs` 扣除 `.2` FPGA `G2` 截窗零点与实板 RF 和 LO 到达之间的公共硬件时延，消除 `.1` 的 `step` 步进切换处的虚假多普勒阶跃。该值随硬件链路固定，首次评估或更换链路后，核对 `step` 切换前后的多普勒连续性以确认取值。使用前确认配套 MD_ZT 支持该选项。省略时沿用其默认值 0。

**`rcs10`（FEKO 锥体）**　实测左侧 `0 dB` 强散射点就是球冠锥尖，右侧 `-2..-13 dB` 散射点为锥底近缘。直接在主峰左右 0.15 m 内提取锥尖，指定锥尖力臂 0.874 m。**G6 跟踪锥尖时加 `-DopplerCarrierGHz 12`**，仅调整 MD_ZT 微动识别的软件等效载频，硬件波形和采集参数保持原值。此选项只用于 `eval-md`，接受有限正数（GHz），省略时沿用 MD_ZT 默认值。评估后核对 `sessionMeta.dopplerCarrierHz`（12×10⁹ Hz）和 `sessionMeta.dopplerLambdaM`（约 0.025 m）。

```powershell
.\bench\exp.ps1 eval-md -CyclicMode force -CyclicEpochStepSec 0.1 -ExpectedCycleLength 19 -PhaseComp model_ca -UseFittedVelocity -AdcDelayUs 0.50 -TipGateRef peak -TipGateBounds "-0.15,0.15" -TipLeverM 0.874 -DopplerCarrierGHz 12 -Session $s
```

**`zxt4`**　锥尖位于锥底主峰左侧 `-0.85..-0.36 m`。以下搜索门为主峰定位误差留出余量。精确标定后也可改用 `-TipGateRef prior -TipGateBounds "-0.85,-0.36"`。省略 `-TipLeverM` 时使用 MD_ZT 的默认力臂。复测前核对 `isar_tip_motion_cfg`，若实验要求固定 1.8 m，可显式传入 `-TipLeverM 1.8`。

```powershell
.\bench\exp.ps1 eval-md -CyclicMode force -CyclicEpochStepSec 0.1 -ExpectedCycleLength 19 -PhaseComp model_ca -UseFittedVelocity -AdcDelayUs 0.50 -TipGateRef peak -TipGateBounds "-0.95,-0.30" -Session $s
```

**方案 2 · 逐通道归档核对**

- 使用默认 AUX 触发，采 CH1 时关闭 CH2，采 CH2 时关闭 CH1。CH1 用 `RTIM` 连续记录，按 `ceil((cycleFrames+1) × 33.2)` ms 留一帧余量，自动选取不超过 **50 Mpts** 的最高采样率。**20 帧为 0.698 s、50 MSa/s、34.9 Mpts**，19 帧为 0.664 s、33.2 Mpts。
- CH1 窗口 ≤ 0.25 s 用 200 MSa/s，> 0.25 至 0.50 s 用 100 MSa/s，> 0.50 至 1.00 s 用 50 MSa/s。超过 1 s（默认公式下 ≥ 30 帧）在连接示波器前报 `bench:DsoMemory`。仅采 CH2 时不受 CH1 窗长限制。
- **核对拍频带宽。** 50 MSa/s 的奈奎斯特频率为 25 MHz，45 MHz 拍频存在混叠风险。需要覆盖 45 MHz 时将 CH1 窗口缩短至 0.50 s 以内（默认公式下最多 14 帧），并检查回读采样率。
- CH2 RV 按帧同步触发 `SEGM`，每段 1.3 ms、200 MSa/s、260,000 点，每列一段。核对段数和 `segmentTimestampsSec` 相邻差约 33.2 ms。单帧用 `RTIM`。两路分别触发、依次读取，起始帧可能不同，离线对齐时需核对周期相位。
- 归档仅保存原码，关闭 `-Assess`，保留 `-Process none`。WORD 电压按 `(double(capture.rawWord) - capture.yref) .* capture.yinc + capture.yorg` 还原，单位 V。JSON 中 `samples`、`durationSec` 按实际采样点合计，段间等待时间不计入时长。

**每轮必存中间结果清单**

| 位置 | 文件 | 复核内容 |
|---|---|---|
| 会话根目录 | `awg_cyclic_batch.json`、`rv_frames.csv`、`frame_manifest.jsonl`、`hrrp_frames.jsonl`、完整 `cpi_*.bin` | 对照播放历元、RV、线缆号、LO 与原始 CPI |
| 示波器 | `uxr/*_ch2_rv_cycle.mat`、`uxr/*_ch1_isar_cycle.mat` | 核对 RV 分段原码、触发时间戳和 ISAR 连续拍频原码 |
| 示波器 | `uxr/*.json` | 同一前缀的通道清单，核对帧数、段数、采样率、点数、时长、MAT 路径与实际字节数 |
| `eval_md/` | `eval_md_*.json`、`eval_md_*.csv` | 核实 `cyclicInfo`、`sessionMeta` 和有效帧数。满 9 个有效历元后查看 `identificationDetails` 的完整检验阶梯（含 `ladder.Fjoint`）及 `candidateFits` 中的 H0–H3 参数 |
| `eval_md/` | `frame_diagnostics_*.csv`、`tip_trajectories_*.csv` | 按目标和 CPI 核对主峰、SNR、搜索门、锥尖相对幅度与峰频。诊断表另查 `rcmcShiftSource`（Mode A 自动估计应为 `model_fixed_crop`）和 `rcmcMaxAbsShiftBins`，持续触及板端半径时复核居中和限幅 |
| `eval_md/` | `eval_md_*_isar_gallery_t*.png`、`eval_md_*_workspace.mat` | 白虚线标主峰，白圈标锥尖。MAT 保留各帧主峰左右各至多 120 bin 的单精度图和原列号 |

按同一时间戳和随机后缀配套归档，保留历次评估。JSON 和 MAT 中的 `sessionMeta.adcDelayUs` 优先记录 MD_ZT 返回的时延（µs），未返回时取显式传入值，未传时为 0。`sessionMeta.tipLeverM` 记录显式传入的力臂，未指定时 MAT 为 `NaN`、JSON 为 `null`。标准轮次保留绘图，`-NoPlots` 会跳过画廊及其他 PNG。

### 单目标 19 帧一次上传，三组 H3 对照

在仓库根目录启动以下前台任务，三组都使用默认列表第 5 个目标。可省略任一微动参数以沿用工程默认值。核对各库 `waveform_library.json` 中的 `microMotionParams`、`storageFormat=compact_zero_runs` 和削波点数。调参后换目录，断点接续用原命令。

```powershell
$compact = @{TargetModel='zxt4'; TargetIndices='5'; MicroMotionMode='coneSwingSpin';
             Epochs='0:0.1:1.8'; CompactZeroRuns=$true; Foreground=$true}
.\bench\exp.ps1 awg-cache start @compact -LibraryDir .\cache\h3_a_19 -SpinHz 1 -PrecessionHz 1 -PrecessionAngleDeg 10 -SwingHz 1 -SwingMinDeg -5 -SwingMaxDeg 5
.\bench\exp.ps1 awg-cache start @compact -LibraryDir .\cache\h3_b_19 -SpinHz 1.25 -PrecessionHz 1.5 -PrecessionAngleDeg 8 -SwingHz 2.5 -SwingMinDeg -6 -SwingMaxDeg 6
.\bench\exp.ps1 awg-cache start @compact -LibraryDir .\cache\h3_c_19 -SpinHz 2 -PrecessionHz 2 -PrecessionAngleDeg 12 -SwingHz 3 -SwingMinDeg -4 -SwingMaxDeg 7
```

以下选 B 组。先用相同目标初始化会话，运行 `-ScheduleOnly`。核对容量后按上方 19 帧流程第 2、3 步完成校准、播放、全周期归档和评估。切换 A 或 C 组时更换目录和会话，并重新核对计划。

```powershell
$s = (.\bench\exp.ps1 init -Mode A -Tag h3_b_19 -TargetIndices 5) -replace '^SESSION=', ''
$play = @{FromCacheDir='.\cache\h3_b_19'; Session=$s; CyclicSequence=$true; PlaybackMode='sequence';
          FramesPerBatch=19; OverlapFrames=0; MaxBatchSamples=4290000000L}
.\bench\exp.ps1 awg @play -ScheduleOnly
Get-Content -LiteralPath "$s\awg_cyclic_batch.json" -Raw -Encoding UTF8 | ConvertFrom-Json
```

紧凑库单帧自动切到 Sequence，循环不能回退到 ARB。每批至少 3 帧，重叠量满足 `0 ≤ OverlapFrames < FramesPerBatch`。各组均应有 `numBatches=1`、`cycleLength=19`，回卷首帧剔除后 `validEpochsSec` 对应 0.1 至 1.8 s 的 18 帧。共享零段 5,120 点加各帧有效点数若超过计划上限，应减少单批帧数。

**在 MATLAB 中切换目标微动模式与参数**

目标 JSON 只配置平动。在线 `awg -Waveform` 使用 `bench/matlab/bench_awg_tx.m` 中的 H1；离线 `awg-cache start -MicroMotionMode` 默认 H3。直接运行 MATLAB 发波脚本时可预置 `hilCfg.simCfg.isar.bodyRotationMode`。

| 锥尖微动 | `bodyRotationMode` |
|---|---|
| H0 静止锥尖 | `'spin'`，若还要停止自旋，设 `spinFrequencyHz = 0` |
| H1 纯进动（在线默认） | `'coneSpin'` |
| H2 纯摆动 | `'swingSpin'` |
| H3 进动 + 摆动（建库默认） | `'coneSwingSpin'` |

离线建库时可用上述六个命令行参数覆盖 `config/rv_isar_default_config.m` 中的默认值，库内全部目标共用这些标量。默认 `spinFrequencyHz`、`precessionFrequencyHz`、`swingFrequencyHz` 均为 1 Hz，`precessionHalfAngleDeg` 为 10°，`swingAngleMinDeg`、`swingAngleMaxDeg` 分别为 −5°、+5°。

**物理历元步长与 `1.2 ms` RV→ISAR 偏置规则**

- **硬件播放**　AWG 默认每帧 `33.2 ms = 1.2 ms RV + 32 ms ISAR`，`rvDurationSec = 1.2e-3`、`rvIsarGapSec = 0`。
- **场景演化**　`Δt_scene = t_{k+1} - t_k` 表示生成相邻帧回波时目标飞行和微动推进的物理时间，与播放周期、换批等待无关。稀疏抽帧 `0:0.2:2.0` 共 11 帧，覆盖 2.0 s，步长为 `0.2 s`。连续实时帧 `0, 0.0332, 0.0664, … s` 的步长为 `0.0332 s`。
- **单帧重播**　同一历元 `t_k` 的单帧反复播放时场景不推进。走第 5 节单帧采集，不能用 `-CyclicPlayback`，否则中继会按非零步长错误外推距离。需要多个物理历元时可按第 6.4 节分批采集。

默认 RV 参考时刻为 `t_k`（`rv_ref_offset_s = 0`），同帧 ISAR PRI 0 在 `t_k + 0.0012 s`。除循环回卷边界外，中继从 `RV(k)` 外推到 `ISAR(k+1)` 需要 `Δt_scene + 0.0012 s`。MD_ZT 重建 ISAR 时刻时已计入帧内偏置，两个首脉冲相减后只剩 `Δt_scene`。

| 指令或场景 | 是否手动加 `0.0012 s` | 填值与行为 |
|---|---|---|
| `dryrun` 验包 | 不加 | 保持 `-DtSec 0`（`--dt-sec 0`），核对 `.3` 的初始距速与真值，不发本振 |
| 单帧 `capture start` | 物理补偿时加 | 默认 `-DtSec 0`，手工传 `-DtSec 0.0012` 将 RV 前推到同一场景的 ISAR 首脉冲 |
| `selftest_hrrp`、`single_zxt4`、`single_rcs10` | 预设不加 | 内部均用 `0`，不接受独立 `-DtSec`。需补偿时改手工采集 |
| 多帧 `capture start -CyclicPlayback` | 用 `-CompensateRvDelay` | `-EpochStepSec` 填真实步长 `0.2` 或 `0.0332`，仅中继变为 `0.2012` 或 `0.0344` |
| 外部源 `run-preset -Preset multiframe -CyclicPlayback` | 同上 | 自动评估沿用真实步长 |
| `eval-md -Sessions … -BatchFrameSelection cyclic` | 不加 | 逐批读取 RV 历元与 `isarDelaySec`，无需指定历元 |
| 路径 A `eval-md -CyclicMode force -CyclicEpochStepSec` | 不加 | 填真实步长 `0.2` 或 `0.0332` |
| 路径 B `awg -Waveform multiframe`、`run-preset -Preset multiframe` | 不加 | `-Epochs` 填 RV 段起始历元，如 `"0:0.2:2.0"` |
| 路径 B `capture start -UseSchedule` | 中继自动加 | 按计划逐帧计算，不可再传 `-DtSec` |
| 路径 B `eval-md` 默认读计划 | 不加 | 自动恢复 RV 和 ISAR 首脉冲时刻 |
| 单会话与 `last` / `all` 的 `eval-md -Epochs` | 从 RV 历元换算时加 | 按 CPI 升序填对应的 ISAR 首脉冲绝对时刻 |
| `eval-md -Sessions … -EpochStepSec` | 不加 | 填相邻选中帧的真实物理间隔 |

### 6.1 路径 A · 多帧循环回放，自动识别首末帧

**手工路线**

1. DDS 成功后，在 AWG 或外部源上启动已备好的 K 帧循环。确认目标配置、历元顺序、物理步长及帧同步一致。`-CyclicPlayback` 在手工采集时只设置中继外推时间，不生成、上传或启动循环波形。
2. 先验包，核对 `Passed`、RV 误差和匹配数。循环中只有与初始历元对应的帧适合复核固定真值。若需要校准，回到第 4 节单帧操作。

```powershell
.\bench\exp.ps1 dryrun -MaxFrames 3 -RvErrorInterval 1 -Session $s
```

3. 单批覆盖全部历元时，建议采集 **M ≥ 2K** 个完整 CPI，给任意起录相位留出至少一个完整周期的覆盖量。K = 11 时建议 M = 25，若有丢帧再增加。

`-CyclicPlayback` 与 `-DtSec`、`-UseSchedule` 互斥。`-EpochStepSec` 须为正，默认 `0.2`。加 `-CompensateRvDelay` 后中继 `--dt-sec` 为 `0.2012`，省略时原样传入。

```powershell
.\bench\exp.ps1 capture start -CyclicPlayback -EpochStepSec 0.2 -CompensateRvDelay -MaxCpiFrames 25 -Session $s
.\bench\exp.ps1 capture status -Session $s
```

4. 反复查 `capture status`。确认 `complete_cpi=25`、`lo_error=0` 且 viewer 已完成后，及时停中继并暂停循环源，避免继续追加无对应 BIN 的 RV。评估用 `-CyclicMode force` 和真实步长 `0.2`。连续实时帧的采集和评估步长均改为 `0.0332`。

```powershell
.\bench\exp.ps1 capture stop -Service all -Session $s
.\bench\exp.ps1 eval-md -CyclicMode force -CyclicEpochStepSec 0.2 -CyclicStrategy best_cycle -TargetIds auto -PhaseComp model_ca -UseFittedVelocity -TipGateRef peak -TipGateBounds "-0.95,-0.30" -Session $s
```

**一键路线**　外部循环波形先备好，启动预设前保持 B12 暂停。预设完成 DDS 并提示提供 RV 触发时，开始循环供 3 帧验包。确认仍在循环后输入 `YES`。默认采 25 个完整 CPI。

预设默认的自动评估未启用拟合速度先验。微动识别用 `-NoEval` 跳过它，将预设输出的 `SESSION` 路径记为 `$s`，再单独执行上面的 `eval-md`。以下各节的评估示例按 `zxt4` 给出，`rcs10` 的 G6 锥尖跟踪改用 `-TipGateRef peak -TipGateBounds "-0.15,0.15" -TipLeverM 0.874 -DopplerCarrierGHz 12`。`-CompensateRvDelay` 只补偿中继。

```powershell
.\bench\exp.ps1 run-preset -Preset multiframe -CyclicPlayback -MaxCpiFrames 25 -EpochStepSec 0.2 -CompensateRvDelay -DelayUs 1200 -RcmcRadius 600 -NoEval -Tag loop25
```

已知 K 时可用 `-ExpectedCycleLength` 辅助选周期。例如 K = 11 时，将 `-ExpectedCycleLength 11` 传给后续的 `eval-md`。循环预设不传 `-Epochs`、`-TargetModel`，目标与循环源不同时须先按第 2 节指定匹配的目标配置。

**怎样判断自动首末帧是否可信**

> **路径 A 务必用 `-CyclicMode force`。** `auto` 未检出回卷时，若无计划且未显式指定历元，MD_ZT 会从 `frame_manifest.jsonl` 按 `dt_sec - 0.0012` 反推步长。若采集只传 `0.2`，会得到 `0.1988 s`。`force` 始终按给定的真实物理步长重建时间。

| 环节 | MD_ZT 的行为与操作员复核项 |
|---|---|
| 恢复时间 | `eval-md` 的 `-CyclicMode` 默认 `off`。`auto` 检出回卷才应用，`force` 始终重建历元。无计划时显式给正的 `-CyclicEpochStepSec`。已有计划须等步长，步长优先取计划 |
| 找边界 | 按采集顺序关联 RV 和 CPI，缺 RV 时可借锁存描述符。比较相邻有效帧的距离变化和速度预测位移，结合速度趋势、逐目标反向比例及估算步数识别回跳。回跳前是周期末，回跳后是周期首。丢帧可留下时间空洞 |
| 排除错配 | RV(k) 驱动 HRRP(k+1)。周期末外推到下一周期首帧时会错配，排除**回卷后第一帧的 HRRP**，保留入选周期内的有效 RV 参与加速度拟合。缺完整 CPI 或 LO 报错的帧也不参与成像，无需手动删文件 |
| 选周期 | 默认 `best_cycle` 按可用 CPI 数、有效距速帧数、是否符合预期长度、较新周期依次择优，选一个周期。无完整候选时按物理历元拼接两端并去重。`merge_cycles` 则跨周期逐历元择优 |
| 核实结果 | 查 `eval_md\eval_md_*.json` 的 `cyclicInfo`。先看 `detected`、`applied`、`numWraps`、`cycleLength`，再看 `firstFrameId`、`lastFrameId`、`numCompleteCycles`、`selectedCycleIndex`。对照 `excludedWrapFrameIds`、`excludedWrapCpis` 与 `selectedCpis`。`force` 下仅有 `applied=true` 不能证明检测到了回卷 |

### 6.2 路径 B · ARB 分批单次播放

> **模式 A 注意**　以下手工和预设路线都用 `-UseSchedule` 跨批单播，中继只启动一次。按计划外推不会重锁 `.1`。长时间停 AWG 重烧后，`.1` 不会随下一次 B12 自动重新对齐。当前实板推荐第 6.4 节每批独立循环、停采重锁。若要稀疏单次触发，须同步改配 `.1` 和 CH3（`isar_frame_sync`）。

> **先确认验包已开始，再给 3 次触发。** 前台 `dryrun` 会等中继结束后才集中显示输出。不要等屏幕出现 `READY RV` 才触发。可在另一个远端 PowerShell 窗口用 `Get-NetUDPEndpoint -LocalPort 12002` 确认本次中继已绑定 RV 端口。

`awg -Waveform multiframe` 和 `run-preset -Preset multiframe` 的 `-Epochs` 都填 **RV 段起始物理历元**，不加 `0.0012 s`。`epoch_schedule.json` 保存 `epochs`、`isar_delay_s = 0.0012`（`rv_duration_sec + rv_isar_gap_sec`） 和 `rv_ref_offset_s = 0`，不存逐帧 `dt_sec`。

`capture start -UseSchedule` 让中继使用 `--epoch-schedule`，自动计算 `dt_k = epochs[k+1] - epochs[k] + isar_delay_s - rv_ref_offset_s`。步长为 `0.2 s` 时，中继将 `dt_sec = 0.2012` 写入 `frame_manifest.jsonl`，不能再传 `-DtSec`。

**一键路线**　以下为 0 到 2.0 s、间隔 0.2 s，共 11 个历元。默认 `-TargetModel zxt4`，RCS 场景加 `-TargetModel rcs10`。预设停采后将 `SESSION` 路径记为 `$s`，单独执行本节末的 `eval-md`。

```powershell
.\bench\exp.ps1 run-preset -Preset multiframe -Epochs "0:0.2:2.0" -DelayUs 1200 -RcmcRadius 600 -NoEval -Tag md11
```

- DDS 完成后按提示为 `dryrun` **只供 3 次 RV 触发，第三次后立即暂停**。预设取最后的 `rv_frame_id` 加 1（按 2³² 回卷）作为 `FirstFrameId`。确认没有额外触发后输入 `YES`。预演使用 0 占位。
- 预设生成 `epoch_schedule.json`，启动计划中继，自动每批上传并单播 1 帧，核对 RV 和转发记录。`-WaitTimeoutSec` 默认 180 s，分别用于每批回读与最终采满等待，不含 MATLAB 上传。`-SkipAwg` 仍生成计划，需按提示外部逐批触发。

**手工路线**　使用已就绪的新会话。运行第一行后供 3 次触发并暂停。检查输出的 `Passed` 和末帧号。若多出触发，先重新验包，禁止沿用旧首帧号。

```powershell
$probe = .\bench\exp.ps1 dryrun -MaxFrames 3 -Session $s
$probe
$firstId = ([long]$probe.rv_frame_id + 1) % 4294967296L
$firstId
```

确认 `Passed=True`、首帧号正确、没有额外触发后生成计划。手工 `awg -Waveform multiframe` 默认上限 `2e9` 点，小于完整单帧，确认硬件容量后在计划和每次上传时都显式传 `-MaxBatchSamples 2124800000`。预设自动传该上限。

```powershell
.\bench\exp.ps1 awg -Waveform multiframe -TargetModel zxt4 -Epochs "0:0.2:2.0" -FirstFrameId $firstId -FramesPerBatch 1 -MaxBatchSamples 2124800000 -ScheduleOnly -Session $s
```

看到 `AWG_SCHEDULE_DONE` 后核对 `$s\epoch_schedule.json` 的 `first_frame_id` 和 `epochs`，只启动一次采集。`-UseSchedule` 不能与 `-DtSec` 同用。

```powershell
.\bench\exp.ps1 capture start -UseSchedule -Session $s
```

以下先发第 1 批。每批等 `AWG_TX_DONE`，核对两份日志后，**只把 `-BatchIndex` 改为下一批号**，依次执行至 11。不要同时传 `-ScheduleOnly`，不要再运行 `capture start`。

```powershell
.\bench\exp.ps1 awg -Waveform multiframe -TargetModel zxt4 -Epochs "0:0.2:2.0" -FirstFrameId $firstId -FramesPerBatch 1 -MaxBatchSamples 2124800000 -BatchIndex 1 -Session $s
.\bench\exp.ps1 capture status -Session $s
Get-Content -LiteralPath "$s\rv_frames.jsonl" -Tail 1 -Encoding UTF8
Get-Content -LiteralPath "$s\frame_manifest.jsonl" -Tail 1 -Encoding UTF8
```

第 i 批 `frame_id` 和 `rv_frame_id` 应等于 `(firstId + i − 1) mod 2³²`，`hrrp_frame_id` 再加 1 并回卷。前 10 条应为 `sent` 且 `hrrp_sent`、`lo_sent` 均为真。末条为 `no_next_epoch`，只记录 RV。11 帧计划等到 **至少 10 个完整 CPI**（一般为 N−1），无 LO 错误后停采并评估。

```powershell
.\bench\exp.ps1 capture stop -Service all -Session $s
.\bench\exp.ps1 eval-md -TargetIds auto -PhaseComp model_ca -UseFittedVelocity -TipGateRef peak -TipGateBounds "-0.95,-0.30" -Session $s
```

`eval-md` 默认按计划和清单匹配帧号，RV 时刻为 `epochs`，ISAR 首脉冲时刻为 `epochs + 0.0012`，无需手工加偏置。若 CPI 与线缆帧号独立计数，核实后用 `-HrrpFrameIds` 按 CPI 升序指定逐帧线缆号。显式覆盖时，`eval-md -Epochs` 填各 CPI 的 **ISAR 首脉冲绝对时刻**。例如只评估两个 CPI，对应的 RV 历元为 `0.2 s` 和 `0.4 s`，则传 `-Epochs "0.2012,0.4012"`。

### 6.3 两条路径的验收

看 `EVAL_MD_DONE` 指向的 `eval_md` 目录内 JSON 和同名 CSV。`-TargetIds auto` 为默认值，按实际 BIN 描述符的零基编号并集评估。也可选择已出现的编号，如 `-TargetIds "0,2,5"`。不要把一基 `-TargetIndices` 或真值标签直接当作槽号。

- 先看 `fittedAccelMps2`、`velSlopeAccelMps2`、`rangeFitRmsM`。有至少三个不同时刻时做距离二次拟合，两点时用速度斜率，一点时按匀速处理。
- 再逐目标看 `numFrames` 和 `meetsMinEpochs`。**每目标须有 ≥ 9 个有效锥尖峰历元**才做识别。低于门槛显示 `INSUFFICIENT_FRAMES`，不可按 H0 记录。达标看 `selectedMode`，H0 静止锥尖、H1 纯进动、H2 纯摆动、H3 进动加摆动。

### 6.4 多批次独立会话联合评估与锥尖轨迹导出

**模式 A 换批必须重锁 `.1`。** `setMotionCycle(1.2, 32)` 只在 `ARM` 后的首次 B12 上升沿启动，随后按 `33.2 ms` 自由循环。后续 B12 只参与切表，不重置周期相位。中继的 `--lo-relock-first` 仅在进程启动后收到首帧有效 RV 时执行一次 `STOP → CLEAR → PUSH_MOTION → ARM`。若保留中继、停 AWG 重烧，恢复触发时 `.1` 会失步。循环播时手动停机，`.2` FIFO 留下的也可能是批内任意帧的参数，不能当作末帧。

**普通库重叠循环的适用范围。** 下列 3、4 帧方案分别需要 6.3744、8.4992 GSa，均超过本机 `MARK` 边界。**本机仅预览计划，实采用本节下方的逐历元单帧 ARB 方案。** 以下批次与合并步骤供已具备足够容量的播放源或历史会话参考。

完成第 2–4 节配置和校准。每批用新会话并重新 `capture start`，新中继自动重锁 `.1`。`$k` 依次取 1 至 5，保存每次 `$bk` 为 `$b1` 至 `$b5`。所有批次采用同一目标配置。FEKO RCS 场景统一改用 `-TargetModel rcs10`。

```powershell
$k = 1
$bk = (.\bench\exp.ps1 init -Mode A -Tag "loop$k") -replace '^SESSION=', ''
Set-Variable -Name "b$k" -Value $bk
.\bench\exp.ps1 awg -Waveform multiframe -TargetModel zxt4 -Epochs "0:0.2:2.0" -CyclicSequence -FramesPerBatch 3 -OverlapFrames 1 -BatchIndex $k -Session $bk -ScheduleOnly
```

仅在容量足够的播放源已循环输出对应批次后采集，采满后先停中继再停 AWG。

```powershell
.\bench\exp.ps1 capture start -CyclicPlayback -EpochStepSec 0.2 -CompensateRvDelay -MaxCpiFrames 10 -NoRvError -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $bk
.\bench\exp.ps1 capture wait -AutoStop -Session $bk
.\bench\exp.ps1 awg -Stop -Session $bk
```

| 播放上限 | RV 物理历元范围（步长 0.2 s） | 采集与容量 |
|---|---|---|
| 默认 3 帧 | 0–0.4、0.4–0.8、0.8–1.2、1.2–1.6、1.6–2.0 | 每批 10 个完整 CPI，默认上限 8,000,000,000 点 |
| 可选 4 帧 | 0–0.6、0.6–1.2、1.2–1.8、1.6–2.0 | 改传 `-FramesPerBatch 4 -MaxBatchSamples 8589934592`，每批 `-MaxCpiFrames 12` |

默认 `-PlaybackMode sequence`，可加 `-PlaybackMode arb` 回退为单段连续播放。可在上传命令加 `-ScheduleOnly` 预览计划。停采后用 `awg -Stop` 关闭 CH1/3/4，`capture stop -Service awg` 只管理进程。若 `capture wait` 报 LO 错误，先停播并检查清单和完整帧数，缺历元时重采该批。

**全部批次完成后只评估一次。** 保留各批 `awg_cyclic_batch.json`、完整 `cpi_*.bin`、`rv_frames.csv`、`frame_manifest.jsonl` 和 viewer 生成的 `hrrp_frames.jsonl`。四帧方案只列 `$b1` 至 `$b4`。

```powershell
.\bench\exp.ps1 eval-md -Sessions "$b1,$b2,$b3,$b4,$b5" -BatchFrameSelection cyclic -RcmcRadius 600 -PhaseComp model_ca -UseFittedVelocity -TipGateRef peak -TipGateBounds "-0.95,-0.30"
```

1. 逐批按实际 `cycleLength` 强制解卷。默认 `-CyclicStrategy best_cycle`，可用 `merge_cycles` 跨周期择优。首相位 HRRP 由末相位错误外推，与 LO 报错帧一起剔除。首相位实测 RV 仍可用于拟合。
2. HRRP 和 RV 分别按物理历元在 1 µs 容差内去重，优先无 LO 错误、目标数较全的记录。四帧方案尾批前移补成三帧，1.8 s 的有效 HRRP 只留一次。合并后按时刻升序从 CPI 0 重编号，MD_ZT 直接提取锥尖轨迹并识别微动。
3. 查 `eval_md_*.json` 的 `batchCyclicInfo`、`deduplicatedEpochsSec` 和 `mergedEpochsSec`。无漏帧时应有 10 帧（0.2 至 2.0 s），轨迹表首脉冲时刻为 0.2012 至 2.0012 s。`mergedRvEpochsSec` 应含 0 至 2.0 s 的 11 个时刻。

**逐批核对 `sourceBatches`。** `cyclic`、`last` 和 `all` 均优先使用显式 `-HrrpFrameIds`（`explicit`），否则用 viewer 或 BIN 文件名中的外层帧号直接匹配清单目的帧号（`direct`）。若 `.2` 执行 `-clear_sticky 1` 后从 0 计数，与清单完全无交集，程序按 BIN 头全部目标槽的距离和速度匹配 `targets_q5`。收发时间齐全时只接受 0 至 500 ms（不含）的因果匹配。每帧对同一偏移只投一票，多帧至少两票且须有唯一最高票。成功时 `wireIdAlignmentSource=manifest_q5_offset`，例如 `wireIdOffset=143408` 表示外层 0 对应清单 143408。平票时请核实原始记录后显式指定帧号。

**检查 FIFO 滞后。** `steadyTxToBinMs` 取匹配帧的 BIN 文件名接收时间减 `hrrp_tx_unix_ns` 的中位数，按 CPI 顺序统计，超过 10 个有效时间对时舍弃前 5 对。无有效时间对时 JSON 为 `null`。正常约 52 ms，**超过 70 ms** 时 `fifoLagWarning=true` 并报告 `bench:FifoLag`，评估继续。此时 `.2` 参数 FIFO 可能至少滞后 1 帧，请核对中继积压记录和清单对应关系后再使用识别结果。

无批次 JSON 时按批序列出会话，补 `-ExpectedCycleLength 3 -CyclicEpochStepSec 0.2`（或 `-EpochStepSec 0.2`），`-OverlapFrames` 默认 1。默认从 0 等步长推算。短尾批需再给完整 RV 计划 `-Epochs "0:0.2:2.0"` 和实际每批上限。

**K = 1 · 保留逐历元单帧 ARB 回放**

沿用本节开头的单帧发波、采集和停播命令，依次取 `-EpochSec` 为 `0:0.2:2.0 s` 的 11 个起点。每个历元新建独立会话，用 `-DtSec 0.0012`，不用 `-CyclicPlayback` 或 `-UseSchedule`。采齐后用下方 `last` 示例。

**普通合并（`last` / `all`）**　按物理历元顺序列出实际会话目录（绝对路径或 `-SessionRoot` 下短名）。第一行以 `e00` 至 `e20` 代指 11 个单帧会话，`last`（默认）每批取 CPI 最大的完整帧。第二行的 `all` 按批内 CPI 升序取全部完整帧，适用于已按历元排好且无重复、无错配的数据，示例将航迹关联门从 500 m 放宽到 800 m。


```powershell
.\bench\exp.ps1 eval-md -Sessions "e00,e02,e04,e06,e08,e10,e12,e14,e16,e18,e20" -BatchFrameSelection last -EpochStepSec 0.2 -RcmcRadius 600 -PhaseComp model_ca -UseFittedVelocity -TipGateRef peak -TipGateBounds "-0.95,-0.30"
.\bench\exp.ps1 eval-md -Sessions "batch1,batch2,batch3" -BatchFrameSelection all -EpochStepSec 0.2 -TrackGateM 800 -RcmcRadius 600 -PhaseComp model_ca -UseFittedVelocity -TipGateRef peak -TipGateBounds "-0.95,-0.30"
```

上述 `last` / `all` 的 `-EpochStepSec` 填**相邻选中帧的真实物理间隔**，不加 `0.0012 s`。`bench_eval_md_zt.m` 从 0 起按该步长生成 ISAR 首脉冲相对时刻，按 `rv_time = isar_time - 0.0012` 还原 RV 时刻。非等间隔或需保留绝对起点时，用 `-Epochs` 给出与选中帧等长、严格递增的 ISAR 首脉冲绝对时刻。三种合并模式均默认写入 `-SessionRoot` 下新建的 `eval_md_merged_<时间戳>\eval_md`，不改当前会话指针。可用 `-Session` 指定新的输出根目录。

有轨迹时，`tip_trajectories_*.csv` 按目标和帧记录 `targetIndex`、`epochSec`、`tipPeakHz`、`tipRangeBin` 和拟合状态。默认导出 `eval_md_*_fig*.png`，无评估图窗时绘制 `eval_md_*_tip_tracks.png`。`-NoPlots` 跳过 PNG，保留 CSV。可从汇总 JSON 的 `tipCsvPath` 和 `pngPaths` 定位。

> **重复播放同一 `t=0` 帧**不会产生新历元。手工采集用 `-DtSec 0.0012` 补偿帧内时差，仅零外推基线或纯链路联测用 `-DtSec 0`。离线测试关联时可模拟 ≤ 0.1 s 的间隔（如 `-EpochStepSec 0.0332`），或放宽 `-TrackGateM` 并核对有无串轨。轨迹可能近似直线，重复帧不能替代每目标至少 9 个有效微动历元。

## 7. 红线、排障与收尾

> **硬件红线**　`.1` 只用 SD，`.2 COM23` 只手调，自动偏压只限 `.3 COM13`。`arm` 不重新烧录，禁止在底层追加 `-program`。严格遵守第 1 节 LVCMOS18 电平，每次 `dds` 前都要停 B12，包括预设和换轮扫描。

| 现象或风险 | 先查什么，怎样处理 |
|---|---|
| 预演后没有日志或数据 | `-DryRun` 只预演命令和配置，不写文件、不收包、不等人工确认。`dryrun` 是实收 RV 的子命令，两者同时出现时只预演。`rv-error` 离线读 CSV |
| UDP 端口被占、会话串用 | 核对 `-Session $s` 与 `procs.json`，查对应会话的 `capture status`。确认归属后停旧服务。**严禁复用 `session_live_fixg5` 或已有正式日志的目录**。保留原数据，重新 `init` |
| 预检失败、VIO 不就绪或找不到探针 | 核对 `Preferred`、MTU、JTAG SN 和 UART 日志。用 `arm -StatusOnly` 查原始状态，确认 BIT 与 LTX 同模式。恢复链路后再正式 `arm` |
| DDS 绑定失败、`lo_error` 增长或末脉冲缺失 | 查 12000 占用、`frame_manifest.jsonl`、中继 stderr、`.1` 装表结果及模式组合。核对 CH3/4 都为 `frame_sync`，停采、停 B12 后再配置 |
| AWG 后台安静、UXR 无触发 | 峰值扫描期间可能无输出。查 `awg` 双流日志和 `AWG_TX_DONE`，进程退出不能证明上传成功。再查 AWG CH3- 到背侧 AUX、NEG 0.4 V 及中继是否仍运行 |
| 自定义目标出现 `burst delay` 或 `burst concurrency conflict` | 核对单位和运动参数。有效 LO 起点须落在 0–900 µs，同一时刻重叠的描述符不得超过 5 个。先用 `dryrun` 检查本次打包 |
| 无 `RV_ERR_SUMMARY` | `capture stop` 可能直接终止中继。查 `-NoRvError` 和 CSV，停采后用 `rv-error` 补算。`capture status` 只有在会话根目录有 `rv_error_summary.json` 时才显示摘要 |
| GPU 未启用、图像刷新慢 | receiver 的 stderr 查 `ISAR CPU fallback`。`ISAR_TIMING` 的 `read_ms` 是读盘解码，`compute_ms` 是计算，`plot_ms` 是绘图和存图。约 22 ms 仅供计算耗时对照。无 GUI 且不存图时 `plot_ms` 为 0。Matplotlib 刷新可能慢于帧率 |
| PNG 少于 BIN，或没有成像指标 | 成像队列只保留最新待处理帧。正常退出时 `display_replaced` 统计被替换的显示帧，以 `saved`、`discarded`、`complete_cpi` 核对接收。`-NoIsarRender` 下没有 `ISAR_TIMING` |
| 循环边界异常或有效历元不足 | 核对物理步长、帧号映射、`cycleLength` 和剔除清单。回卷首帧的 RV 仍可拟合，错配 HRRP 不可计入。增加采集周期可改善覆盖。若单周期本身不足 9 个有效历元，需增加不同历元，重复同一帧无效 |
| 分批帧号跳变或计划冲突 | 暂停上传，查第三次触发后是否多发、板上计数是否重置。重新建会话验包并生成计划，勿改写旧计划或删日志续采 |

### 每轮结束清单

1. 确认已保存所需 BIN、ILA、UXR 数据。若刚运行预设，在当前窗口把 `$s` 重新设为该轮 `SESSION=` 后的绝对路径。
2. 停本会话所有托管进程并复查状态。若本轮启动了 `.3` 自动偏压，结束使用时执行 `bias stop`。

```powershell
.\bench\exp.ps1 capture stop -Service all -Session $s
.\bench\exp.ps1 capture status -Session $s
```

```powershell
.\bench\exp.ps1 bias stop
```

3. **在 AWG 或外部源上停止播放并关闭输出**，确认 CH1、CH3、CH4 及 B12 触发均已停。停止后台上传进程不会关闭仪器输出。
4. 用 `Get-NetUDPEndpoint -LocalPort 12000,12001,12002 -ErrorAction SilentlyContinue` 复查端口，配合进程状态确认服务已退出。保留会话真值、日志、BIN、计划或循环参数、评估结果及本轮实际偏移值。
