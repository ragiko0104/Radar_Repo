# 三机箱实验脚本速查

单根 LFM 的 [14.8 GHz 镜像抑制](../docs/LO_MIRROR_GUIDE.md) 使用 `exp.ps1 help mirror`。提供 `prepare`、`calibrate`、`verify` 和 `simulate` 四个离线动作。

双机箱无人机实验使用 [replay 和 raw 指南](../docs/RAW_ADC_REPLAY_GUIDE.md)。`exp.ps1 help replay` 查看命令，`raw run` 支持 `-CpiCount` 和 `-LeadUs`。

在服务器的 RV_ISAR_Path 仓库根目录使用 Windows PowerShell 5.1。接线、上电和模式对应关系见[完整指南](../docs/THREE_CHASSIS_END_TO_END_EXPERIMENT_GUIDE.md)。先运行下面的预演，核对路径、板卡和参数后再去掉 `-DryRun`。
> [三机箱参数化联调完整流程与注意事项](../docs/THREE_CHASSIS_SCRIPTED_EXPERIMENT_WORKFLOW.md) · RV 误差校准、实时 ISAR 成像与多帧回放。

```powershell
.\bench\exp.ps1 help
.\bench\exp.ps1 help run-preset
.\bench\exp.ps1 run-preset -Preset single_zxt4 -Mode A -Tag p01 -WithUxr -DryRun
```

- **`-DryRun`** 只打印命令和 JSON，不写文件、不收包、不等待确认。**`dryrun` 子命令**会实际接收 RV，默认 3 帧，不向 .1 或 .2 转发。
- 默认配置为 [amd495_default.psd1](profiles/amd495_default.psd1)。替换路径时传 `-Profile`。非 DDS 封装先运行 RV 的 `startup_project.m`，`eval-md` 再运行 MD_ZT 的同名脚本。各工程的 `local_config.m` 优先。
- `init` 和 `run-preset` 每次都新建会话并打印 `SESSION=...`。默认根目录为 RV 工程的 `results`。可指定 `-SessionRoot`。后续单条命令默认读取该根目录的 `.current_session`，多窗口操作请用 `-Session` 固定绝对路径。切换模式要新建会话。

## 台架接线

| 仪器 | LAN 地址 | 配置与接线 |
|---|---|---|
| Keysight DSOZ592A | `192.168.1.2` | 59 GHz，最高 160 GSa/s，单通道 100 Mpts、双通道每路 50 Mpts。CH1 接 ISAR 拍频，CH2 接 RV 中频或临时接衰减后的 LO。背侧 AUX 接 AWG CH3−，NEG 0.4 V |
| Keysight M8195A（M9502A 机箱） | `192.168.1.3` | 选件 `004,16G,SEQ`，64 GSa/s，`MARK` / `EXT` / `DIV1`。CH3+ 接 `.1` B12，CH4 功分至 `.2`、`.3`。单帧默认 ARB，重叠循环批默认 Sequence |

`uxr`、`UxrIp` 和 `uxr/` 沿用原名。`uxr` 与 `lo-eval` 共用配置项 `DsoTriggerSource`、`DsoTriggerSlope`、`DsoTriggerLevelV`，默认分别为 `AUX`、`NEG`、`0.4`。本振自测默认 `LoChannel = 2`、`LoSampleRateGSa = 40`。

> **换机后重新标定**　先重跑 `.3` 的 `selftest_count` 和 `.1` 的 `selftest_dds`。核实两次实测结果后，将新会话分别填入 `bench/profiles/selftest_calibration.json` 的 `countSession` 和 `ddsSession`，再用 `-CalibrationJson` 联调。旧会话仅供历史复核。

| 模式 | .2 导出 | DDS / 中继 | 评估窗与 RCMC 半径 |
|---|---|---|---|
| A（默认） | fixg5_d2 | setMotionCycle / step2x10 | 固定窗，默认 250 bin，arm 可写 0–1024 |
| B | dly_d3 | setBurstCycle / burst | 移窗，默认 80 bin，arm 不写半径 |

采集中用 [`fft-scale` 在线调节 FFT 缩放](#在线调节-fft-缩放)。已知目标位置和速度时可按 [6 µs 宽带双机箱回放](#6-µs-宽带双机箱回放)配置 `.2` 并直推。**离线验证已通过，新增流程尚未真机上板实测。**

## 会话目标与真值

`init` 和 `run-preset` 默认加载 [标准 10 目标](profiles/targets_default10.json)。用 `-TargetIndices "1,3,5"` 或 `"1..4"` 从标准列表按一基索引选择，索引不能重复。自定义运动时使用 `-TargetsJson`，两种参数互斥。以下为可保存到 `motion.json` 的 UTF-8 示例。

```json
{
  "targets": [
    {"id": 0, "R0_m": 12000, "v_radial_mps": 150, "a_radial_mps2": -2.5},
    {"id": 1, "R0_m": 24500, "v_Mach": 1.25, "a_g": -0.3},
    {"id": 2, "R0_m": 37000, "v_radial_mps": -50}
  ]
}
```

- 也可直接提供顶层数组。数量为 1–10，初距为非负有限值。速度必填，加速度默认零。径向字段优先，正速度表示远离。换算采用工程常量 340 m/s、10 m/s² 和 45° 投影。真值 `id` 为唯一非负整数，缺省按行从 0 编号。子集保留原标签。
- 正式初始化将两种单位补齐，写入 `SESSION\targets_truth.json`，并在 `session_meta.json` 记录 `targets_truth` 和 `target_count`。`awg`、`dds-push`、`lo-eval`、启用处理的 `uxr`、`dryrun`、`rv-error`、`capture start`、`eval-single` 和 `eval-md` 自动继承。单条命令的 `-TargetsJson` 只覆盖本次调用。旧会话无真值文件时使用默认场景，中继使用 `default10`。
- MATLAB 可直接给 AWG、单帧封装传 `cfg.targetsJson`、`cfg.customTargets` 或 `cfg.targetIndices`。单帧评估按 BIN 距离描述符匹配初距，缺少描述符时沿用配置顺序。CSV 中的 `targetId` 表示实测槽号，`truthId` 表示真值标签，JSON 中的 `targets` 按实测槽序记录对应真值。漏检且最近初距匹配冲突时，请按实际槽位提供本帧目标列表。

```powershell
.\bench\exp.ps1 init -Tag three -TargetsJson .\motion.json
.\bench\exp.ps1 awg -Waveform zxt4 -DryRun
.\bench\exp.ps1 eval-single -BinIndex last -NoPlots -DryRun
.\bench\exp.ps1 run-preset -Preset single_zxt4 -TargetIndices "1,3,5" -DryRun
```

## RV 误差与离线校准

`dryrun` 和 `capture start` 默认把真值传给中继并打印误差。用 `-RvMatchGateM` 设置非负匹配门限（默认 500 m），`-RvErrorInterval` 设置打印间隔（正整数，默认干跑每帧、采集每 10 帧），`-NoRvError` 关闭统计。这些参数也适用于预设。采集中用 `capture logs -Service relay` 查看，`capture status` 在会话根目录有 `rv_error_summary.json` 时额外显示均值和等效时延。

```powershell
.\bench\exp.ps1 dryrun -MaxFrames 3 -RvErrorInterval 1 -RvMatchGateM 500 -DryRun
.\bench\exp.ps1 rv-error -RangeOffsetM -90 -LoOffsetUs -0.095 -DryRun
.\bench\exp.ps1 rv-error -RvCsv .\rv_frames.csv -TargetsJson .\motion.json -JsonOut .\review.json -DryRun
```

`rv-error` 只读取 CSV，不打开网络端口。默认先找会话根目录的 `rv_frames.csv`，再取最近修改的 `dryrun_*\rv_frames.csv`。摘要默认与 CSV 同目录，已有同名文件时改存会话 `logs\rv_error_summary_时间戳.json`。显式 `-JsonOut` 须指向新文件。若直接停止后台中继而未生成摘要，可用 `rv-error` 从已保存的 CSV 补算。

中继将原始观测与固定的 **t=0** 真值按距离配对，输出平均距离误差、平均速度误差、标准差和等效时延。移动多历元数据中含有目标自身运动，应选与初始时刻一致的数据做校准。只选一种建议，`-RangeOffsetM` 替换当前距偏并作用于 HRRP 和本振，或在距离偏移为零时用 `-LoOffsetUs` 单独调整本振。脚本不自动修改配置，无匹配时不提供校准值。

**用前两机箱自测结果自动校准**　推荐在 [selftest_calibration.json](profiles/selftest_calibration.json) 中填写 `countSession`（`.3`）和 `ddsSession`（`.1`），可用 `-SessionRoot` 下的短目录名或绝对路径。至少填一侧。`-CalibrationJson` 自动启用校准，`-DryRun` 也会读取真实报告并打印 `AUTO_CAL`。

```powershell
.\bench\exp.ps1 dryrun -CalibrationJson .\bench\profiles\selftest_calibration.json -DryRun
.\bench\exp.ps1 capture start -DtSec 0.0012 -CalibrationJson .\bench\profiles\selftest_calibration.json -ShowGui -NoSaveBin -MaxCpiFrames 0 -DryRun
```

实际启动 `-ShowGui` 时，须在服务器远程桌面内直接打开 PowerShell。命令行的 `-CountSelfTestSession` 和 `-DdsSelfTestSession` 可分别覆盖 JSON 中的目录。也可沿用 `-AutoCalibrate -CountSelfTestSession count01 -DdsSelfTestSession dds01`，两个目录至少给一个。

`.3` 的 `suggest_range_offset_m`（缺失时取 `-range_err_m.mean`）直接替换 `RangeOffsetM`。中继已将距偏用于 HRRP 和 LO，`.1` 仅补偿硬件公共时延，`LoOffsetUs = -commonOffsetUs`，**不重复扣除距偏**。显式偏移逐项优先，缺省侧沿用配置。分步调用时两步都要传校准参数。使用 `run-preset` 时，`selftest_hrrp`、`single_zxt4`、`single_rcs10`、`multiframe` 的验包和采集共用一次换算结果。

## 循环多帧与实时成像

**阶段 2 选用哪条路线**　M8195A `004,16G,SEQ` 配合 DSOZ592A，先用 `awg -Waveform zxt4` 或 `rcs10` 验证单帧成像，再用 `awg -Waveform multiframe -CyclicSequence` 分批循环，`eval-md -Sessions … -BatchFrameSelection cyclic` 联合提取锥尖轨迹并识别微动。两套完整命令见下方 P0-3。

**先看场景步长。** AWG 默认每帧 `33.2 ms = 1.2 ms RV + 32 ms ISAR`，段间无间隙。`Δt_scene = t_{k+1} - t_k` 是生成相邻帧回波时目标飞行和微动推进的物理时间，与播放周期、换批等待无关。稀疏 `0:0.2:2.0` 共 11 帧，步长 `0.2 s`。连续实时帧 `0, 0.0332, 0.0664, … s` 的步长为 `0.0332 s`。重复同一 `t=0` 帧须用单帧采集，不能用 `-CyclicPlayback`，否则会按非零步长错误外推距离。需要多个历元可用 P0-3 分批生成。

**`1.2 ms` 偏置归属**　默认 RV 时刻为 `t_k`，ISAR PRI 0 在 `t_k + 0.0012 s`。除回卷边界外，`RV(k)` 到 `ISAR(k+1)` 要外推 `Δt_scene + 0.0012 s`。MD_ZT 已在重建 ISAR 时刻时计入偏置，相邻首脉冲间隔仍为 `Δt_scene`。

| 指令 | `0.0012 s` 如何计入 |
|---|---|
| `dryrun` 验包 | 不加。保持 `-DtSec 0`（`--dt-sec 0`），核对 `.3` 在 `t=0` 的距速与真值，不发本振 |
| 单帧 `capture start` | 手工传 `-DtSec 0.0012` 补偿。代码默认 `0`，仅零外推基线或纯链路联测保留 `-DtSec 0` |
| `selftest_hrrp`、`single_zxt4`、`single_rcs10` | 均用 `0`，不接受独立 `-DtSec`。需补偿时改手工采集 |
| `capture start -CyclicPlayback` | 给真实步长 `-EpochStepSec 0.2` 或 `0.0332`，加 `-CompensateRvDelay` 后中继分别用 `0.2012` 或 `0.0344` |
| 外部循环源 `run-preset -Preset multiframe -CyclicPlayback` | `-CompensateRvDelay` 仅补中继，自动评估使用真实步长 |
| 重叠循环批 `eval-md -Sessions … -BatchFrameSelection cyclic` | 自动读取各批 RV 物理历元和 `isarDelaySec`，不加偏置 |
| 路径 A `eval-md -CyclicMode force` | `-CyclicEpochStepSec` 填 `0.2` 或 `0.0332`，不加 |
| 路径 B 分批生成、采集与评估 | `-Epochs` 填 RV 段起始历元，不加。`capture start -UseSchedule` 由中继自动加，`eval-md` 读计划时无需再加 |
| 单会话或 `last` / `all` 的 `eval-md -Epochs` | 填 ISAR 首脉冲绝对时刻，从对应 RV 历元换算时加 |
| `eval-md -Sessions … -EpochStepSec` | 填相邻选中帧的真实物理间隔，不加 |

下例为已有外部循环源的单会话预演。前两行任选一种采集方式，停采后在同一会话执行第三行。最后一行是单帧关闭成像的独立示例。

```powershell
.\bench\exp.ps1 run-preset -Preset multiframe -CyclicPlayback -TargetIndices "1..4" -EpochStepSec 0.2 -CompensateRvDelay -NoEval -MaxCpiFrames 25 -ComputeBackend opencl -DryRun
.\bench\exp.ps1 capture start -Receiver viewer -CyclicPlayback -EpochStepSec 0.2 -CompensateRvDelay -MaxCpiFrames 32 -ViewerPhaseComp dominant -ComputeBackend auto -SavePng -DryRun
.\bench\exp.ps1 eval-md -TargetIds auto -CyclicMode force -CyclicEpochStepSec 0.2 -CyclicStrategy best_cycle -ExpectedCycleLength 11 -NoPlots -DryRun
.\bench\exp.ps1 capture start -DtSec 0.0012 -Receiver viewer -NoIsarRender -MaxCpiFrames 25 -DryRun
```

循环预设使用已备好的外部 AWG 多帧波形，目标列表和评估步长须与回放内容一致。预设在预检、人工确认、可选冷启动、arm 和 DDS 后做 3 帧 RV 验包，提示确认循环播放，再启动接收器与中继。采满 `-MaxCpiFrames` 个完整 CPI 后停止采集，默认以 `force` 自动评估。上例用 `-NoEval` 留待手工评估。预设默认 25 帧，可按周期及丢帧情况调整。单独 `capture start` 默认不限帧，帧数上限只控制 viewer。保存 BIN 时可用 `capture wait -AutoStop` 等待并停采，或用 `capture stop` 手动停采。

| 参数 | 作用 |
|---|---|
| `-CyclicPlayback -EpochStepSec` | 正数，默认 `0.2`，仅指定 `-CompensateRvDelay` 时给中继额外加 `0.0012`。与 `-UseSchedule`、`-DtSec` 互斥。循环预设不生成计划或逐批上传 |
| `-TargetIds auto` | MD_ZT 按 BIN 中出现的零基编号选取目标，也接受 `"0..9"`、`"0,2,5"`。真值随结果归档，真值标签和 BIN 槽号可不同 |
| `-CyclicMode off/auto/force` | 默认 `off`。路径 A 务必用 `force` 加正数 `-CyclicEpochStepSec` 按真实步长重建时间。`auto` 未检出回卷且无计划、无显式历元时，从 `frame_manifest.jsonl` 按 `dt_sec - 0.0012` 反推，采集若填 `0.2` 会得到 `0.1988 s` |
| `-CyclicStrategy best_cycle/merge_cycles` | 默认选最佳周期，或跨周期按历元择优。可传正整数 `-ExpectedCycleLength` 指定每周期帧数，省略则由 MD_ZT 推断 |
| `-ShowGui` | 须在服务器远程桌面内直接打开的 PowerShell 中运行。SSH 保留默认 `--no-gui`。与 `-Receiver udp`、`-NoIsarRender` 互斥 |
| `-NoSaveBin` | viewer 默认保存 BIN。长时间观摩用 `-ShowGui -NoSaveBin -MaxCpiFrames 0`，可另加 `-SavePng` 存图。预设不支持 `-NoSaveBin` |
| `-NoIsarRender` | 默认开启实时成像。关闭后默认只记录 BIN 和日志，与 `-SavePng` 互斥 |
| `-ViewerPhaseComp dominant/none` | 实时特显点补偿默认 dominant，none 关闭补偿。单帧离线参数为 `-PhaseComp` |
| `-ComputeBackend auto/opencl/cpu` | 默认 auto，可指定 OpenCL 或 CPU。仅改变实时 viewer 的计算后端 |

服务器远程桌面 PowerShell 中的 `capture start` 和上述四个预设均可加 `-ShowGui`。表中最后三项和 `-SavePng` 适用于 `capture start` 与普通采集预设的默认 `-Receiver viewer`，存图须显式开启。`eval_md_*.json` 中的 `cyclicInfo` 记录是否解卷、首末帧号、周期长度、完整周期数、选中周期及排除的回卷 CPI。

## 操作前核对

1. .1 只用 SD 卡 BOOT.BIN。确认 .2 的 COM23 已手动调偏。脚本只允许在 COM13 控制 .3 偏压。`-ColdBoot` 才会在预设内烧录 .3、.2。`-Yes` 跳过确认，仍须事先完成手工步骤。
2. 配置 DDS 前暂停 AWG B12 触发。AWG CH1 固定 0.5 Vpp / 0 V，CH3、CH4 均为 `frame_sync`，分别固定 0.8 Vpp / +0.4 V、1.0 Vpp / +0.5 V。请勿改写电平。
3. 检查 12000–12002 端口与旧进程。禁止向 `session_live_fixg5` 或已有采集日志的目录复采。查看未使能状态可在新会话执行 `.\bench\exp.ps1 arm -StatusOnly`，原始 VIO 日志在 `logs`。

## 在线调节 FFT 缩放

`$s` 为本轮会话绝对路径。`boot`、`arm`、`ila`、`fft-scale` 默认按模式选 `.2` 镜像（A → `fixg5_d2`，B → `dly_d3`）。`-Image` 只覆盖本次，后续读写也要选与板上 BIT 匹配的镜像。`arm` 未显式传入的缩放项保持不变，只有冷启动 `boot` 重烧 BIT 才自动恢复默认值。

**交互向导**　运行 `.\bench\exp.ps1 fft-scale -Session $s`，可加 `-Interactive`。`[S]` 刷新，`[W]` 修改（回车保留），`[C]` 清零复读，`[G]` 快采，`[M]` MATLAB 精评，`[Q]` 退出。

**非交互单行**　以下仅用于 `6us_d1`。先读状态，确认 G6 FFT 溢出再执行第二行。

```powershell
.\bench\exp.ps1 fft-scale -Image 6us_d1 -StatusOnly -Session $s
.\bench\exp.ps1 fft-scale -Image 6us_d1 -RcmcFftScale +1 -ClearOverflow -WatchMs 250 -Session $s
```

`-RangeFftScale`、`-RcmcFftScale`、`-RcmcIfftScale` 依次控制 G4 距离 FFT、G6 FFT、G6 IFFT。XFFT 从低位起每 2 bit 编码一级，`00/01/10/11` 分别右移 0/1/2/3 bit。`fft-scale` 支持 `0x` 十六进制、十进制或用 `+N/-N` 增减总右移量。

| 镜像 | 三路默认值（按上列顺序） | 溢出判读 |
|---|---|---|
| `6us_d1` | `0x0AAA / 0x000 / 0x2AA` | VIO `probe_in4[9:5]` 位 5–8 依次为 G4 lane 0、lane 1、G6 FFT、G6 IFFT，位 9 为 G9 总错误。`-ClearOverflow` 也清触发和主机参数粘滞状态 |
| `fixg5_d2` / `dly_d3` | `0x6AAA / 0x000 / 0x2AA` | 读状态自动加 Tcl `-check_ila`（`-CheckIla`），`isar_status[48]` 只报汇总错误，无法逐核定位或在线清零 |

**改完直接看 ISAR**　三机箱连续回放时无需重跑 `init`、`arm`、`dds`、`awg`。保持本会话 `relay` 运行，`.2` 上位机模式的 4 级 FIFO 为空会忽略触发。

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

**MATLAB 16 列精评**　对快照做精评时，`[M]` 需要 `[G]` 保存的 BIN，启动向导时请勿加 `-NoSaveBin`。非交互模式下 `-NoSaveBin` 需要正数 `-GrabFrames`，不能同时加 `-RunMatlabEval`。单用 `-RunMatlabEval` 取会话根目录最新完整 CPI，不搜索快照子目录。详见[分步流程第 3.3 节](../docs/THREE_CHASSIS_SCRIPTED_EXPERIMENT_WORKFLOW.md#33-在线调节三路-fft-缩放)。

## 6 µs 宽带双机箱回放

6 µs / 10–18 GHz 回波扫到 12 GHz 需 1.5 µs。`.1` 用 4.5 µs / 12–18 GHz 本振保持同斜率 1333.33 MHz/µs，推荐 +50 MHz 偏置，实际相对起点 +1.4625 µs 由脚本计算。200 MS/s 下 4096 点 FFT 截 1024 个 bin，距离窗宽 5.625 m。

1. `.1` 沿用 SD 卡固件，无需重编。暂停 B12，在 MATLAB `compileChassis18` 中把脉宽设为 4.5 µs，重新装载波形和标定表。
2. `.2` 手动调偏，AWG CH4 对齐 ISAR 起点。保持触发暂停，`$s` 设为本轮会话绝对路径。第一行只在冷启动时执行。确认 `hrrp boot PASS` 后再执行第二行。

```powershell
.\bench\exp.ps1 boot -Target hrrp -Image 6us_d1 -Session $s
.\bench\exp.ps1 arm -Target hrrp -Image 6us_d1 -DelayUs 0 -BiasKhz 50000 -RcmcRadius 80 -RangeFftScale 0x0AAA -RcmcFftScale 0x000 -RcmcIfftScale 0x2AA -ClearOverflow -Session $s
```

`arm -Image 6us_d1` 默认延时 0 µs、16 槽统一偏频 50000 kHz、半径 80 bin。上例显式写入三路缩放并清零。核对 `delay_us=0 enabled=0`、`effective_radius=80` 和缩放回读，详见[分步流程第 3.4 节](../docs/THREE_CHASSIS_SCRIPTED_EXPERIMENT_WORKFLOW.md#34-双机箱宽带回放)。

**免 `.3` 直推。** 跳过 RV 验包和常规中继。`--push-rv` 接受 `default10` 或与回放一致的目标 JSON（`R0_m`、`v_radial_mps`）。下面只离线检查步进本振报文。

```powershell
$cfg = Import-PowerShellDataFile .\bench\profiles\amd495_default.psd1
$plan = ".\results\plan_6us_$(Get-Date -Format 'yyyyMMdd_HHmmss_fff')"
& $cfg.Python "$($cfg.FpgaRoot)\repo\script\rv_hrrp_host_relay.py" `
    --push-rv default10 --push-to both --waveform-profile 6us_8ghz_lo4p5us `
    --lo-mode step2x10 --lo-bind 192.168.10.100 --lo-local-port 12000 --lo-sync-status --lo-relock-first `
    --push-frames 2 --push-period-ms 32 --output $plan --dry-run
```

`--dry-run` 不联网，会写 `rv_push_summary.json`。实推先启动 HRRP 接收器，核对出波模式和触发节奏，换新输出目录并去掉 `--dry-run`。`--push-to both` 先发 `.1` 一张表等 ACK，再发 `.2`。`lo` 只发 `.1`，`hrrp` 只发 `.2`（去掉 `--lo-*`）。`--push-frames` 和 `--push-period-ms` 只控制 `.2` 同一组距离、速度的重复发送次数和间隔。`.2` 无 ACK，须查完整 CPI。

在 RV 根目录用 MATLAB 运行 `startup_project; summary = sim_verify_6us_partial_lo();`（[仿真入口](../code/sim_verify_6us_partial_lo.m)）。触发配对、单帧实推与离线结果见[完整指南第 12 节](../docs/THREE_CHASSIS_END_TO_END_EXPERIMENT_GUIDE.md#第-12-节-双机箱宽带回放)。

## 三机箱分步自测流程

按 **1. 运动参数测量机箱 `selftest_count` → 2. 波形产生机箱 `selftest_dds` → 3. 匹配滤波机箱 `selftest_hrrp`** 逐项执行。每次换线先停触发和相关 RF 输出。三项均用 10 MHz 共参考，AWG CH3− 接示波器背侧 AUX，下降沿 0.4 V 触发。

| 步骤 | 接线与触发差异 | 默认 10 目标的验收判据 |
|---|---|---|
| 1 · `.3` | RV 中频抽头接示波器 CH2，AWG CH4 经功分至 `.3`。隔离 B12，连续播放 1.2 ms 短帧 | CH2 检出并匹配 10/10。UDP 连收 10 帧全部全检、无跳号，有 9 个帧间隔、10 个处理时延。选抓 ILA 时还须 `COUNT_ILA_TIMING_PASS` |
| 2 · `.1` | **断开 CH2 的 RV 抽头，将 `.1` 合路 12–18 GHz 射频经衰减器临时接至示波器 CH2**，无需拆 CH1 拍频抽头。核对衰减量与输入量程。SD 启动后保持 B12 暂停，推表后用 `zxt4` 恢复 33.2 ms 帧同步 | `LO_PUSH_PASS` 和 `LO_EVAL_PASS`，10 峰全匹配，无多峰，最大绝对误差 ≤ 0.5 µs、去公共偏置后最大相对误差 ≤ 0.05 µs |
| 3 · `.2` 联调 | 将 `.1` 合路 RF 接回混频器 LO 口，`.3` RV 中频抽头接回 CH2，核对 CH1 仍接拍频 −20 dB 抽头。AWG CH4 功分至两块接收板。手动核对 COM23，DDS 配置前停 B12 | 默认 ≥ 20 个完整 CPI，无 LO 错误。CH1 有效成像与逐目标 2D NCC 均齐全。RV、主机、HRRP 到达和 `.2` ILA 均有测时，处理至 MAC 最大值 ≤ 33.2 ms |

### 一键自测

先加 `-DryRun` 核对。以下每条分别执行，切换接线后再运行下一项。将前两轮 `SESSION=` 的目录短名分别写入 `selftest_calibration.json` 的 `countSession` 和 `ddsSession`，第三项 `.2` 联调即可复用，无需重复输入长路径。

```powershell
.\bench\exp.ps1 run-preset -Preset selftest_count -WithIla
.\bench\exp.ps1 run-preset -Preset selftest_dds
.\bench\exp.ps1 run-preset -Preset selftest_hrrp -CalibrationJson .\bench\profiles\selftest_calibration.json
```

预设在会话根写同名 `selftest_*_result.json`，通过时 `passed=true`。上例校验前置报告并自动校准。若只想校验，单独传 `-CountSelfTestSession` 和 `-DdsSelfTestSession`。缺省目录或自动校准时仅有原始测量文件，按提示人工确认。`-SkipPrereqCheck` 跳过前置检查。`-ColdBoot` 在第一项只烧 `.3`，第三项烧 `.3`、`.2`。第一项已有外部短帧时可加 `-SkipAwg`，`-WithIla` 可省略。

### 分步手动命令

单窗口下每组 `init` 后沿用当前会话。人工按表验收，单条命令不生成预设结果文件。

```powershell
.\bench\exp.ps1 init -Tag count
.\bench\exp.ps1 preflight -Preset selftest_count -WithIla
.\bench\exp.ps1 arm -Target count
.\bench\exp.ps1 awg -Waveform rv_rf
.\bench\exp.ps1 uxr -Channels CH2 -Process rv -AllowWithoutRelay
.\bench\exp.ps1 dryrun -MaxFrames 10
.\bench\exp.ps1 ila -Target count
```

**`.1` 自测前先在 M8195A 面板点 Stop，接好 AWG CH3+ → `.1` B12 并保持连线。** 热插拔 B12 产生的接触抖动沿可能让 `.1` 锁在随机相位。预设提示 `reconnected` 时只需确认连线，切勿拔插。保持 AWG 停止输出，依次运行 `dds` 和 `dds-push`。若旧循环仍在运行（`busy=1`），`dds` 会自动停止旧循环，等板卡空闲后清队列并重试一次配置。

已载入 `zxt4` 时，推荐按下方分步操作，或给 `run-preset -Preset selftest_dds` 加 `-SkipAwg`。确认 `LO_PUSH_PASS` 后在 M8195A 面板点 **Run**，核对 33.2 ms 帧同步，再运行 `lo-eval`。外部 33.2 ms 触发源也可用 `-SkipAwg`，同样在推表成功后才开启。

若 AWG 仍是 `.3` 自测的 1.2 ms 短帧，使用默认 `selftest_dds` 预设。分步时去掉下方 `preflight` 的 `-SkipAwg`，确认 `LO_PUSH_PASS` 后执行 `.\bench\exp.ps1 awg -Waveform zxt4 -Session $s`。该命令自动启动 33.2 ms 输出，无需再点 Run。

`lo-eval` 默认跳过 1.2 ms 静默窗，在 CH2 以 **40 GSa/s** 采满 PRI 0 的 1.0 ms，共 40 Mpts，低于双通道每路 50 Mpts。40 GSa/s 是原生档位（160/4），高于 12–18 GHz 本振所需的 36 GSa/s，且是 200 MSa/s 的 200 倍。请求 64 GSa/s 可能被量化到 80 GSa/s，导致记录截断。改档时按实际采样率和可用存储深度核对时长。

```powershell
$s = (.\bench\exp.ps1 init -Tag dds) -replace '^SESSION=', ''
.\bench\exp.ps1 preflight -Preset selftest_dds -SkipAwg
# 确认 .1 SD 启动完成，zxt4 已载入，AWG 为 Stop，B12 保持连接，衰减后的合路射频已接至 示波器 CH2
.\bench\exp.ps1 dds -Session $s
.\bench\exp.ps1 dds-push -Session $s
if ((Read-Host '确认 LO_PUSH_PASS 后启动 33.2 ms 输出，核对 背侧 AUX 负沿 0.4 V 和 CH2 本振输入就绪后输入 YES') -ne 'YES') { throw '暂停采集' }
.\bench\exp.ps1 lo-eval -Session $s -SampleRateGSa 40 -CaptureDurationMs 1.0 -TimebaseDelayMs 1.2 -PushedTableJson "$s\lo_pushed_table.json"
```

```powershell
.\bench\exp.ps1 init -Tag hrrp
.\bench\exp.ps1 preflight -Preset selftest_hrrp
.\bench\exp.ps1 arm
.\bench\exp.ps1 dds
.\bench\exp.ps1 awg -Waveform zxt4
.\bench\exp.ps1 dryrun -MaxFrames 3 -CalibrationJson .\bench\profiles\selftest_calibration.json
.\bench\exp.ps1 capture start -MaxCpiFrames 20 -DtSec 0.0012 -CalibrationJson .\bench\profiles\selftest_calibration.json
.\bench\exp.ps1 capture wait -WithUxr -WithIla -AutoStop
.\bench\exp.ps1 eval-single
.\bench\exp.ps1 eval-latency
```

`zxt4` 复合波形的 RV 段与间隙共占 `1.2 ms`，ISAR 首脉冲从 `t = 1.2 ms` 开始。单帧联调时，在 `capture start` 中传入 `-DtSec 0.0012`，中继将 `.3` 在 `t = 0` 测得的距离前推 `v × 1.2 ms`，供 `.1` 和 `.2` 使用，避免拍频整体偏高。暂不用自测校准文件时，两条命令均可去掉 `-CalibrationJson` 及其路径，沿用默认偏移或显式指定 `-RangeOffsetM`、`-LoOffsetUs`。

`capture wait` 从本会话的 `logs\capture_meta.json` 读取 `capture start` 设置的 `-MaxCpiFrames`。启动时未限帧或需覆盖目标时，在 `wait` 上指定正整数 `-MaxCpiFrames`。默认最多等 180 秒，可用 `-WaitTimeoutSec` 调整。

满帧后，中继保持运行，`-WithUxr` 先采集 CH1 并做 ISAR 处理（可加 `-NoPlots`），`-WithIla` 再导出 `.2` ILA。`-AutoStop` 在成功或失败后停止本会话所有受管进程，包括后台 AWG 进程。也可用 `capture status` 查看进度、`capture stop` 手动停采。

`uxr -Process none` 保留原采集速度，`rv` 处理 CH2，`isar` 处理 CH1，`both` 处理所选通道。`uxr\uxr_*.json` 记录 `processing.rv`、`processing.isar`。逐目标查看图像质量和 NCC，脚本不设统一 NCC 分值门槛。

离线复核 RV 时，`hil_inspect_uxr_capture` 优先读取 `*_ch2.mat`，`hil_rv_live_debug` 还会查找 `rv_debug_ch2_*.mat`。两者均排除 `lo_debug_*`，无 CH2 回波时回退到历史 `*_ch3.mat`。`hil_lo_live_debug` 优先读取 `lo_debug_ch2_*.mat`，只接受高于 36 GSa/s 的射频记录，历史 CH4 用 `captureMatPath` 指定。

**手动复核拍频与成像**　打开 [`code/hil_isar_live_debug.m`](../code/hil_isar_live_debug.m)，设置 `sessionDir`。默认 CH1 以 200 MSa/s 实采 33.3 ms，覆盖 32 ms 拍频。可用 `captureSource='file'` 回放 MAT 或 `'workspace'` 复用 `dsoCapture`。`motionSource='auto'` 依次尝试 `manifest`、`rv_csv`、`truth`。改 `rcmcRadiusBins`、`phaseCompMode`、`motionRangeOffsetM` 后只重跑第 3、4 节，比较同帧结果。

`plotTargetIndex` 可取标量（默认 `1`）、向量（`1:10`、`[1 3 5]`）或 `'all'`。多目标时按网格绘制各目标的二维 ISAR 图。`plotRangeHalfWidthM=[]` 时，单目标显示完整距离轴，多目标按各自主峰 `±3 m` 放大。设为 `Inf` 显示全轴，正标量指定半宽（米）。只调显示参数时，重跑第 4 节即可。

**评估上位机 HRRP-UDP 矩阵**　[`code/hil_hrrp_udp_eval.m`](../code/hil_hrrp_udp_eval.m) 默认读取 `sessionDir` 下最新完整的 `cpi_*.bin`，也可用 `binFile` 指定文件。默认以 `phaseCompMode='VARIANCE_UNIT'` 做特显点补偿和 ISAR 成像，可改为 `'NONE'` 对比。桌面按 `Ctrl+Enter` 逐节运行，SSH `-batch` 设 `figVisible='off'`、`enableSaveOutputs=true`，将两张 PNG 和逐目标 CSV 导出到会话的 `hrrp_eval\<时间戳>`。

`lo-eval` 默认使用 **DSOZ592A CH2 @ 40 GSa/s**。改采其他通道时，在 `lo-eval` 或 `run-preset -Preset selftest_dds` 中传 `-Channel 1..2`（如 `-Channel 1`），同步调整接线。`lo_eval_*.json` 的 `channel` 优先记录采集文件中的实际通道。

`lo-eval` 支持 40、50、64、80、128、160 GSa/s。`-CaptureMat` 离线读取，`-NoPlots` 关闭预览。无静默窗的单次突发可在模式 B 用 `dds -CycleMode single`，配合稀疏触发和 `lo-eval -TimebaseDelayMs 0`。`eval-latency` 输出 `latency_summary.json`，详见[分步流程与时延口径](../docs/THREE_CHASSIS_SCRIPTED_EXPERIMENT_WORKFLOW.md#三机箱分步自测流程)。

## P0-1 · 示波器采集（`uxr`）

```powershell
.\bench\exp.ps1 run-preset -Preset single_zxt4 -Mode A -Tag p01 -MaxCpiFrames 20 -WithIla -WithUxr -DryRun
```

预设依次新建会话、预检、等待人工确认、配置板卡与 DDS、上传单帧、收 3 帧 RV 验包，然后先启接收器再启中继。采满 20 个完整 CPI 后，中继继续运行到 ILA 和示波器采集 完成。检查 `uxr` 下 CH1 的 32 个拍频脉冲和 CH2 的 RV 记录，核对 `complete`、`minSnrDb` 和 `peakHz`。停止采集后自动评估最后一个完整帧。只做采集可加 `-NoEval`。

## P0-2 · 拍频居中

```powershell
.\bench\exp.ps1 run-preset -Preset single_zxt4 -Tag lo095 -LoOffsetUs -0.095 -RangeOffsetM -90 -WithUxr -DryRun
.\bench\exp.ps1 run-preset -Preset single_zxt4 -Tag lo070 -LoOffsetUs -0.070 -RangeOffsetM -90 -WithUxr -DryRun
```

每轮只改一个变量。比较各会话 `eval_single` 中同一目标的 `shiftRgBins`、`ncc` 和示波器峰频，按偏移是否减小决定下一步方向。可用 `eval-single -BinIndex 1 -Waveform zxt4 -NoPlots` 重新评估第一帧。若复用已确认的连续波形，传 `-SkipAwg` 并在 DDS 配置后恢复触发。

## P0-3 · RCS 与多历元

### 阶段 2 · 先建 H3 波形库，再从磁盘回放

在仓库根目录执行。`awg-cache` 不需要 `init`，不读写 `.current_session`，不连接仪器、不占 UDP 端口。[H3 变速十目标](profiles/targets_h3_varvel10.json) 保留默认初距和加速度，径向速度从 3468 到 3808 m/s 逐目标递增。工程投影采用 `Mach=340`、`g=10` 和 45°。文件只给平动真值，H3 由 `-MicroMotionMode coneSwingSpin` 选择。

```powershell
$truth = '.\bench\profiles\targets_h3_varvel10.json'
$zxt = '.\cache\h3_zxt4'
$rcs = '.\cache\h3_rcs10'
$build = @{TargetsJson=$truth; MicroMotionMode='coneSwingSpin'; Epochs='0:0.2:2.0'; MaxThreads=8}
.\bench\exp.ps1 awg-cache start -LibraryDir $zxt -TargetModel zxt4 @build
.\bench\exp.ps1 awg-cache status -LibraryDir $zxt
.\bench\exp.ps1 awg-cache logs -LibraryDir $zxt -Tail 30 -Follow
# 如需中断，另开窗口执行 stop；确认进程退出后，重复原 start 接续。
.\bench\exp.ps1 awg-cache stop -LibraryDir $zxt
.\bench\exp.ps1 awg-cache start -LibraryDir $zxt -TargetModel zxt4 @build
# 第二版另用一个目录，建议上一版完成后启动。
.\bench\exp.ps1 awg-cache start -LibraryDir $rcs -TargetModel rcs10 @build
```

- 默认后台 `BelowNormal`，不指定 `-MaxThreads` 时使用约一半逻辑核。`-Foreground` 同步等待；`-DryRun` 只预演。后台使用本机 CIM 脱离 SSH，需要本机进程创建权限。`cache_job.json` 记录 MATLAB PID 与两路日志路径，`logs -Stream stderr` 查看错误。
- 每帧 130 块，4,249,600,000 字节；每版 11 帧约 46.75 GB，两版约 93.5 GB，另留日志和文件系统空间。首帧 `exactScan` 后按真实峰值 × 1.20 统一缩放，逐块写小端 `int16`（CH1 DAC + CH3/4 `frame_sync`）。检查 `waveform_library.json` 的 `clippedSamples`；若削波，请在新目录用 MATLAB `bench_awg_cache_build` 增大 `headroomScale` 或指定 `fixedPeakScale`。
- `stop` 在块边界生效，保留 `.bin.part` 和 `.state.json`。不要手工拼接、修改或删除断点。重跑会跳过完整帧、截掉断点以后的残字节；首次扫描未完成时重新扫描。模型、微动、目标、历元或缩放设置变化须换目录。以 `progress.json` 的 `completed` 和日志 `AWG_CACHE_DONE` 为准。

发波前用 `init -TargetsJson $truth` 分别建好单帧会话 `$s` 和各批会话 `$b1` 等。`-FromCacheDir` 不重新生成或量化波形，不接受 `-Waveform`、`-TargetModel` 或 `-TargetsJson`。将 `$zxt` 换为 `$rcs` 即可切换库。

```powershell
.\bench\exp.ps1 awg -FromCacheDir $zxt -EpochSec 0.2 -Session $s
.\bench\exp.ps1 awg -Stop -Session $s
$batch = @{FromCacheDir=$zxt; CyclicSequence=$true; FramesPerBatch=3; OverlapFrames=1; BatchIndex=1; Session=$b1}
.\bench\exp.ps1 awg @batch -ScheduleOnly
.\bench\exp.ps1 awg @batch
# 采集完成后
.\bench\exp.ps1 awg -Stop -Session $b1
```

上述普通库单帧默认 0 s，按 1 ns 容差匹配并连续 ARB 播放。循环默认全库、Sequence，可用 `-Epochs "0:0.2:0.8"` 选子集。四帧须确认容量并传 `-FramesPerBatch 4 -MaxBatchSamples 8589934592`。`-PlaybackMode arb` 可拼接回退。每批独立会话，预览与上传参数保持一致，按下文循环流程采集、解卷。

### 单目标 H3 试验组与 21 帧紧凑回放

在仓库根目录运行下列命令，按顺序为默认列表的第 5 个目标生成三套独立波形。各项微动参数可单独省略，省略时沿用工程默认值。频率单位为 Hz，角度单位为度。自旋频率和进动半角允许为零，进动、摆动频率须为正，摆动上限不得低于下限。

```powershell
$compact = @{TargetModel='zxt4'; TargetIndices='5'; MicroMotionMode='coneSwingSpin';
             Epochs='0:0.1:2.0'; CompactZeroRuns=$true; Foreground=$true}
.\bench\exp.ps1 awg-cache start @compact -LibraryDir .\cache\h3_a -SpinHz 1 -PrecessionHz 1 -PrecessionAngleDeg 10 -SwingHz 1 -SwingMinDeg -5 -SwingMaxDeg 5
.\bench\exp.ps1 awg-cache start @compact -LibraryDir .\cache\h3_b -SpinHz 1.25 -PrecessionHz 1.5 -PrecessionAngleDeg 8 -SwingHz 2.5 -SwingMinDeg -6 -SwingMaxDeg 6
.\bench\exp.ps1 awg-cache start @compact -LibraryDir .\cache\h3_c -SpinHz 2 -PrecessionHz 2 -PrecessionAngleDeg 12 -SwingHz 3 -SwingMinDeg -4 -SwingMaxDeg 7
```

`-CompactZeroRuns` 在双标记量化后按 5,120 点分组。仅连续至少 12 组全零字才用共享零段重复播放，任何非零标记都保留。每帧的 `.cbin` 顺序存放小端 `int16` 有效段，`.runs.json` 记录文件偏移和循环次数。断电后原样重跑，按 `.state.json` 截短 `.cbin.part` 的未提交尾部。清单的 `microMotionParams` 是六个生效值，改参数、格式或历元请换目录。

以 B 组为例，先生成计划。预览通过并完成台架配置后再发波，每组用独立会话。

```powershell
$s21 = (.\bench\exp.ps1 init -Mode A -Tag h3_b -TargetIndices 5) -replace '^SESSION=', ''
$cycle = @{FromCacheDir='.\cache\h3_b'; Session=$s21; CyclicSequence=$true; PlaybackMode='sequence';
           FramesPerBatch=21; OverlapFrames=0; MaxBatchSamples=8000000000L}
.\bench\exp.ps1 awg @cycle -ScheduleOnly
Get-Content -LiteralPath "$s21\awg_cyclic_batch.json" -Raw -Encoding UTF8 | ConvertFrom-Json
# 核对计划并完成台架配置后执行
.\bench\exp.ps1 awg @cycle
# 采集结束后执行
.\bench\exp.ps1 awg -Stop -Session $s21
```

核对 `cycleLength=21`、`numBatches=1` 和 `validEpochsSec=0.1:0.1:2.0`。首帧用于回卷，剩余 20 个有效历元。逻辑长度 `logicalSamplesAwg` 为 44,620,800,000 点，实际占用 `samplesAwg` 为 5,120 加各帧 `activeSamples` 之和。单目标预计约 4.5–6.1 GSa，以计划为准。紧凑库单帧自动用 Sequence，循环只支持 Sequence。若需 22 帧，在新目录改用 `Epochs='0:0.1:2.1'` 并设 `FramesPerBatch=22`。

### 阶段 2 · 单帧成像验证

完成接线、预检、DDS 与校准后，在新会话 `$s` 中执行。`-EpochSec` 为 RV 起始历元（秒，默认 0），`zxt4` 和 `rcs10` 可互换，发波和评估选同一模型。需要 DSOZ592A 同步核对拍频时，给 `capture wait` 加 `-WithUxr`。

```powershell
.\bench\exp.ps1 awg -Waveform rcs10 -EpochSec 0.2 -Session $s
.\bench\exp.ps1 capture start -DtSec 0.0012 -MaxCpiFrames 10 -NoRvError -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $s
.\bench\exp.ps1 capture wait -AutoStop -Session $s
.\bench\exp.ps1 awg -Stop -Session $s
.\bench\exp.ps1 eval-single -Waveform rcs10 -BinIndex last -Session $s
```

### 阶段 2 · M8195A 16G MARK 重叠循环与自动合并

每批新建同一模式、同一目标配置的会话，重启中继以重锁 `.1`。下例 `$k` 依次取 1 到 5，记下每批 `$bk` 路径为 `$b1` 至 `$b5`。需要 FEKO RCS 时各批均改用 `-TargetModel rcs10`。

```powershell
$k = 1
$bk = (.\bench\exp.ps1 init -Mode A -Tag "cycle$k") -replace '^SESSION=', ''
Set-Variable -Name "b$k" -Value $bk
.\bench\exp.ps1 awg -Waveform multiframe -TargetModel zxt4 -Epochs "0:0.2:2.0" -CyclicSequence -FramesPerBatch 3 -OverlapFrames 1 -BatchIndex $k -Session $bk
# 确认 AWG_TX_DONE 后执行
.\bench\exp.ps1 capture start -CyclicPlayback -EpochStepSec 0.2 -CompensateRvDelay -MaxCpiFrames 10 -NoRvError -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $bk
.\bench\exp.ps1 capture wait -AutoStop -Session $bk
.\bench\exp.ps1 awg -Stop -Session $bk
```

- 3 帧默认预算 8,000,000,000 点，重叠 1 帧，11 个 RV 历元分 5 批。4 帧共 8,499,200,000 点，确认容量后显式传 `-FramesPerBatch 4 -MaxBatchSamples 8589934592`，采集改为 `-MaxCpiFrames 12`。共 4 批，尾批向前补成 `[1.6, 1.8, 2.0]`。
- 默认 `-PlaybackMode sequence`，可加 `-PlaybackMode arb` 回退为单段循环。`-ScheduleOnly` 可先写计划。停采后运行 `awg -Stop` 停播关输出，`capture stop -Service awg` 只管理进程。若等待时报 LO 错误，仍需停播，检查清单和已保存帧数，必要时重采该批。
- 保留 `awg_cyclic_batch.json`、`cpi_*.bin`、`rv_frames.csv`、`frame_manifest.jsonl` 和可选 `hrrp_frames.jsonl`。全部批次完成后执行一次下列命令，四帧方案只列前四批。

```powershell
.\bench\exp.ps1 eval-md -Sessions "$b1,$b2,$b3,$b4,$b5" -BatchFrameSelection cyclic
```

按各批计划强制解卷，默认 `-CyclicStrategy best_cycle`，可改为 `merge_cycles`。排除回卷首相位和 LO 报错的 HRRP，保留有效 RV。两路按物理历元分别在 1 µs 容差内去重，优先保留无 LO 错误且目标较全的记录。按时刻升序从 CPI 0 重编号后送 MD_ZT，逐目标至少 9 个有效锥尖峰才做模式识别。

核对 `eval_md_*.json` 的 `batchCyclicInfo`、`deduplicatedEpochsSec` 和 `mergedEpochsSec`。齐帧时得到 10 个成像历元（0.2 至 2.0 s），四帧方案重复的 1.8 s 只计一次。`mergedRvEpochsSec` 含 11 个时刻（0 至 2.0 s），`tip_trajectories_*.csv` 用 ISAR PRI 0 时刻（0.2012 至 2.0012 s）。`eval_md_*.csv` 查看 `selectedMode`。

无批次 JSON 时，按批号顺序传 `-ExpectedCycleLength 3 -CyclicEpochStepSec 0.2` 或等价的 `-EpochStepSec 0.2`，默认 `-OverlapFrames 1`。从零等步长推算时假设满批，短尾方案还须给出完整 RV 计划，如 `-ExpectedCycleLength 4 -EpochStepSec 0.2 -Epochs "0:0.2:2.0"`。

### 模型选择与计划单播

**MATLAB 微动入口**　在线 `awg -Waveform` 在 `bench/matlab/bench_awg_tx.m` 中使用 H1；离线 `awg-cache start` 用 `-MicroMotionMode` 选择，默认 H3。两种目标 JSON 都只管平动，缓存回放以库清单为准。

- H0 静止锥尖 `'spin'`（完全停止自旋再设 `spinFrequencyHz = 0`），H1 纯进动 `'coneSpin'`（在线默认），H2 纯摆动 `'swingSpin'`，H3 进动 + 摆动 `'coneSwingSpin'`（建库默认）。
- 离线建库时可用上述六个命令行参数覆盖 `config/rv_isar_default_config.m` 中的默认值，库内全部目标共用这些标量。默认 `spinFrequencyHz`、`precessionFrequencyHz`、`swingFrequencyHz` 均为 1 Hz，`precessionHalfAngleDeg` 为 10°，`swingAngleMinDeg`、`swingAngleMaxDeg` 分别为 −5°、+5°。

```powershell
.\bench\exp.ps1 run-preset -Preset single_rcs10 -Mode A -Tag rcs -DryRun
.\bench\exp.ps1 run-preset -Preset multiframe -TargetModel rcs10 -Epochs "0:0.2:2.0" -Tag md11 -DryRun
```

> **模式 A 换批必须重锁 `.1`。** `setMotionCycle(1.2, 32)` 仅在 `ARM` 后首个 B12 上升沿启动，此后按 `33.2 ms` 自由循环，后续 B12 只参与切表、不重置相位。中继的 `--lo-relock-first` 仅在启动后收到首帧有效 RV 时执行一次 `STOP → CLEAR → PUSH_MOTION → ARM`。路径 B（`-UseSchedule` 单播）不停中继、停 AWG 重烧会失步。循环播时手动停机，`.2` FIFO 也未必留着末帧参数。实板推荐本节上方的重叠循环方案。

**路径 B · 计划分批**　`awg -Waveform multiframe` 和 `run-preset -Preset multiframe` 的 `-Epochs` 均填 RV 段起始历元，如 `"0:0.2:2.0"`。`epoch_schedule.json` 保存 `epochs`、`isar_delay_s = 0.0012`、`rv_ref_offset_s = 0`，不存逐帧 `dt_sec`。`-UseSchedule` 与 `-DtSec` 互斥。中继按 `--epoch-schedule` 自动计算 `dt_k = epochs[k+1] - epochs[k] + isar_delay_s - rv_ref_offset_s`，本例在 `frame_manifest.jsonl` 记录 `dt_sec = 0.2012`。

多帧默认 `zxt4`、11 个历元、每批 1 帧。为 `dryrun` 提供 3 次 RV 触发后暂停，避免额外脉冲。脚本按最后一个 `rv_frame_id` 加 1 并按 uint32 回卷，确认后生成 `epoch_schedule.json`。预演以 0 占位。正式采集每批核对 RV 与转发清单，末条应为 `no_next_epoch`。RV 第 k 帧用于下一帧，预设在停止前等待至少 N−1 个完整 CPI。`-SkipAwg` 仍生成计划，由外部逐批提供触发。`-WaitTimeoutSec` 默认 180 秒，分别适用于采满和每批回读，不含 MATLAB 上传耗时。超时或校验失败会清理已启动的采集服务。

手工分批时，先在已初始化和配置好的会话中核对实际首帧号。下面的 42 仅作示例。完整帧需要 2,124,800,000 点（64 GSa/s × 33.2 ms）。计划单播的 `awg` 默认上限 2e9 点，规划器会拒绝超限。确认本机段容量后显式给出上限，预设按一帧所需点数传参。

```powershell
$plan = @{ Waveform='multiframe'; TargetModel='zxt4'; Epochs='0:0.2:2.0'; FirstFrameId=42; FramesPerBatch=1; MaxBatchSamples=2124800000L }
.\bench\exp.ps1 awg @plan -ScheduleOnly -DryRun
.\bench\exp.ps1 capture start -UseSchedule -DryRun
.\bench\exp.ps1 awg @plan -BatchIndex 1 -DryRun
.\bench\exp.ps1 capture status
```

保持同一计划，确认每批 RV 帧号后再上传下一批，直至第 11 批。不同计划会被拒绝。采完用 `capture stop`，再评估。`eval-md` 默认按计划和清单恢复 RV 时刻 `epochs` 与 ISAR 时刻 `epochs + 0.0012`，不用再加。显式 `eval-md -Epochs` 按 CPI 升序填 **ISAR 首脉冲绝对时刻**（对应 RV 历元加 `0.0012 s`），可同时传等长的 `-HrrpFrameIds`。查看 `eval_md` 下每次独立的 CSV 和 JSON，`numFrames` 为该目标有效历元数，达到 9 才满足识别门槛。

```powershell
.\bench\exp.ps1 eval-md -TargetIds "0..9" -TipGateBounds "-0.85,-0.36" -TipGateOffset 0 -NoPlots -DryRun
```

### 保留 K = 1 逐历元循环与普通合并

按上述单帧路线，依次将 `-EpochSec` 设为 `0:0.2:2.0 s` 中的单个值，每次新建独立会话。保持 `-DtSec 0.0012`，不用 `-CyclicPlayback` 或 `-UseSchedule`。首帧 `RV(t_k)` 驱动后续稳态 `ISAR(t_k + 0.0012)`。11 批采齐后用下例第一行。

**多批次独立会话联合评估**　按历元顺序给出绝对路径或 `-SessionRoot` 下的短名（下例 `e00` 至 `e20` 须换成实际目录名）。`-BatchFrameSelection last` 默认每批选 CPI 最大的完整帧，`all` 选全部完整帧，只用于已按历元排序且无重复、无错配的数据。`-EpochStepSec` 填**相邻选中帧的真实物理间隔**，不加 `0.0012 s`。`bench_eval_md_zt.m` 从 0 起按该步长生成 ISAR 首脉冲相对时刻，按 `rv_time = isar_time - 0.0012` 还原 RV 时刻，与单帧采集的帧内偏置一致。非等间隔或需保留绝对起点时，用 `-Epochs` 给出与选中帧等长、严格递增的 ISAR 首脉冲绝对时刻。

```powershell
.\bench\exp.ps1 eval-md -Sessions "e00,e02,e04,e06,e08,e10,e12,e14,e16,e18,e20" -BatchFrameSelection last -EpochStepSec 0.2
.\bench\exp.ps1 eval-md -Sessions "batch1,batch2,batch3" -BatchFrameSelection all -EpochStepSec 0.2 -TrackGateM 800
```

结果默认另存于 `eval_md_merged_<时间戳>\eval_md`。逐目标锥尖轨迹见 `tip_trajectories_*.csv` 和 PNG，汇总 JSON 的 `tipCsvPath`、`pngPaths` 记录路径。`-NoPlots` 跳过 PNG。

> 重复同一 `t=0` 帧时，手工采集仍用 `-DtSec 0.0012` 补偿帧内时差。离线测试关联时可模拟 ≤ 0.1 s 的间隔（如 `-EpochStepSec 0.0332`）或放宽 `-TrackGateM`。轨迹可能近似直线，重复帧不能替代真实微动历元。

## 后台运维

```powershell
.\bench\exp.ps1 awg -Waveform zxt4 -Background -DryRun
.\bench\exp.ps1 capture status
.\bench\exp.ps1 capture logs -Service awg -Tail 30
.\bench\exp.ps1 capture logs -Service awg -Stream stderr -Tail 30
.\bench\exp.ps1 capture stop -Service awg -DryRun
```

SSH 下后台 AWG 通过本机 CIM 脱离登录会话，需具备创建本机进程的权限。`logs` 下保留配置、摘要和双流日志。峰值扫描期间可能暂时没有输出。检查 `AWG_TX_DONE` 或 `AWG_SCHEDULE_DONE` 及对应摘要，进程退出本身不能证明成功。`capture stop` 默认处理本会话所有托管进程，可指定 `receiver`、`relay` 或 `awg`。停止上传进程不会关闭仪器已经在播放的输出。

## 离线回归

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\bench\tests\test_bench_exp_cli.ps1
```

同时给测试脚本传 `-OfflinePython`（Python 可执行文件）和 `-OfflineFpgaRoot`（47DR_ISAR_HRRP_UDP 工程根目录），可追加合成 CSV、A/B 离线推表和 count ILA 解码校验。MATLAB 在仓库根目录运行以下回归，使用模拟仪器和临时会话。

```matlab
startup_project
assertSuccess(runtests({'tests/test_hil_instrument_drivers_mock.m', ...
    'tests/test_bench_matlab_wrappers.m','tests/test_hil_rcs_streaming.m', ...
    'tests/test_hil_awg_sequence.m','tests/test_hil_awg_cache.m', ...
    'tests/test_bench_eval_md_zt_multisession.m'}))
```
