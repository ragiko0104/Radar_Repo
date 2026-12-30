# OEO 单目标去斜实验 · Mirror 方案 A · 200 µs

**12–18 GHz 上扫，脉宽 200 µs，PRI 1 ms，标称调频斜率 30 MHz/µs。** 采用一根本振，连续采集 5.016 s。每 33 ms 保留一个静默时隙，预计得到 4864 个有本振的脉冲。

本包用于 amd495 的交互式 PowerShell。先让 AWG 和信号产生机箱连续工作，观察示波器、在线调节本振，再在保持时基的状态下启动 Raw ADC。只需一台 M8195A、一台 DSOZ592A、信号产生机箱 `.1` 和采集机箱 `.2`。OEO 自行发射。程序不操作 OEO、示波器、激光器、偏压口或第三台机箱。

**本机负责信号产生板卡 .1，AMD495 负责匹配滤波机箱 .2 的加载。** .1 使用 DDS_SingleLFM_47DR_Mirror 的 Mirror 2020.2 配套固件，.2 沿用 a4_r2。串口用于查看初始化日志，具体启动拨码和本机下载连接留待上板前核实。联调期间仍由 AMD495 通过两路业务网口控制 .1、接收 .2，避免本机同时占用 DDS 控制通道。采集脚本不会烧写 .1。

本包包含联调脚本、Mirror MATLAB 客户端和原机箱标定文件副本。解压到独立目录，保留原工程与已有 app。包内只支持本页和 [独立同步检查](OEO_SYNC_1MS.md)涉及的命令。不包含烧写文件。

标定文件保留原始 100 µs 探针的元数据和频响。程序先按原条件核对标定和频段映射，再为 200 µs 重新生成扫频描述符。两路 8192 个补偿字与旧版一致。若更换射频链路、增益或工作点，请重新评估补偿是否适用。首次使用先检查 200 µs 的包络、14.8 GHz 换路附近的幅相和扫频斜率。

## 先做离线预演

在包根目录执行下列命令。脚本只做 MATLAB 单根预览、逐样点验证、模拟 AWG 和 PowerShell 命令预演。不需要 VISA 连接、业务网口和板卡。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\bench\oeo_preview.ps1 -StartUs 35.1676
```

目标输出包含 `OEO_WAVEFORM_OK`、`OEO_MIRROR_MOCK_OK`、`OEO_MIRROR_OFFLINE_OK`。35.1676 µs 量化为 35.1675 µs。预演输出中打印的控制命令没有执行。

单独观察源码的单根模式可以在 Mirror 工程的 `DDS_MultiLFM_UDP` 下运行下列 MATLAB 命令。在本包根目录运行时，把第一行换为 `addpath('bench/raw/tx','bench/raw/tx/reference')`。

```matlab
addpath('MATLAB','MATLAB/reference')
p = run_single_lfm("preview",WidthUs=200,PeriodUs=1000,DelayUs=0, ...
    PulseCount=32,ReuseChassis18=true);
```

默认关闭复用，其他脉宽及原 100 µs 示例仍按原规则校验。显式复用要求原始实测表，拒绝单位补偿。单根模式的 32 脉冲只用于预览整根波形。正式联调用下面的循环模式，勿同时启用两个驱动。

## 1. 接线与先决条件

先按 [CH2 独立同步检查](OEO_SYNC_1MS.md) 观察相邻 OEO 脉冲。该检查使用每 1 ms 一次的 AWG 标记，需要隔离 B12 和 C14。结束检查并停掉标记后再按本节接线。切换至方案 A 后重新核对相对起点，AWG 每 33 ms 同时给两块板发送一对标记，板内有效 PRI 仍是 1 ms。

先关相关 RF 输出，按实际端接核对电平、衰减、偏压和允许输入功率。先用已知延时的有线回环或静止强目标。确保机箱的 10 MHz 输出和产生本振的实际时基同源，避免将两个输出相连。

| 连接 | 现场检查 |
|---|---|
| `.1` 10 MHz → M8195A REF CLK IN | AWG 选择 External 10 MHz，64 GSa/s。若有参考分配器，建议还给 `.2` 分配相同参考，核对两端锁定 |
| M8195A REF CLK OUT → DSOZ592A 10 MHz IN | REF OUT 选择外部参考，RCD1 和 RCD2 均为 1。示波器 Setup → Horizontal 启用外部 10 MHz，确认已锁定 |
| DSOZ592A 100 MHz OUT → OEO 参考输入 | 先按实际负载测输出，核对 OEO 输入要求。确认 OEO 的 1 ms PRI 也跟随参考。共参考不保证脉冲初相重复 |
| AWG CH3+ → `.1` B12，CH3− → 示波器 AUX | B12 上升沿，AUX 下降沿 0.4 V。标记源端 0.8 Vpp、偏置 +0.4 V |
| AWG CH4 → `.2` C14 | 上升沿，沿用现场功分接法。源端 1.0 Vpp、偏置 +0.5 V。B12 和 C14 为 LVCMOS18，改直连先复核负载与电平 |
| `.1` 合路 12–18 GHz → 去斜 LO | 只作本振。不要将 `.1` 接到发射天线。每个有效 PRI 只有一根 200 µs 上扫，十个 20 µs 描述符连续拼接 |
| OEO → 发射链路，接收回波 → 去斜 RF | 示波器 CH1 监看拍频抽头，CH2 可接安全衰减后的 OEO 抽头或包络。OEO 不需要提供触发 |
| 两业务光口 → amd495 | 主机 192.168.10.100，UDP 12000 和 12001 空闲，建议全路径 MTU 9000，主机至少 8076 |

AWG 参考设置只读核对，程序不改写时钟源。示波器和 OEO 锁定由现场确认。配置依据见 [M8195A 手册](https://www.keysight.com.cn/cn/zh/assets/9018-04320/user-manuals/9018-04320.pdf#page=221)和 [DSOZ592A 所属 Z 系列手册](https://www.keysight.com/cf/en/assets/9018-04051/user-manuals/9018-04051.pdf#page=37)。

## 2. 离线预演和接收板准备

在 AMD495 使用现有现场目录 `M:\OEO_A_200us_20261225_1236`。将本包解压为与 `app` 同级的 `OEO_Mirror_A`，保留原 `site.psd1`、`raw` 和 `sessions`。从新目录打开 PowerShell。本发布包内的备用 profile 已按现场配置设置 AWG 为 `192.168.1.4`，示波器为 `192.168.1.3`。源码的 OEO 预演单独使用 AWG 备用地址，其他命令的默认地址保持原样。按实际接线确认 `RAW_PROFILE` 输出，程序连上 AWG 后须回读 M8195A 型号。以下命令显式使用服务器原有 profile。若未传 `-Profile`，采集脚本优先使用现场文件，找不到时使用包内配置。不要用脚本包替换服务器原有 profile。

```powershell
Set-Location 'M:\OEO_A_200us_20261225_1236\OEO_Mirror_A'
$b = Import-PowerShellDataFile -LiteralPath ..\site.psd1
.\bench\exp.ps1 help oeo
.\bench\exp.ps1 raw prepare -DryRun @b
.\bench\exp.ps1 oeo run -StartUs 0 -DryRun @b
```

预演应显示 `pulseUs=200 priUs=1000 rfGHz=12-18 segmentUs=20 adcSamplesPerPulse=40000` 和 `cpis=152 edges=153 periodUs=33000 leadUs=1000 pulses=4864 samples=1003200000 bytes=2006400000`。预演不连接设备，也不检查服务器是否已安装所需文件。

- `.1` 需支持 digital_dac、单根与整形状态回读、扩展 SET_BURST 循环和 PUSH_BURST。驱动下发普通双 DAC 图像，再核对原生单根模式、DAC0 辅助和脉尾降幅均关闭，确认静默 1 ms、32 行和循环状态后才启动标记。
- `.2` 使用 `pl_udp_raw_adc` a4_r2，默认目录 `M:\FPGAProj\lms\pl_udp_raw_adc_tests\20261223_091440_a4_r2`。镜像准备、许可、JTAG、串口和故障检查见 [Raw ADC 手册](RAW_ADC_ISAR_EXPERIMENT_GUIDE.md)。本页的射频接线、标记和时序优先。
- 使用有 JVM 和 VISA 的 MATLAB、Vivado/Vitis 2020.2、Python 3。频谱分析额外需要 NumPy 和 Matplotlib。录波进程预留 2192 MiB 内存，每轮建议至少 3 GB 可用磁盘。
- `-TxMatlab` 可显式指定适配后的 Mirror MATLAB 目录。否则优先使用包内 `bench\raw\tx`，在开发机上可自动定位 `D:\FPGAProj\DDS_SingleLFM_47DR_Mirror\DDS_MultiLFM_UDP\MATLAB`。标定默认取该目录下 `calibration\chassis18_H.mat`，也可显式传 `-ModelFile`。核对 `OEO_TX_MATLAB` 和 `OEO_MODEL`，不要混用旧 2×10 客户端。现场使用上一级的 `site.psd1` 指定接收发布件及会话目录。

首次在服务器准备接收发布件时运行 `raw prepare`。确认 JTAG、COM21 和实际板卡后，再按需临时加载 `.2`。已加载本版并正常工作时只检查状态。

```powershell
.\bench\exp.ps1 raw prepare @b
.\bench\exp.ps1 raw boot @b
.\bench\exp.ps1 raw status @b
```

## 3. 在线调时延和采集

**以下操作会更换 AWG 波形段与序列表、清空并启动 .1 队列。** 确认接线和参考锁定，保存要保留的仪器状态。CH1 输出保持关闭。程序不会停止外部 OEO。

```powershell
.\bench\exp.ps1 oeo run -StartUs 0 @b
```

1. 记下 `OEO_SESSION` 目录和本次 SID。等待终端显示实际 `StartUs` 和表号。AWG 的 CH3 和 CH4 在每个 33 ms 周期同时上升，脉宽 1 µs。**首个 1 ms 静默由 .1 在板内产生**，示波器 AUX 到首根本振的标称时延为 1000 µs 加 StartUs，另加实测固定链路延时。不要再将 CH3 延后 1 ms。
2. CH2 先观察 OEO 包络相对 AUX 的位置和漂移。把估算的目标回波起点折回 1 ms 内，扣除本振公共延时。两路斜率相同且起频差可忽略时，LO 比回波早或晚约 1.6667 µs 对应约 50 MHz。先确保落在 0–800 µs 可设范围。若相位落在不可用区间，停止后重新选取相对启动位置并重新找峰，不要把 大于 800 µs 的起点 直接钳位。
3. 在同一窗口输入**绝对起点，单位 µs**，例如 `65.1675`，回车后等待实际表号更新。步进 0.0025 µs，对应约 75 kHz。可反复输入，不要停播 AWG。以 CH1 的拍频为准，先试增加 0.1 µs，主峰应变化约 3 MHz，确认方向后按每 MHz 对应 0.033333 µs 微调。例如当前为 68 MHz 且增大时延使拍频降低，再将起点增加 0.6000 µs。100 MHz 对应约 3.3333 µs 的相对延迟，恰好在 200 MSa/s 实采的奈奎斯特边界。先用示波器确认模拟拍频在带内，避免把折返峰误当成目标。
4. 等峰值稳定在 50 MHz 附近，观察脉内展宽和跨组漂移。输入 `capture` 锁定表。主机启动接收进程，确认 READY 后给 .2 布防，从下一次 CH4 开始连续记录，标记和本振保持运行。输入 `quit` 或空行则取消。调参超过 15 分钟无操作，MATLAB 会尝试停机，此时不要沿用先前的对准值。
5. 看到 `OEO_CAPTURE_COMPLETE` 后，.1 已撤防，AWG 标记已停。程序在收到接收板正在采集的读回后再观察 5.2 秒的循环计数，实际 ADC 数据由第 153 个 CH4 沿截止。板内循环不依赖逐帧补表，重复 B12 可能记入 extraEdges；表号、循环状态和接收事件分别检查。无每帧下发表记录。

**异常停机**　常规取消优先使用 `quit`。异常退出时先确认实际输出，释放占用 UDP 12000 的本次进程，再用下列命令。停止 AWG 后 .1 仍可能继续循环，须确认 .1 已停。仅在确认要作废当前接收时才中止相应 SID。

```powershell
.\bench\exp.ps1 oeo stop @b
# 将实际 SID 填入 $sidToAbort 后再使用
# .\bench\exp.ps1 raw abort -Sid $sidToAbort @b
```

## 4. 复核与分析

```powershell
$s = 'M:\raw_adc_results\oeo_run_实际目录名'
.\bench\exp.ps1 oeo verify -Session $s -Profile $b.Profile
.\bench\exp.ps1 oeo eval -Session $s -AdcDelayUs 0 -Profile $b.Profile
```

- `rx\adc.i16le` 为单路小端 int16、200 MSa/s 的连续流，标称 5.016 s。每组第一个 PRI 静默，其余 32 个有本振，跨组有效脉冲起点间隔为 2 ms。保留 5016 个时隙，包含 152 个空档和 4864 个名义有效脉冲。
- `pri_index.csv` 依据 `rx\events.csv` 的实测边界构建。时隙、采样点从 0 起，结束位置不含尾点。组号从 1 起，脉冲号 0 为静默。LO 起点按 400 MHz 时钟量化，半个 ADC 样点取后一个样点。`lo_nominal_0based` 和 `lo_nominal_end_exclusive` 给出标称的 40000 点脉冲范围。实际链路时延须另测，起点靠近上限时还应检查组边界。
- `tx_cycle.json`、`awg.json`、`request_*.json` 和 `.ack` 记录参考配置、切表、实际起点和循环状态。`tx_cycle.json` 还包含 `waveform` 和锁定后的十段起点。新版拒绝缺少 200 µs 配置或段间距不符的记录，旧版 100 µs 会话请用原包复核。`OEO_TRANSPORT_OK.txt` 表示传输及控制记录复核完成，不代表目标回波质量或脉间相参性。
- 每次 `eval` 重新校验文件和 CRC，在独立目录生成 `overview.png`、`pulses.csv` 和 `summary.json`。若实际 ADC 包络比索引晚 2 µs，传入 `-AdcDelayUs 2`。默认窗避开首尾各 20 µs，取中间 160 µs（32000 点，FFT 频点间隔 6.25 kHz）。逐脉冲记录主峰、相对静默功率、窗中心相位、8 段各 20 µs 的拍频（每段 4000 点，频点间隔 50 kHz）和近满量程点数。跨组最大主峰跳变量单独报告。
- `summary.json` 的 `withinGroup1ms` 与 `acrossQuiet2ms` 分别统计组内相邻有效脉冲、跨静默档边界的相位增量。`pairs` 是成对通过初筛的数量，`meanDeg` 是圆均值，`resultant` 是单位相量均值的模。缺测不补零，也不跨漏脉冲拼接。接近 1 表示相位增量集中，恒定非零增量也可得到高值。应结合有效对数、主峰漂移、采样时钟和目标运动解释，不能单凭它证明慢时间相干。
- 诊断筛选采用 10–90 MHz、功率高于本组静默基线至少 10 dB、分析窗未接近数字满幅。它们是初筛建议，不构成硬件验收。强泄漏可能被选成主峰，实采前后应与静默背景、固定目标和示波器对照。不能由单路拍频直接证明绝对距离、相位相参或 OEO 已锁定。
