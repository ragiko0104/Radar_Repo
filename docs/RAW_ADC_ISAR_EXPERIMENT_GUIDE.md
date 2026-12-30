# 双机箱单 LFM 发射与原始拍频连续采集

本实验在 amd495 上运行 `bench\exp.ps1 raw`。信号产生机箱 `.1` 发扫频，匹配滤波机箱 `.2` 连续采样并通过 10GbE UDP 回传。一次运行保留 151 个完整 CPI 的原始拍频和边界。处理到文件校验为止，不运行测速测距中继、HRRP 或 ISAR 成像。

**运行约定**　每帧先留 1.2 ms 前导，再播放 32 ms 宽带脉冲列。前导期间 ADC 正常记录，`.1` 不发宽带波形，AWG CH1 关闭。当前方案把前导作为定时区间，没有生成独立的前导射频信号。AWG 一直循环到人工停播。每轮只给 `.1` 下发 151 张表，`.2` 只录一段长流。

以上及下文时间、文件大小和检查示例均为默认参数。回放实测数据使用 [replay 双机箱实验指南](RAW_ADC_REPLAY_GUIDE.md)，该入口会装载 CH1 和校准后的本振，并在完成后自动停止输出。

### 可调录波长度

`raw run -CpiCount N -LeadUs U` 支持 N=1–1023，前导 U=0–1200 µs，步进 10 µs。省略时保留 151 和 1200。帧内固定 32 个 1 ms 子帧。总长为 N×(32000+U) µs，每轮按 N+1 个 CH4 沿复核。U=0 时 CH3+ 和 CH4 同时上升，实测跨组连续性后再做长时间相参处理。使用非默认参数时控制脚本按帧数调整接收内存和终止窗口，`raw verify` 从采集目录读取 `capture_cpis.txt` 和 `capture_lead_us.txt`。DDS 驱动旧版预估时间按 33.2 ms 打印，以 RAW_PLAN 和实测边界为准。

## 1. 接线与时间基准

| 路径 | 用途与检查 |
|---|---|
| M8195A CH4 → `.2` C14 | 每 33.2 ms 一个上升沿，定义 CPI 起点。程序沿用原功分接法的源端设置 1.0 Vpp、偏置 +0.5 V。若改为直连，须先核对端接和实际电平 |
| M8195A CH3+ → `.1` B12 | 直连，上升沿滞后 CH4 1.2 ms。源端设置 0.8 Vpp、偏置 +0.4 V |
| M8195A CH3− → 示波器 AUX | 反相端，沿用下降沿 0.4 V 触发。此时示波器零点对应宽带段触发，前导在负时间 |
| `.1` 合路 12–18 GHz → 射频功分器 | 一路到发射链路和发射天线，另一路到匹配滤波机箱 LO 口 |
| 接收天线 → 匹配滤波机箱 RF 口 | 去斜后的拍频送 `.2` ADC。可用原耦合抽头监看拍频 |
| `.1`、`.2` 业务光口 → amd495 | `192.168.10.1:5000` ↔ 主机 `192.168.10.100:12000`，`192.168.10.2:5000` → 主机 `192.168.10.100:12001` |

两路标记脉宽均为 1 µs。接入 B12、C14 前用示波器按实际负载检查极性、幅度和延时，两端是 LVCMOS18 输入。先核对射频功率、衰减和偏压，建议先用已知延时的有线回环。两机箱只共享触发基准，时钟输出不互接。本程序不控制示波器、偏压口 COM23 或第三台机箱。记录的数字边界不能证明实际 RF 时延、扫频连续性或慢时间相参性。

以第一个 CH4 上升沿为零点，所有时刻均为标称值。

| 时间 | 硬件动作 |
|---|---|
| `0 ms` | CH4 开始第一帧，`.2` 开始连续记录 |
| `1.2 ms` | CH3+ 触发 `.1` 第一张 32×10 表 |
| `1.2 + k ms`，`k = 0…31` | 每个 1 ms 子帧仅一根 100 µs、12–18 GHz 上扫 LFM |
| `33.2 ms` | CH4 标记下一帧，ADC 持续采样 |
| `4980.0 ms`、`4981.2 ms` | 第 151 个 CPI 开始、最后一张表启动 |
| `5013.2 ms` | 第 152 个 CH4 上升沿给出结束边界，末张表的 32 ms 播放期结束 |
| `5014.4 ms` 及以后 | AWG 继续输出标记，`.1` 没有第 152 张表。`.2` 已关闭采集窗口 |

帧内 PRF 为 1 kHz，跨帧相邻脉冲起点相隔 2.2 ms。151 个 CPI 共 4832 根 LFM。从第一次 B12 到末帧播放结束为 5.012 s，从第一次 C14 到终止沿为 5.0132 s。请保留第 152 个 CH4 沿，看到 `RAW_CAPTURE_PASS` 后再停 AWG。

## 2. amd495 的文件与软件

在 Windows PowerShell 5.1 中进入包含 `bench`、`functions` 和 `docs` 的目录。可将配套脚本 ZIP 解到独立新目录，保留服务器已有工程和本机配置。脚本包只提供本指南所需的 raw 命令依赖。ZIP 内的 `bench\raw\tx` 自带匹配的 MATLAB 客户端。直接使用源码仓库时，给 `raw run` 加 `-TxMatlab` 指向已更新的 `DDS_MultiLFM_UDP\MATLAB`，其中 `+multilfm\runSingleLfm.m` 必须有 `OnArmed` 接口，`Client.m` 必须支持 `prepareBurst`。两处都未指定时默认查找服务器 `DdsRoot\MATLAB`。

| 项目 | 默认位置或要求 |
|---|---|
| 实验配置 | `bench\profiles\amd495_default.psd1`。默认优先读取 `RvRoot` 下现有的同名配置，也可用 `-Profile` 指定路径 |
| `-RawRoot` | `M:\FPGAProj\lms\pl_udp_raw_adc_tests\20261223_091440_a4_r2`，含 `pl_udp_raw_adc_a4_r2.zip`、`pair.py`、`raw_adc_arm.tcl` |
| `-ModelFile` | `M:\FPGAProj\lms\DDS_MultiLFM_UDP_motion_2x10\build\compress_20261207_232359\chassis18_H.mat`，使用本机箱实测标定 |
| 初始化工具 | `M:\FPGAProj\lms\count_rvudp_vio\launch_count_ps_init.tcl`，Vivado 和 Vitis/XSCT 2020.2，`.2` JTAG `47DRHRRP0002A`，COM21 可独占 |
| 主机软件 | 64 位 MATLAB、JVM、Instrument Control Toolbox 和可用的 VISA，Python 3，amd495 现有配置中 AWG 地址为 `192.168.1.4` |
| `.1` | 原 SD 卡启动，支持 digital_dac、SET_BURST 和 PUSH_BURST。脚本不下载 `.1` 固件 |
| 数据链路 | 放开业务口 UDP 12000/12001，关闭占端口的旧中继。全路径建议 MTU 9000，脚本检查本机 IPv4 MTU 至少 8076 |
| 存储 | `raw_rx.exe` 预留 2304 MiB 内存，另留足 MATLAB、Vivado 和操作系统余量。脚本检查本地盘剩余空间至少 2.2 GB，每轮建议预留至少 3 GB 可用磁盘 |

`.2` 使用 `pl_udp_raw_adc` 的 a4_r2 发布件。脚本包不带板卡镜像和实测标定。该发布件的 `VERIFICATION.md` 记录了 Vivado 12-1790 评估许可提示，上机前核对许可与运行限制。

## 3. 从预演到采集

### 3.1 只查看命令

以下命令不操作设备、不启动外部工具、不创建会话。`-DryRun` 用于核对目标、路径和参数，未检查实物或文件是否齐全。

```powershell
.\bench\exp.ps1 help raw
.\bench\exp.ps1 raw prepare -DryRun
.\bench\exp.ps1 raw run -ColdBoot -DryRun
.\bench\exp.ps1 raw stop -DryRun
```

**预演时先核对 RAW_PROFILE 和 AWG。** amd495 现有配置中 `192.168.1.4` 是 AWG，`192.168.1.3` 是示波器。离开服务器后，脚本可能回退到仓库默认的旧地址。要显式指定服务器配置和输出盘，可在本次 PowerShell 中定义公共参数，之后在每条命令末尾加 `@benchArgs`。

```powershell
$benchArgs = @{
    Profile = 'M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\RV_ISAR_Path\bench\profiles\amd495_default.psd1'
    SessionRoot = 'M:\raw_adc_results'
}
.\bench\exp.ps1 raw run -DryRun @benchArgs
```

### 3.2 离线准备，只需首次或换版执行

```powershell
.\bench\exp.ps1 raw prepare
```

解压到 `RawRoot\release_r2`，核对 XSA 内的 bit、LTX 探针和初始化 ELF 标识。随后用同一 XSA 离线生成 A53 FSBL，保留 `RawRoot\fsbl\fsbl_a53.elf` 和 `source.xsa`。已有目录会复用并检查，遇到不完整工作区、平台不一致或换版时，请改用新的 `-RawRoot`。保留原目录便于排查。此步骤不连接板卡。

### 3.3 实机操作，确认接线完成后执行

**下列命令会操作设备。** 先暂停外部触发，确认 `.1` 已完成 SD 启动，释放 COM21、JTAG 和旧 UDP 进程。`raw run` 会替换 AWG CH1 波形段和序列表，并重置 `.1` 当前发射队列，先保存需要保留的仪器设置。

首次建议分步运行，逐项检查输出。

```powershell
.\bench\exp.ps1 raw boot
.\bench\exp.ps1 raw status
.\bench\exp.ps1 raw run
```

1. `boot` 仅通过 JTAG 临时加载 `.2`，执行 FSBL 和 `raw_adc_init.elf`，不写 Flash。核对 `COUNT_PS_INIT_LAUNCH_PASS`、COM21 的 ADC1/ADC0 `TileState=0x0F` 和 `PL_UDP_INIT_READY`。若有 `LMK dual lock unconfirmed`，查串口和实际时钟状态。
2. `status` 读 VIO。待机时确认链路、ARP 和 ADC 就绪，`network_status` 低 11 位应为 `0x03F`，`status[10]=1`，未在采集。输出值按十进制显示。
3. `run` 默认复用已启动的 `.2`。需要同一条命令先重新加载再采集时，可改用 `.\bench\exp.ps1 raw run -ColdBoot`。记录屏幕上的 `RAW_SESSION` 和 `SID`。每轮自动生成新 SID，也可用 `-Sid` 指定未用过的正整数。
4. 等待 `RAW_CAPTURE_PASS`。随后手动执行停播命令，或在仪器面板停止并关闭输出。再次采集前确认上一轮已结束。

```powershell
.\bench\exp.ps1 raw stop
```

`raw stop` 对 AWG 执行 ABOR，关闭 CH1、CH3 和 CH4。它不承担接收板的中止操作。程序正常结束或控制台退出后，不能假定 AWG 已停。

### 3.4 一轮采集内部的顺序

1. MATLAB 准备 64 GSa/s 双标记循环序列，先不启动播放。三段各 10 µs，按 `CH4 × 1、空白 × 119、CH3 × 1、空白 × 3199` 排列。两路沿都在各自段内第 5 µs。
2. `.1` 一次上传扫频参数与标定，预先计算重复表的内容和 CRC，切换为单次 burst，预装首张表，用约 2 s 在布防前预热状态查询，然后布防。每行十个起点为 `0,10,…,90 µs`，十段连续描述同一根扫频。每确认一张表启动就下发下一张相同的表，保持单槽预装。第 151 张排空后清队列并撤防。
3. 主控等 `tx_ready.txt` 后启动 `raw_rx.exe`，等同一 SID 的 `READY`。随后对 `.2` 设置 `mode_in=2`、`span_in=6400000`、`delay_in=0`、`min_in=1000000000`、`max_in=1100000000`。确认布防成功且尚无事件，才发布 `rx_armed.txt` 并让 MATLAB 发出 `:INIT:IMM`。
4. `.2` 只在新会话布防前检查 FIFO、网络空闲和就绪。长流中每个 CPI 边界只记事件，无需逐帧停采、清 FIFO 或等网络发完。终止沿关闭采集后再等待尾包排空。板端不支持暂停 ADC 或丢包重传。Windows 主机调度和网络抖动仍可能导致单槽补表不及时。任何丢样、包缺失、触发计数异常或 CRC 错误均需保留日志并重采。

## 4. 结果和复核

默认每轮独立写入 `RvRoot\results\raw_run_<时间戳>_<随机后缀>`，不会改变三机箱联调的当前会话。用实际打印的目录替换下列路径，复核仅读取文件，不连接设备。

```powershell
.\bench\exp.ps1 raw verify -Session 'M:\raw_adc_results\raw_run_实际目录名'
```

| 文件 | 内容 |
|---|---|
| `rx\adc.i16le` | 无包头、小端有符号 int16、单路 200 MSa/s，标称 1,002,640,000 点，2,005,280,000 字节 |
| `rx\capture.json`、`rx\frames.csv`、`rx\events.csv` | 元数据、一个连续 DATA 帧、152 个边界事件。样点数以实测为准 |
| `tx_frames.csv`、`awg.json` | 151 次表序号、主机观察的预装和启动时刻、AWG 段表和准备命令 |
| `cpi_index.csv` | 151 行 CPI 索引。`sample_begin_0based` 从零开始，`sample_end_exclusive` 为下一帧边界，`byte_offset` 为文件字节位置 |
| `logs` | MATLAB、收包、VIO 和配套校验日志。分步启动的串口日志在单独的 `raw_boot_*` 目录 |
| `RAW_PASS.txt` | 主控确认收发记录、VIO 与文件一致后写入 SID |

`lfm_begin_nominal` 是当前 CPI 起点加 240,000 点，已计入前导。名义 PRI 为 200,000 点，脉宽 20,000 点。C14 经同步后，采集第一个样点在内部触发后 1 拍再加 `delay_in`。实际偏移还含线缆和模拟链路延迟。切帧用实测事件边界，不能用固定点数累加来代替。复核会报告相邻边沿最小和最大间隔，偏离 6,640,000 拍达到半个子帧会拒收。此项是错帧检查，不能作为相参性指标。

## 5. 出错和恢复

- **没出现 READY 或 RAW_ARMED**　查看 `logs\tx.err`、`rx.out`、`rx.err` 和 `vio_arm.log`。检查标定文件、脚本版本、VISA、端口、ARP 和时钟。脚本在就绪确认前不会发播放命令。
- **采集时中断**　先手动停 AWG。主控会尝试撤销本轮许可并中止本轮接收。若主控被强行关闭，检查屏幕记录的进程号和 SID，确认 `.1` 已停止、`.2` 状态和 UDP 端口已释放。只对确实属于本轮的 SID 执行硬中止，整轮数据作废。
- **有掉包或漏沿**　核对 `rx.err`、`vio_finish.log`、网卡丢包统计、MTU、可用内存和 CPU 负载。期望 `accepted=1`、`events=152`、`submitted=mac_frames=1`、`rejected=gaps=used=0`，板端与文件 CRC 相等，网络错误计数无新增。仅有 `raw_rx.exe` 的 PASS 不能代替整轮复核。
- **准备重试**　先保存失败目录。下一轮在空闲时清理上一轮完成或失败状态，重新申领 SID。带 `cancel.txt` 的会话不会通过复核。

```powershell
.\bench\exp.ps1 raw status
# 仅在确认 731 是要丢弃的当前会话后，才将示例号替换为实际 SID 执行
.\bench\exp.ps1 raw abort -Sid 731
```
