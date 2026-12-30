# 双机箱无人机回波回放与原始拍频成像

**单根 LFM 的 14.8 GHz 镜像抑制**　使用 [DAC0 辅助扫频与四相标定](LO_MIRROR_GUIDE.md)。先执行 `.\bench\exp.ps1 help mirror` 查看离线入口。新版 DDS 适配前，以下 `replay lo/calibrate/run` 仍按原有方式发射，不会自动加载辅助段或四相结果。

在 AMD495 的 Windows PowerShell 5.1 中执行。入口是 `bench\exp.ps1 replay`。同一发布目录提供了 `bench\raw\tx` 和 `bench\raw\lib` 时，回放优先使用包内的单根 LFM 客户端和成像函数。保留服务器既有配置、标定和固件。实验只用 .1 和 .2，无需 .3、RV 中继或 HRRP 镜像。

## 1. 本实验验证什么

[三机箱手册第 12 节](THREE_CHASSIS_END_TO_END_EXPERIMENT_GUIDE.md#第-12-节-双机箱宽带回放)的设想是原始 10–18 GHz、6 µs 回波配 12–18 GHz、4.5 µs 本振。本振相对回波起点晚 1.4625 µs。现用 digital_dac 编译器在这一斜率下报 `MultiLFM:DacSlope`，且 100 µs 标定有独立的扫频描述。`replay check` 只做编译探测，不绕过限制，也不授权短波形上机。

**当前执行路径为 100 µs 重建回放。** `prepare` 读取之前 `scope_extract` 的未校正复数 HRRP 缓存。4096 格窗口已经限制距离范围。沿距离维做 IFFT，取后 3/4 对应的 12–18 GHz 部分，按 LO × conj(RF) 的约定取共轭，调制到 64 GSa/s、100 µs 的新扫频。角反和无人机各用一个幅度比例，保留组内段间幅相差。原始 10–12 GHz、窗外信号、原 6 µs 瞬态及绝对功率不在此验证范围内。不得据此声称原始短脉宽直放通过。

相同斜率 K≈60 MHz/µs，AWG CH1 回波起点为 PRI 内 65 µs。标称 LO 提前 50/60 µs，按 400 MHz 时钟量化。匹配滤波机箱在模拟域去斜后，单路 200 MSa/s 实 ADC 采集约 50 MHz 的差频。必须实测前端通带、差频、混频方向和时钟稳定性。100 µs 对应 20000 点，实际有效重叠略短。脚本在检测到前沿后 1.5 µs 开窗，取 19200 点即 96 µs，FFT 补至 20000 点。5.76 GHz 有效扫频对应约 2.60 cm 分辨率，距离格间隔约 2.50 cm。

## 2. 离线准备与预演

以下变量在同一 PowerShell 窗口复用。首次从独立包运行时核对输出 `REPLAY_PROFILE` 和 `RAW_PROFILE`。服务器现有配置为 AWG 192.168.1.4、示波器 192.168.1.3。项目模板的地址可能不同。若系统按默认策略禁止脚本，使用本机允许的脚本执行方式，例如在当前窗口启动 `powershell.exe -NoProfile -ExecutionPolicy RemoteSigned`，不改系统策略。

```powershell
Set-Location 'M:\MatlabProj\lms\scope_isar_20261224\replay_100us_20261225_0908'
$ErrorActionPreference = 'Stop'
$exp = '.\bench\exp.ps1'
$lib = "$pwd\echo_library"
$dest = "$pwd\results"
& $exp help replay
& $exp replay check -SessionRoot $dest
if (!(Test-Path "$lib\replay.json")) { & $exp replay prepare -LibraryDir $lib }
& $exp raw prepare -DryRun
& $exp replay lo -DryRun -SessionRoot $dest
& $exp replay calibrate -DdsSelfTestSession "$dest\example_lo" -DryRun
& $exp replay run -LibraryDir $lib -CalibrationJson "$dest\example.json" -DryRun
```

`prepare` 仅生成 `envelopes.mat` 和元数据，真正的射频样值按段流式合成。换缓存用 `-EchoCache` 和新 `-LibraryDir`。原始目录下需有 `corner.mat` 和 `uav.mat`，各含 20×4096、520×4096 的 h 与匹配的 cfg、prior。直接从源码运行且没有配套驱动时，给 check、lo、calibrate、run 和 stop 传 `-TxMatlab` 指向具备 prepareBurst 和 OnArmed 的 MATLAB 目录。

首次准备 a4_r2 或换镜像时执行 `& $exp raw prepare`，按 [Raw ADC 手册](RAW_ADC_ISAR_EXPERIMENT_GUIDE.md) 配套准备 FPGA 文件、FSBL 和镜像。此命令离线生成平台文件。不要覆盖已有不匹配的发布件。使用自定义 `-RawRoot` 时在 prepare、boot、status、calibrate、run、abort 的命令中保持一致。

AMD495 的 SSH 会话如未设置 MATLAB_JAVA，脚本对 MATLAB 2026b 临时选择本机 Vivado 目录下已测试的 JRE 11，退出后恢复原环境。不要忽略 `replay check` 的 JVM 或标定文件报错。配套驱动中的计划时长按早期 33.2 ms 模式打印，实际以 `RAW_PLAN`、AWG 段表和接收事件为准。

### 2.1 从量化的 AWG 段仿真到成像

在有本节仿真脚本的包中，从实际包的根目录运行以下命令。使用已准备的 `echo_library` 和 .1 的 `chassis18_H.mat`。需要 MATLAB、Signal Processing Toolbox 和至少 8 GB 空间。若源码仓库没有配套的驱动，指定 `-TxMatlab` 和 `-ModelFile`。仿真不连接仪器、网口或串口。

```powershell
.\bench\exp.ps1 replay simulate -LibraryDir "$pwd\echo_library" -SessionRoot "$pwd\results"
```

按输出的 `REPLAY_SIMULATION` 路径查看结果。每次创建新目录。默认 18 组，每组 32 个 PRI，无前导。一轮 576 ms，含 36 根导频、20 段角反、520 段无人机。CH3、CH4 在每组开始后 5 µs 同时给出标记，首根 RF 相对标记延迟 65 µs。终止沿需要下轮开头的 CH4。

- `awg/mark.i16le` 按物理段号串接 545 段，每点两个小端字节，低字节为 CH1 的有符号 8 位码，高字节最低两位为 CH3 和 CH4。配套 `segments.csv` 按点给偏移和长度，`sequence.csv` 给出复用顺序。不可直接将拼接文件当连续 ARB 播放。程序逐段回读并核对模拟上传的段长、字节和、序列表与标记。实机仍由 `replay run -LibraryDir` 使用相同的生成函数逐段装载。
- `dds_compiled.mat` 是零附加路径差下的预编译示例。根据十段描述字恢复 DDS 相位，用现有实测 H 和量化 LUT 估计稳态增益。假设理想带通重建、同一时基、换路无额外瞬态。模型和校正表使用同一份标定，不能独立证明本振实测精度。
- `rf/rx/adc.i16le` 使用 64 GSa/s 实混频，FIR 依次抽取 64 倍和 5 倍，补偿滤波器群时延。按单位振幅 26000 码、白噪声标准差 8 码和量化步长 4 码模拟 int16 数据。这些设定没有测量前端增益、实际噪声或有效位数。对照 `ideal` 从同一批复包络直接算差频，以 int16 单码步长存储，无附加噪声。两组使用同一套后处理。默认 `Robust` 采用多段稳健对齐、目标窗相邻复内积和 Hamming 窗。用 `-ReplayFocus Legacy` 才启用旧版的 −6 dB 特显点门限。
- `comparison.png` 显示无人机全多普勒图和零频附近细节。`comparison.json` 记录全幅线性幅度 Pearson 相关、去除 |归一化多普勒| ≤ 0.02 后的相关、主峰位置和误差。`correlation.csv` 是每段 HRRP 的复内积模除以两向量范数的乘积。仿真文件带 SIM 标记，不能用于实采验证或链路标定。

### 2.2 可选的扰动与距离对齐对照

在发布包根目录中打开 MATLAB，令 `root` 为上一步输出的 `offline` 目录。以下五组仿真另需约 2 GB，同一组目录存在时不会覆盖。只做其中一组也可以。此处定义的抖动是回波和 LO 的相对时延逐 PRI 独立变化。脚本对解析差频施加对应的瞬时射频相移，没有重新生成带抖动的原始载波和包络边界。通带起伏为假定的 ±1 dB、±10°。信噪比按全部无人机有效窗的均方功率和附加白噪声功率计算。

```matlab
addpath('bench/matlab','bench/tests','functions','bench/raw/lib')
test_replay_impairments(root,20,0,false);
test_replay_impairments(root,20,50,false);
test_replay_impairments(root,20,0,true);
test_replay_impairments(root,20,50,true);
test_replay_impairments(root,10,150,true);
compare_replay_alignment(root);
```

扰动测试继承仿真时的聚焦模式。`compare_replay_alignment` 固定该模式的相位处理和方位窗，分别重算旧版相邻累计筛选和新版稳健距离对齐。输出 `alignment.csv` 中的 `gatedCorr`、`robustCorr` 各自以该对齐算法的理想图为参考，只衡量重复性。`robustVsGatedIdeal` 比较稳健结果与旧式对齐参考。未校验真实几何和横向尺度。

## 3. 上电与 LO 自测

**从这里开始会操作设备。** 先停触发和相关射频，保存需保留的 AWG 段表和仪器设置。按手册核对参考时钟、负载、信号极性、量程和衰减。AWG CH3+ 接 .1 B12，CH3− 接示波器 AUX，CH4 按原接法到 .2 C14。若改变功分接法必须重新测端接后的电平。保持 B12 接线，避免带电插拔引入额外触发。

1. .1 使用原有 SD 卡启动。将合路 LO 经衰减器接示波器 CH2，CH1 监看拍频抽头。保持 AWG Stop，确认 .2 没有正在进行的采集。
2. 运行下列命令。预检后按提示确认已接好线。脚本调用现有 dds、dds-push、lo-eval，自测用 10 个时延点、33.2 ms 循环，AWG CH1 关闭，CH3+ 位于帧首，.1 内部静默 1.2 ms。示波器 CH2 以 40 GSa/s 采首个 PRI。结束时停 AWG、停 .1 并清队列。

```powershell
$lo = (& $exp replay lo -SessionRoot $dest | Where-Object { $_ -like 'REPLAY_LO=*' }) -replace '^REPLAY_LO=', ''
Get-Content -Encoding UTF8 -Raw "$lo\selftest_dds_result.json"
```

检查 passed、10/10 匹配、缺失与多余数为零，以及 `lo.commonOffsetUs`。这是示波器参考面的本振公共偏移。若 LO 检查失败，先排除触发、衰减、量程和 .1 状态。不要借用另一轮或另一套标定的通过文件。

## 4. 激光器及拍频时延标定

停输出后把 .1 LO 恢复到去斜机箱 LO 端，AWG CH1 接其 RF 端，拍频送 .2 ADC。按台架规程现场检查激光器状态、光功率、偏压和模拟链路，COM23 仅人工调节。`-LaserConfirmed` 记录操作员已完成确认，脚本不读取激光器遥测。没有确认就不要执行带此开关的命令。

```powershell
& $exp raw boot -SessionRoot $dest
& $exp raw status -SessionRoot $dest
$lead = 0
$pilot = (& $exp replay calibrate -DdsSelfTestSession $lo -LaserConfirmed -LeadUs $lead -SessionRoot $dest |
    Where-Object { $_ -like 'REPLAY_SESSION=*' }) -replace '^REPLAY_SESSION=', ''
$cal = (Get-ChildItem -LiteralPath $pilot -Filter calibration.json -Recurse -File |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
if (!$cal) { throw '没有合格的时延标定' }
Get-Content -Encoding UTF8 -Raw $cal
```

先核对 COM21 的 RFDC 和时钟状态。标定默认两个 CPI，先扣一次 LO 公共偏移。两个已知点交替回放，第二个 RF 上移 6 MHz，正差频应随之降低 6 MHz。要求导频与静默区功率比高于 10 dB、频差误差小于 0.25 MHz、主拍频漂移小于 0.3 MHz、前沿偏差小于 0.8 µs。错误、镜像、满量程或无回波均应先查 `pilot.csv` 和示波器。

标定给出 RF 相对 LO 的等效时延、ADC 可见前沿和下一次 LO 起点。正差频 f（MHz）偏高时，LO 起点向后修正 (f−50)/60 µs。`nextStartUs` 已包含 .1 公共偏移和拍频修正，不再二次扣除。

## 5. 一次采完全部回波并成像

```powershell
$run = (& $exp replay run -LibraryDir $lib -CalibrationJson $cal -LaserConfirmed -LeadUs $lead -SessionRoot $dest |
    Where-Object { $_ -like 'REPLAY_SESSION=*' }) -replace '^REPLAY_SESSION=', ''
& $exp raw verify -Session $run
Get-ChildItem "$run\eval_*"
# 可选，只重算成像，不再触发
& $exp replay eval -Session $run
# 同一份 ADC 用旧流程复算，输出另一个 eval_* 目录
& $exp replay eval -Session $run -ReplayFocus Legacy -PhaseMinPowerDb -6
```

1. 每个 PRI 为 1 ms。CH4 每组一次，CH3+ 默认和 CH4 对齐，.1 为无静默单次 burst，预装一张 32×10 表。每行十个 10 µs 描述符共同形成一根 100 µs 扫频。AWG 的 CH1、CH3 和 CH4 装表后先不启动，等待 TX_READY、RX_READY 和 VIO RAW_ARMED 同一 SID 就绪。
2. 一轮为 18×32=576 个 PRI。第 1–12 个为导频，13–32 为角反，33–552 为连续 520 段无人机，553–576 为导频。默认 18 个 CPI、19 个 CH4 沿、576 ms、115200000 点、230400000 字节。每个源段仅用一次。AWG 循环跨过终止沿后停播，接收端在终止沿关闭采集。若显式多采，成像仍取第一轮。
3. 检查 `dds_delays_us.csv`、`slots.csv`、`tx_frames.csv`、`replay_plan.json`、`rx\events.csv`、`cpi_index.csv`、`RAW_PASS.txt`。`-NoEval` 仅跳过成像。结果目录 `eval_*` 含导频和距离像诊断、`profiles.mat`、`corner.mat`、`uav.mat`、PNG 和 `summary.json`。查看 `summary.json` 的 `focus`、`uav.alignment`、`uav.phaseMode` 和 `uav.window`，默认分别为 `robust`、`irls`、`ADJACENT_PROFILE` 和 `HAMMING`。
4. 首次使用零前导时实测每组首末 LO 和拍频。若 .1 在无间隙组边界拒绝、漏表或出现抖动，保留失败日志，以 `$lead = 1200` 重新做导频和回放。此时每组首段前有 1.2 ms 空闲，跨组发射起点间隔为 2.2 ms。原示波器的段间隔也未经证实，频轴按源段归一化。数字计数和 CRC 通过不能证明相参。

### 5.1 100 µs 回放的默认成像设置

`replay simulate`、`replay run` 自动成像和 `replay eval` 共用下表。选择 `-ReplayFocus Robust` 或省略该参数即可使用新流程。若需对照，以 `-ReplayFocus Legacy` 重算。`-PhaseMinPowerDb` 只适用于 Legacy，显式设置时必须同时选择 Legacy。所有改动都在采集后的 MATLAB 处理中。导频标定、实测数据验证、AWG、DDS 和 FPGA 时序保持原样。

| 环节 | Robust | Legacy |
|---|---|---|
| 角反校正 | 用最强角反段强散射窗的快时间相位校正两组数据 | 同左 |
| 无人机距离对齐 | 1–4 段复相关，全部 2070 对做稳健迭代 | 相邻累计轨迹筛选后做一次加权拟合 |
| 无人机相位 | 对齐后 460–565 格，共 106 格，整窗相邻内积 | 特显点，平均功率门限默认 −6 dB |
| 角反自身成像 | 插值峰对中，以第 513 格为相位参考 | 插值峰对中，特显点相位 |
| 方位 FFT | Hamming 窗，4 倍补零 | 矩形窗，8 倍补零 |

两种模式均保留原距离格上的 `image`、`phased` 和 `aligned`，新增局部图 `fineImage`、`fineHrrp`、`fineRangeM`。距离显示用 8 倍快时间补零，格间隔 3.125 mm，物理分辨率仍约 2.60 cm。无人机图同时显示全多普勒和 ±0.035 周期/段的局部图，距离范围 ±0.70 m。局部图按本图峰值显示 −35 至 0 dB。独立归一化和不同的 FFT 长度会改变图像熵与像素尺寸，不能直接用两种模式的熵比较清晰度。

### 5.2 配准原理与排查

1. 对每对间隔 1、2、3、4 段的复距离像，计算复相关绝对值。快时间末尾补零到 4 倍长度，在峰值附近做三点抛物线插值。记录峰位差 `deltaBins` 和按两行范数归一的峰高 `rho`。相邻段的公共相位旋转不会改变相关模值，但多个相近散射峰可能互换强弱。
2. 令第 i 段位移为 sᵢ，观测为 dᵢⱼ，残差 rᵢⱼ = sⱼ − sᵢ − dᵢⱼ。固定第一段为零以消除整体平移的不确定性。旧版先将相邻差累计成路径，只保留与该路径相差严格小于 1 格的约束。相邻段误选峰后，正确的跨段观测也可能被拒绝。
3. 新版保留所有观测，初始按 ρ² 乘方程两侧。每轮先用上一次的位移求 r，再按 ρ² / √(1 + (r/c)²) 乘本轮方程两侧，重新解稀疏最小二乘。目标中平方残差的实际权重为 ρ⁴ / (1 + (r/c)²)。初始解后迭代 8 次，c 依次为 4、2、1、0.5、0.25、0.25、0.25、0.25 格。每次重新计算权重。此法约束段对之间的一致性，允许真实的距离大跳变。若许多相关峰同时指向同一错误位置，仍可能失败。
4. 对位移加统一常数，使各行插值峰减位移的中位数为零。应用分数格平移。相邻两段在目标窗内逐格共轭相乘再求和，取复和辐角作相位增量。首段因子为 1，其余段乘以累计相位的负指数。整窗指对齐后约 ±1.32 m 的目标窗，并非全部 1024 格。无有效相邻内积时报错，不自动切换到特显点。
5. 查看 `uav_track.csv` 的逐段位移、相位因子角和相邻相关。Robust 额外输出 `uav_pairs.csv`，其中 `priorResidualBins` 给出末轮更新前的残差，`lastWeightRatio` 为相对初始 ρ⁴ 的权重比例，`finalResidualBins` 为最终残差。`outlierCount` 统计绝对残差超过 1 格的段对，并不表示丢弃脉冲。应结合位移曲线、导频和图像一起判断。

## 6. 触发数、停机和验证范围

- `raw run` 缺省 151 个 CPI、前导 1200 µs，保持历史行为。`-CpiCount` 设为 1–1023，`-LeadUs` 设为 0–1200 µs，步进 10 µs。示例 `& $exp raw run -CpiCount 17 -LeadUs 0 -DryRun`。该命令仍关闭 CH1。`replay run` 至少 18 个 CPI，`replay calibrate` 默认 2 个。
- a4_r2 模式 2 持续采样。首沿开始，超过 min_in 后的第一个沿结束，max_in 防止无结束沿。计数由受控帧周期以及首尾沿决定。新参数采用 N 个标称周期上下各半个周期的界限，离线逐一核对 N+1 个沿和 CRC。原 151×33.2 ms 保留原界限。每轮容量 1024 个事件，含起点、终点及异常沿。实际长度还受 RAM、硬盘和持续吞吐限制。接收固件的模式 0 是单窗，模式 1 是多窗，其长度另由 span_in 指定，本脚本沿用模式 2。
- 出错先检查输出。`& $exp replay stop` 尝试停止 AWG 和 .1。接收器仍忙时先 `& $exp raw status`，核实 SID 后用 `& $exp raw abort -Sid 实际会话号` 放弃该次接收。任何异常轮次均保留日志，新采集使用新 SID。不要在正常采集时抢占 UDP 12000/12001。
- 已完成离线编译、模拟 VIO、循环 UDP 对端和模拟拍频处理检查。真实 100 µs 回放、光链路状态、32 ms 连续触发、本振时延、相参及上板图像需台架验收。数字验证不替代这些检查。
