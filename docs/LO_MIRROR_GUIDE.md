# 单根 LFM 的 DAC0 辅助扫频与四相标定

本节对应 [100 µs 回放实验](RAW_ADC_REPLAY_GUIDE.md) 中的信号产生机箱。目标是降低 14.8 GHz 换路前的镜像，重点观察它与主波互拍经过 45–55 MHz 的区间。18 GHz 脉尾、换路后的镜像和接收机光电转换需分别检查。

**当前四个动作全部离线。** 脚本只读写本机文件，无 DDS 网络收发、AWG 启停、示波器控制或板卡烧写。现有 `dds`、`replay`、`raw`、`oeo` 的上机流程保留。新版单根 LFM 固件的寄存器和报文未确定，`probes.mat` 与 `correction.mat` 是 MATLAB 单脉冲描述，不能直接交给旧的十段上传函数。仿真目录里的系数仅供测试。

## 1. 准备编译环境

在 RV_ISAR_Path 项目根目录运行 Windows PowerShell 5.1。`-TxMatlab` 指向提供原版 `+multilfm/compileChassis18.m`、`compileDac.m` 和 `reference/+dac_math` 的目录。`-ModelFile` 使用原 100 µs 实测标定模型。`-StartUs` 为 1 ms 帧内起点，默认 0，按 2.5 ns 量化。以下 64.0225 µs 来自此前回放，重新上机要核对实际链路时延。开发机上的示例为

```powershell
Set-Location D:\MatlabProj\RV_ISAR_Path
$ErrorActionPreference = 'Stop'
$exp = '.\bench\exp.ps1'
$tx = 'D:\FPGAProj\UDP_Jumbo_motion_2x10\DDS_MultiLFM_UDP\MATLAB'
$model = '.\results\capture_uav_20261225_1543\chassis18_H.mat'
$common = @{TxMatlab=$tx; ModelFile=$model; StartUs=64.0225}
& $exp help mirror
& $exp mirror simulate @common -DryRun
$sim = (& $exp mirror simulate @common) -replace '^MIRROR_SESSION=',''
Get-Content "$sim\verification.json"
```

AMD495 的旧版编译和标定文件通常在以下位置。复制本次修改的 bench 和 docs 到独立目录再使用，保留原服务器配置和原标定。

```powershell
$dds = 'M:\FPGAProj\lms\DDS_MultiLFM_UDP_motion_2x10'
$common = @{TxMatlab="$dds\MATLAB"; ModelFile="$dds\build\compress_20261207_232359\chassis18_H.mat"; StartUs=64.0225}
```

省略路径时优先使用包内 `bench\raw\tx` 或配置文件的 DdsRoot。仅 `simulate` 可显式加 `-ModelFile unity` 做接口测试，仍需编译器。可用 `-SessionRoot` 修改输出根目录。每轮新建 `results\lo_mirror\mirror_动作_时间_随机码`。`-DryRun` 只检查 CLI 和打印拟执行的 MATLAB 配置，不写文件。`MIRROR_OK` 表示动作执行完成，复测指标见 `verification.json`。

## 2. 固件对接约定

| 项目 | 默认值及语义 |
|---|---|
| 主波形 | 12–18 GHz 上扫 100 µs，6.4 GSa/s，640000 点，400 MHz 下每字 16 点 |
| DAC1 | 原第二奈奎斯特区通路，零基 [0,298667) |
| DAC0 正常段 | 原第一奈奎斯特区通路，[298667,640000)，换路点在字内 |
| DAC0 辅助段 | [294880,297120)，相对脉首 46.075–46.425 µs，2240 点，共 140 个字 |
| 辅助频率 | 正斜率，约 3.1645→3.1855 GHz。共用 DAC1 同一数字上扫的起点、初相参考和步进，18 GHz 变频后跟踪下扫镜像 |
| 包络 | 首尾各 50 ns 半余弦，辅助开始和结束按字量化。探测幅度默认 0.25，上限 1，相对 DAC0 同频 LUT 的系数 |
| 拟合 | 差频 45、47.5、50、52.5、55 MHz，检查范围 30–80 MHz，每点用 160 ns Hann 窗，窗口间有重叠 |

编译使用 [bench_mirror_compile](../bench/matlab/bench_mirror_compile.m) 从原标定取一整根的两路描述和补偿表。[bench_mirror_plan](../bench/matlab/bench_mirror_plan.m) 额外生成 DAC0 的有效区间和逐字系数。每个 plan 具有以下字段。

- `mainWords` 为 8×2 uint32，列为 DAC0、DAC1。每列按旧数字接口存起止样点、48 位频率原点、48 位有符号步进、49 位相位原点，多字低位在前。`cal` 为 4096×2 原始校正字。
- `aux.words` 为 8×1，仍以主脉冲样点 0 为共同原点，额外的数字相移已经写入相位原点。`aux.phaseDeg` 是记录值，不能再加一次。基线的 `aux.enabled=false`，辅助字全零。
- `aux.coeff` 是有效字对应的独立复增益，已包含 DAC0 同频 LUT、辅助幅度和边缘窗。高 16 位为幅度除数 65536，低 16 位为相位整圈码。不可再乘同一个 LUT。`aux.wordStartSample` 为各字首样点，`aux.lutIndex` 为 MATLAB 一基索引。字中点用于查表。
- `baseline_dac.mat` 和 `corrected_dac.mat` 保存 640000×2 single 归一化实数波形。要检查任一探测波，在 MATLAB 的 bench/matlab 路径下调用 `dac = bench_mirror_samples(probes(3))`。参考用数学余弦，未包含新版 ROM、末级舍入、时钟或输出码格式。

新版 DDS 至少要有能力在 DAC1 主扫频期间，独立给 DAC0 产生同方向的数字短上扫，并在换路后恢复 DAC0 原下扫。辅助增益、相位和包络要与正常 DAC0 扫频独立。若新版只能按频率索引一张公共表，需另行映射辅助时窗，不能用直接改共用 LUT 的方法替代。接入时先核对相位符号、幅度单位、字内换路、地址顺序和限幅。修改补偿系数后重新生成五态计划，保留基线以便退回。

## 3. 新版适配后的采集与四相标定

先离线编译五个状态。以下三个动作分别创建新会话。第二、第三个动作需要先获得相应的实测文件。

```powershell
$prep = (& $exp mirror prepare @common -ProbeGain 0.25 -MaxAuxGain 1) -replace '^MIRROR_SESSION=',''
Get-Content "$prep\plan.json"
Get-Content "$prep\captures.json"
```

按 [三机箱联调手册](THREE_CHASSIS_END_TO_END_EXPERIMENT_GUIDE.md) 的 LO 单机自测接线，合路 RF 经衰减接示波器 CH2，保持外部参考、触发、通道、增益、衰减和采样率一致。提前检查两条模拟路径的幅度余量。先看 `probes.mat` 的 `labels` 和 `probes`。每次选择一根，顺序为基线、数字初相 0°、90°、180°、270°。每次记录独立的 MAT 文件，示波器电压不能按记录分别归一化。先观察基线和小信号探测，检查削顶和换路瞬态。适配前没有自动发射或采集指令。

复制 `captures.json`，保留批次号和标志，在每一行填写文件和脉冲起点。文件路径可用绝对路径，也可相对清单所在目录。每个 MAT 应含 `capture.voltageV` 实数电压向量（V）、`capture.sampleRateHz`（Hz，大于 36 GSa/s）和可选的 `capture.channel`。示例单行如下，时间仅作格式示例。

```json
{"label":"p090","file":"p090.mat","pulseStartUs":[64.1606,1064.1606]}
```

- `pulseStartUs` 用实际本振脉首相对该文件首样点的时间（µs），按递增顺序填写。覆盖每个脉冲至少 45.52–46.50 µs 的波形，建议额外保留两侧余量。裁剪记录的起点允许为负。单个脉冲可用一个数字。
- 若沿用 `hil_lo_live_debug` 输出，先核实其延时表参考。对使用 1.2 ms 空置时间的历史记录，换算为 `MeasuredUs + 1200 - 1e6*capture.timeOriginSec`。新版按实际触发参考换算，不能直接套用原空置时间或设定延时。
- 每一状态内先联合拟合上下扫、中心泄漏和直流，再对所列脉冲做功率平均。两路相对幅相必须稳定。出现通道或采样率不一致、标志不符、同一文件被重复指定、拟合窗越界、四相功率不符合相干叠加等问题时先检查原始记录和接线。

```powershell
# 填完五态清单后
$cal = (& $exp mirror calibrate -Session $prep -CaptureManifest "$prep\captures.json") -replace '^MIRROR_SESSION=',''
Get-Content "$cal\calibration.json"
# 新版适配器播放 correction.mat 中的 corrected，独立采集并填入 verify_capture.json 后
$check = (& $exp mirror verify -Session $cal -CaptureManifest "$cal\verify_capture.json") -replace '^MIRROR_SESSION=',''
Get-Content "$check\verification.json"
```

`calibrate` 生成 `powers_v2.csv`、`correction.mat`、`corrected_dac.mat` 和 `calibration.json`。标定后不要重新指定主波形、探测增益或时窗。`gainLimited=true` 表示求解幅度超过设定上限，实际已限幅。`verify` 需要同一批次的独立 `corrected` 文件，输出图和逐频点 CSV。`verify` 不会自行重新拟合。

### 相位方向和求解

令 r 是数字探测幅度，B 是换路前镜像复幅度，Q 是数字相位为零时辅助探测在高侧 RF 的复响应，φ 为数字相移。经 18 GHz 下边带变频，高侧功率满足

```text
P(φ) = |B + Q exp(-jφ)|²
C = conj(B) Q = [(P0 - P180) + j(P90 - P270)] / 4
|Q|² = |C|² / Pbaseline
w = -r Σ C / Σ |Q|²
```

求和取 45–55 MHz 的五个窗口，得到一个固定数字复权重。正负号已经包含变频共轭。若新版 DDS 的初相方向有变，需要用小信号实测重核。四相平均功率扣除基线应接近 |Q|²。程序同时检查两对反相功率和的一致性及探测期间主峰变化。仅凭功率不能自动识别互换的 90° 和 270° 文件，需核对标签并独立复测。

## 4. 结果判读及复算

`imageReductionDb` 以五个窗口镜像功率之和计算，正数为降低。`beforeDbc`、`afterDbc` 各以同期主峰为参考，因此两者之差与绝对镜像降低量可以不同。`minReductionDb` 为带内最弱抑制。主峰相位相对同次脉首后 45.60 µs 的参考窗比较。`worstOutsideIncreaseDb` 仅检查 30–80 MHz 网格中目标区外的点。`meetsTrialGoal` 是可供首轮试验参考的组合指标，采用带内功率降低至少 15 dB，主峰幅度变化不超过 1 dB，相对相位变化不超过 5°，带外最大增强不超过 3 dB。它不代替板卡、光链路和 ISAR 验收。

默认仿真用 64 GSa/s 模拟示波器电压、独立噪声和采集初相。按编译字重建局部相位与辅助包络，假定主通路稳态校正有效。仿真在 25 MHz 偏移处假设镜像/主峰为 0.357、单位辅助响应为 0.37、辅助反泄漏为 0.028，频率相关的幅相变化见 [合成模型](../bench/matlab/bench_mirror_synth.m)。没有实测辅助通路，模型不覆盖开关瞬态、器件饱和、跨触发相位漂移或光链路非线性。

| 辅助时窗（µs） | 镜像降低（45–55 MHz） | 主峰最大变化 | 带外最大增强 |
|---|---:|---:|---:|
| 46.000–46.500 | 15.73 dB | 0.224 dB | 2.82 dB |
| 46.075–46.425（默认） | 15.73 dB | 0.224 dB | 0.02 dB |

上述结果为 12 月 25 日归档标定表的离线模型试算。默认窗内最弱点约 12.52 dB。实际应检查窗口边缘、换路后和全脉冲杂散，再依次复测仅本振的 raw ADC、带回波的干扰与导频比及成像质量。模拟系数不能复用为实测系数。

以下命令可从已完成的仿真单独重跑文件拟合与验证，输出仍保留 `simulated=true`。

```powershell
$recal = (& $exp mirror calibrate -Session $sim -CaptureManifest "$sim\captures.json") -replace '^MIRROR_SESSION=',''
& $exp mirror verify -Session $recal -CaptureManifest "$sim\verify_capture.json"
& .\bench\tests\test_mirror_cli.ps1
matlab -wait -batch "addpath('bench/tests'); test_mirror_offline('$sim')"
```
