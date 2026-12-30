# 三机箱联合实验完整操作指南（硬件恢复 + SSH 远程烧录 + 双模式全链路复现）

本文档面向 **本地控制机 → SSH → AMD 实验服务器（`183.173.108.62` / 业务光口 `192.168.10.100`）+ Keysight M8195A AWG + Keysight DSOZ592A 双通道示波器 + 射频前端机箱 + 三个 XCZU47DR 数字机箱（信号产生 `.1` / 匹配滤波 `.2` / 测速测距 `.3`）** 的从零接线恢复到实验全链路复现。

> **换机后重新标定**　先重跑 `.3` 的 `selftest_count` 和 `.1` 的 `selftest_dds`。核实两次实测结果后，将新会话分别填入 `bench/profiles/selftest_calibration.json` 的 `countSession` 和 `ddsSession`，再用 `-CalibrationJson` 联调。旧会话仅供历史复核。

文档同时覆盖两套实测兼容模式：

- **模式 A（推荐新版：移动本振 + 固定 HRRP 频域截窗）**
  - `.1` 信号产生机箱：`DDS_MultiLFM_UDP`（`UDP_Jumbo_motion_2x10` 分支，SD 卡 `BOOT.BIN` 冷启动，**无需服务器烧录**，支持 Opcode `15` `PUSH_MOTION` `2×10` 步进本振）
  - `.2` 匹配滤波机箱：`47DR_ISAR_HRRP_UDP` **`exports/fixg5_d2`**（固定 G5 首脉冲中心 `3387 / 7483` + `trigger_delay_gate` 连续无跳帧修复 + VIO 可配 RCMC 搜索半径 `0..1024`）
  - 上位机中继：`rv_hrrp_host_relay.py --lo-mode step2x10`
- **模式 B（旧版兼容：固定本振 + 随速度移动 HRRP 频域截窗）**
  - `.1` 信号产生机箱：同张 SD 卡经 `SET_BURST` 切为 `motion=0`（接受 Opcode `12` `PUSH_BURST` `32×10` 重复行）
  - `.2` 匹配滤波机箱：`47DR_ISAR_HRRP_UDP` **`exports/dly_d3`**（G5 随速度移窗 + `trigger_delay_gate` 修复）
  - 上位机中继：`rv_hrrp_host_relay.py --lo-mode burst`

第 3.2、5.2–5.3、10 节的新接口分别来自本地未提交的 P1-1、P1-2、P1-3。上机前请核对服务器工作树是否已部署对应改动。各仓库同步基线、离线回归和实机批次见[交接文档](AGENT_HANDOFF_20261211.md)。

**新增操作**　采集中调节 `.2` 见[第 3.3 节](#33-在线调节三路-fft-缩放)。已知目标距离和速度、免 `.3` 回放 6 µs / 10–18 GHz 回波时，直接走[第 12 节](#第-12-节-双机箱宽带回放)。这两项新增流程尚未真机上板实测，A/B 的历史实测结果只适用于原配置。

---

## 参数化脚本快速入口（`bench/exp.ps1`）

在 RV_ISAR_Path 根目录用 Windows PowerShell 5.1 预演。核对接线、人工确认项和会话参数后再去掉 `-DryRun`。分批采集、容量限制和后台运维见 [bench/README.md](../bench/README.md)。
> [三机箱参数化联调完整流程与注意事项](THREE_CHASSIS_SCRIPTED_EXPERIMENT_WORKFLOW.md) · RV 误差校准、实时 ISAR 成像与多帧回放。

```powershell
.\bench\exp.ps1 run-preset -Preset single_zxt4 -Mode A -Tag p01 -WithUxr -DryRun
.\bench\exp.ps1 run-preset -Preset single_zxt4 -Tag lo070 -LoOffsetUs -0.070 -RangeOffsetM -90 -DryRun
.\bench\exp.ps1 run-preset -Preset multiframe -TargetModel rcs10 -Epochs "0:0.2:2.0" -Tag md11 -DryRun
```

## 第 0 节：系统物理接线与台架恢复指南

> **复现前第一步**：在打开任何软件前，按本节逐线核对 **射频/中频、触发、时钟/偏压、10GbE 光纤网、千兆仪器网、USB-JTAG/串口** 六类物理连接。

### 0.1 全系统物理连接拓扑图

```mermaid
flowchart LR
    awg["Keysight M8195A AWG\n192.168.1.3"]
    rffe["射频前端机箱\n功分 / 带通 / 下变频 / 去斜混频 / 耦合器"]
    lo[".1 信号产生机箱\nDDS_MultiLFM_UDP\n192.168.10.1 (SD自启动)"]
    cnt[".3 测速测距机箱\ncount_rvudp_vio\n192.168.10.3 (JTAG+USB)"]
    hrrp[".2 匹配滤波机箱\n47DR_ISAR_HRRP_UDP\n192.168.10.2 (JTAG+USB)"]
    uxr["Keysight DSOZ592A 示波器\n192.168.1.2"]
    sw["三层 10GbE 光路由交换机\nMTU >= 9000"]
    srv["AMD 实验服务器\nWLAN: 183.173.108.62 (SSH)\n10GbE 光口: 192.168.10.100/24"]

    awg -->|"CH1 复合射频回波 (0.5 Vpp/0 V)"| rffe
    awg -->|"CH3+ 正相帧同步 (0.8 Vpp/+0.4 V) -> B12"| lo
    awg -.->|"CH3- 反相帧同步 (下降沿 0.4 V) -> 背侧 AUX 外触发"| uxr
    awg -->|"CH4 帧同步触发 (1.0 Vpp/+0.5 V) -> 1分2功分"| cnt
    awg -->|"CH4 功分另一路"| hrrp

    lo -->|"12-18 GHz 10路宽带 LFM 本振"| rffe
    rffe -->|"带通 + DDMZM 下变频中频"| cnt
    rffe -->|"去斜拍频中频"| hrrp
    rffe -.->|"拍频 -20 dB 耦合抽头 -> 示波器 CH1"| uxr
    rffe -.->|"RV 中频抽头 -> 示波器 CH2"| uxr

    lo <-->|"QSFP->SFP 10GbE"| sw
    cnt <-->|"QSFP->SFP 10GbE"| sw
    hrrp <-->|"QSFP->SFP 10GbE"| sw
    sw <-->|"单根 SFP->SFP (以太网5, MTU 9000)"| srv

    srv -->|"USB Hub (SN 47DRCOUNT001, COM11-15)"| cnt
    srv -->|"USB Hub (SN 47DRHRRP0002, COM21-25)"| hrrp
    srv <-->|"千兆仪器 LAN (192.168.1.x)"| awg
    srv <-->|"千兆仪器 LAN (192.168.1.x)"| uxr
```

### 0.2 射频、中频、触发、示波器与偏压逐线核对表

| 链路类别 | 起点端口 | 经过无源/前端器件 | 终点端口 | 关键参数 / 安全注意事项 |
| --- | --- | --- | --- | --- |
| **复合射频回波** | `AWG CH1` | 射频前端机箱（1 分 2 射频功分器） | 一路进 `.2` 匹配滤波机箱去斜混频/DDMZM；另一路经带通滤波器进 `.3` 测速测距机箱下变频/DDMZM | `AWG CH1` 输出 `0.5 Vpp / 0 V`；单帧 `33.2 ms = 1.2 ms RV + 32 ms ISAR` |
| **宽带 LFM 本振** | `.1` 信号产生机箱合路 RF 输出 | 射频前端去斜混频器 LO 口 | `.2` 去斜混频本振输入 | 12–18 GHz、100 µs 上扫（DAC0: 14.8–18 GHz，DAC1: 12–14.8 GHz）；单独自测时经衰减器接示波器 CH2 |
| **本振帧同步触发** | `AWG CH3+`（正相端） | 直连（不经功分） | `.1` 信号产生机箱 **`B12`（`trigger0`）** | **LVCMOS18 红线**：严格设为 **`0.8 Vpp / +0.4 V`**（低 `0 V` / 高 `0.8 V` 上升沿），严禁超压 |
| **示波器外触发** | `AWG CH3-`（反相端） | 直连 | **DSOZ592A 背侧 `AUX`** | `0.8 V → 0 V` 下降沿，`:TRIG:EDGE:SOUR AUX`、`:TRIG:EDGE:SLOP NEG`、`:TRIG:LEV AUX,0.4` |
| **双接收机箱帧触发** | `AWG CH4` | 1 分 2 功分器 | 分别接 `.3`（`count`）与 `.2`（`HRRP`）外部触发口 | **LVCMOS18 红线**：严格设为 **`1.0 Vpp / +0.5 V`**（低 `0 V` / 高 `1.0 V` 上升沿），按实际负载核对功分后电平 |
| **示波器拍频监视** | `.2` 前级去斜拍频耦合器抽头 | -20 dB（10× 电压比）耦合器 | **DSOZ592A `CH1`**（`DC50`） | 观测 32 个 ISAR 脉冲的 20 / 45 MHz 去斜拍频波形与 SNR |
| **示波器 RV 监视** | `.3` 前级 RV 中频抽头 | 耦合/衰减器 | **DSOZ592A `CH2`**（`DC50`） | 观测 `0..1.2 ms` 的 6 段 RV 测速测距回波 |
| **本振自测（仅 `.1`）** | `.1` 合路 RF 输出 | 衰减器 | **DSOZ592A `CH2`** | 临时替换 `.3` RV 输入，40 GSa/s 直采 1.0 ms。测完将 `.1` 接回混频器 LO 口，CH2 接回 RV 抽头 |
| **10 MHz 参考时钟** | 实验室 10 MHz 参考源 | 功分器 | AWG、DSOZ592A、射频前端、三台 47DR 机箱 | 确保共参考以保证长相干时间与绝对触发对齐 |
| **`.3` DDMZM 光学偏压** | AMD 服务器 USB（内置 Hub） | CH340 串口 **`COM13`**（9600 bps） | `.3` 测速测距机箱 DDMZM 偏压控制板 | 可用 `ddmzm_bias_ctl.py` 发 `W1` 启动自动偏压锁定、`S1` 停止 |
| **`.2` DDMZM 光学偏压** | AMD 服务器 USB（内置 Hub） | CH340 串口 **`COM23`** | `.2` 匹配滤波机箱 DDMZM 偏压控制板 | **物理拨码为手动调偏模式，严禁脚本自动驱动**，上电后手工确认偏置点 |

#### `AWG CH3` 触发类型与 `.1` `SET_BURST` 模式配对表（防止脉冲末尾缺失）

| 实验场景与 `AWG CH3` Marker | `.1` 信号产生机箱模式设置 | B12 上升沿后的行为 |
| --- | --- | --- |
| **模式 A（推荐连续联调）**：`CH3 = frame_sync`（`t = 0` 上升） | `board.setMotionCycle(1.2, 32)` → 6 字 `SET_BURST [11, V, 1, 480000, 32, 1]` | 先静默 `1.200 ms`（对应 RV 段），再输出 `32 × 1 ms` 步进本振；配合 `--lo-relock-first` 严格对齐帧头 |
| **模式 B（旧版连续联调）**：`CH3 = frame_sync`（`t = 0` 上升） | `board.setBurstCycle(1.2, 32)` → 5 字 `SET_BURST [11, V, 1, 480000, 32]` | 先静默 `1.200 ms`，再输出 `32 × 1 ms` 固定本振；配合 `--lo-mode burst --lo-relock-first` |
| **单次稀疏触发**：`CH3 = isar_frame_sync`（`t = 1.2 ms` 上升） | `board.setBurstMode(true)` → 3 字 `SET_BURST [11, V, 1]`（`quiet_words = 0`） | 收到 B12 立即输出 `32 × 1 ms`，随后停机等待下一次触发和表 |

### 0.3 网络、JTAG 序列号与固定串口（COM）总表

- **10GbE 业务光纤网**：三台 47DR 机箱均由 **QSFP28 → SFP+** 接入同一台三层 10GbE 光路由交换机（所有端口开启 **Jumbo Frame `MTU ≥ 9000`**，因 HRRP 单包 IPv4 长达 `8044 B`），交换机再由单根 **SFP+ → SFP+** 接入 AMD 服务器 10GbE 光口（通常为 **`以太网 5`**，静态 IP **`192.168.10.100/24`**，`MTU = 9000`）。
- **千兆仪器网**　AMD 千兆网口通过 `192.168.1.x` 仪器交换机连接 M8195A（`192.168.1.3`）与 DSOZ592A（`192.168.1.2`）。脚本沿用 `uxr`、`UxrIp` 和 `uxr/` 命名。
- **示波器**　DSOZ592A（`MY61380101`，固件 `06.70.00001`），59 GHz，最高 160 GSa/s。选件 `SDA,UDF,100,050,NRD,CRI`，单通道 100 Mpts，双通道每路 50 Mpts。`:TRIG:LEV? AUX` 可读回触发电平，`:WAV:PRE?` 返回 24 字段 Infiniium 波形头。
- **AWG**　M8195A（M9502A 机箱，`MY55A00422`，固件 `4.0.0.0-2`），选件 `004,16G,SEQ`。实机读回 `MARK`、`EXT`、`DIV1`、64 GSa/s。单帧默认 ARB，阶段 2 的重叠循环批默认 Sequence，详见第 5 节。
- **USB-JTAG 与串口**：`.2` 与 `.3` 机箱各自的 USB 线直连 AMD 服务器，FT4232H EEPROM 已固化唯一序列号，不会混淆两块 XCZU47DR：

| 设备 | MAC | 板端 IP:Port | AMD 绑定端口 | `board_id` | JTAG 序列号 / 匹配串 | 固定串口段（关键 COM） | 启动方式 |
| --- | --- | --- | --- | ---: | --- | --- | --- |
| **AMD 服务器** | 网卡实际 MAC | `192.168.10.100/24` | `12000` / `12001` / `12002` | — | — | — | SSH `183.173.108.62` |
| **`.1` 信号产生机箱** | `02:00:00:00:00:01` | `192.168.10.1:5000` | `12000`（LO 控制/ACK） | `1` | 固件硬编码，免 JTAG | （预留 COM31–35） | **SD 卡 `BOOT.BIN` 冷启动** |
| **`.2` 匹配滤波机箱** | `02:00:00:00:00:02` | `192.168.10.2:5000` | `12001`（HRRP 接收） | `2` | SN `47DRHRRP0002`<br>Vivado: `*/47DRHRRP0002A/xczu47dr*`<br>XSCT: `*47DRHRRP0002A*` | **`COM21`**：PS UART0 (115200)<br>`COM23`：DDMZM 偏压（手动） | SSH → XSCT 烧 BIT+FSBL+ELF + Vivado 配 VIO |
| **`.3` 测速测距机箱（`count`）** | `02:00:00:00:00:03` | `192.168.10.3:5000` | `12002`（RV 接收） | `3` | SN `47DRCOUNT001`<br>Vivado: `*/47DRCOUNT001A/xczu47dr*`<br>XSCT: `*47DRCOUNT001A*` | **`COM11`**：PS UART0 (115200)<br>**`COM13`**：DDMZM 偏压 (9600, W1/S1) | SSH → XSCT 烧 BIT+FSBL+ELF + Vivado 配 VIO |

### 0.4 服务器固定串口（COM）完整映射表

AMD 服务器上各机箱内置 USB Hub 与串口号已通过硬件序列号/端口绑定固化，归档于服务器 `M:\FPGAProj\lms\count_rvudp_vio\count_chassis_ports.json` 与 `M:\FPGAProj\lms\hrrp_chassis_meta\hrrp_chassis_ports.json`：

#### `.3` 测速测距机箱（`count`）—— `COM11～COM15`
- **内置 USB Hub**：`USB\VID_1A40&PID_0101\6&183efd69&0&2`
- **JTAG 序列号**：`47DRCOUNT001`（原 FTDI EEPROM 备份：`M:\FPGAProj\lms\count_rvudp_vio\ftdi_count_orig_256B.bin`）

| COM 号 | 对应设备 / 用途 | 芯片与通道 | 硬件序列号 / 实例标识 | 波特率与备注 |
| --- | --- | --- | --- | --- |
| **`COM11`** | **FPGA PS UART0** | FT4232H Ch-B | `47DRCOUNT001` (`FTDIBUS\VID_0403+PID_6011+47DRCOUNT001B\0000`) | `115200` 8N1（看 FSBL / LMK / RFdc MTS 启动日志） |
| **`COM12`** | FPGA 备用串口 | FT4232H Ch-C | `47DRCOUNT001` (`FTDIBUS\VID_0403+PID_6011+47DRCOUNT001C\0000`) | `115200` |
| **`COM13`** | **DDMZM 偏置点控制板** | CH340 | `USB\VID_1A86&PID_7523\7&23119973&0&4` | `9600`（实测确认：`W1` 启动、`S1` 停止） |
| **`COM14`** | 机箱内 CH342 A 通道 | CH342 Ch-A | `5AB3014470` (`USB\VID_1A86&PID_55D2&MI_00\8&2D164047&0&0000`) | — |
| **`COM15`** | 机箱内 CH342 B 通道 | CH342 Ch-B | `5AB3014470` (`USB\VID_1A86&PID_55D2&MI_02\8&2D164047&0&0002`) | — |

#### `.2` 匹配滤波机箱（`HRRP_UDP`）—— `COM21～COM25`（实占 `COM21～COM24`）
- **内置 USB Hub**：`USB\VID_214B&PID_7250\6&183efd69&0&1`
- **JTAG 序列号**：`47DRHRRP0002`（原 FTDI EEPROM 备份：`M:\FPGAProj\lms\hrrp_chassis_meta\ftdi_hrrp_orig_256B.bin`）

| COM 号 | 对应设备 / 用途 | 芯片与通道 | 硬件序列号 / 实例标识 | 波特率与备注 |
| --- | --- | --- | --- | --- |
| **`COM21`** | **FPGA PS UART0** | FT4232H Ch-B | `47DRHRRP0002` (`FTDIBUS\VID_0403+PID_6011+47DRHRRP0002B\0000`) | `115200` 8N1（看 `PL_UDP_INIT_READY` 与 LMK/RFDC 日志） |
| **`COM22`** | FPGA 备用串口 | FT4232H Ch-C | `47DRHRRP0002` (`FTDIBUS\VID_0403+PID_6011+47DRHRRP0002C\0000`) | `115200` |
| **`COM23`** | **DDMZM 偏置点控制板（手动）** | CH340 | `USB\VID_1A86&PID_7523\7&3A87E8F4&0&3` | 物理开关拨在手动调偏模式，**切勿脚本自动驱动** |
| **`COM24`** | 机箱内 PL2303GT 串口 | Prolific PL2303GT | `CQBTG146B12` (`USB\VID_067B&PID_23A3\CQBTG146B12`) | — |

#### `.1` 信号产生机箱（`DDS_MultiLFM_UDP`）—— 预留 `COM31～COM35`
- 该机箱由 SD 卡 `BOOT.BIN` 冷启动，正常联调无需在服务器常驻 USB 串口；如需临时接串口调试，使用预留号段 `COM31～COM35`。

---

## 三机箱分步自测流程

按 **1. 运动参数测量机箱 `selftest_count` → 2. 波形产生机箱 `selftest_dds` → 3. 匹配滤波机箱 `selftest_hrrp`** 的顺序逐项验收。先按第 0.2 节核对共参考、触发电平与负载。**换线前暂停触发并关闭相关射频输出**。三项均用 AWG CH3− 接示波器背侧 AUX，下降沿 0.4 V 触发。

在服务器工程根目录运行 Windows PowerShell 5.1。以下采用模式 A 和默认 10 目标。每项任选一键或分步，先加 `-DryRun` 预演。去掉该开关后，`dryrun` 子命令**实际收取** `.3` 的 RV 包，但不转发。一键预设自动新建会话，记录打印的 `SESSION=` 目录。只有预设生成对应的 `selftest_*_result.json`，分步执行时按各项原始记录验收。

### 1. 运动参数测量机箱 `.3`（`selftest_count`）

AWG CH1 经前端送 RV 支路，RV 中频抽头接 **示波器 CH2**，AWG CH4 经功分触发 `.3`。本项仅播放 1.2 ms 的 `rv_rf`，保持 `.1` 的 B12 触发暂停。AWG CH3、CH4 均为帧同步，沿用第 0.2 节规定的电平。

一键执行 `.\bench\exp.ps1 run-preset -Preset selftest_count -Mode A -WithIla`。按需加 `-ColdBoot` 仅烧录 `.3`。外部已提供同一短波形与同步时可加 `-SkipAwg`。无需板内测时可省略 `-WithIla`，手动时也省略最后的 ILA 命令。

分步执行时，各项用独立的 `init`，后续命令固定该会话。

```powershell
$count = (.\bench\exp.ps1 init -Mode A -Tag count) -replace '^SESSION=', ''
.\bench\exp.ps1 preflight -Preset selftest_count -WithIla
# 如需冷启动，先执行 .\bench\exp.ps1 boot -Target count -Session $count
.\bench\exp.ps1 arm -Target count -Session $count
.\bench\exp.ps1 awg -Waveform rv_rf -Session $count
.\bench\exp.ps1 uxr -Channels CH2 -Process rv -AllowWithoutRelay -Session $count
.\bench\exp.ps1 dryrun -MaxFrames 10 -Session $count
.\bench\exp.ps1 ila -Target count -Session $count
```

**验收**　`uxr\uxr_*.json` 的 `processing.rv` 中 10 个真值全部匹配，复核距速误差均值及 RMS。`dryrun_*\rv_error_summary.json` 应有 10 帧，每帧检出 10 个目标，`full_detect_rate=1`，无跳号，`frame_dt_ms.count=9`，`proc_latency_us.count=10`。选用 ILA 时检查 `COUNT_ILA_TIMING_PASS` 和 `ila\count_ila_timing.json`。一键结果见 `selftest_count_result.json`。

#### MATLAB 离线复核与示波器实采调参

**A. 会话目录离线复核**　[`code/hil_inspect_uxr_capture.m`](../code/hil_inspect_uxr_capture.m)

上文 `.\bench\exp.ps1 uxr -Channels CH2 -Process rv ...` 落盘后，默认以 `channelMode='rv'` 只读加载会话中最新的 `uxr\*_ch2.mat`。排除 `lo_debug_*` 后，若无 CH2 记录则回退到历史 `*_ch3.mat`。查看原始波形、单边功率谱、6 段脉压和 CFAR 峰，对照真值检查距速解算误差。有 CH1 记录时可设 `channelMode='isar'` 复核距离像和成像结果。

- `sessionDir` 可填绝对路径或 `results/` 下的短目录名，留空默认读 `results/.current_session`。切换通道时设 `captureMatPath=''`，从第 2 节重跑。
- `rvSpectrumMode` 默认 `'floating'`，可改为 `'fixedPoint'` 或 `'idealTime'`。`doStandardPlot=true` 加画标准图，`enableSave=true` 导出 PNG 到会话的 `uxr\manual_inspect`，两项默认均为 `false`。

**桌面 MATLAB**　打开脚本，核对 `sessionDir`，保留 `figVisible='on'`，按 `Ctrl+Enter` 依次运行第 1–5 节。两个脚本均优先使用已有工作区变量。改值时选中赋值语句（如 `rvSpectrumMode='fixedPoint';`）按 `F9`，或先 `clear rvSpectrumMode` 再重跑已修改的第 1 节。

**SSH 导出 PNG**　在服务器工程根目录用 Windows PowerShell 5.1 执行。沿用上面的 `$count`，一键自测时先将其设为打印的 `SESSION=` 右侧路径。

```powershell
& 'M:\Software\Matlab2026b\bin\matlab.exe' -batch "sessionDir='$count'; channelMode='rv'; figVisible='off'; enableSave=true; run('$PWD\code\hil_inspect_uxr_capture.m')"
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
& 'M:\Software\Matlab2026b\bin\matlab.exe' -batch "sessionDir='$count'; captureSource='live'; figVisible='off'; enableSaveOutputs=true; run('$PWD\code\hil_rv_live_debug.m')"
```

**SSH 离线回放并导出 PNG/CSV**　默认优先查找会话中最新的 `rv_debug_ch2_*.mat` 或 `uxr_*_ch2.mat`，排除 `lo_debug_*`。无 CH2 回波时才回退到历史 `*_ch3.mat`。可在 `run` 前将 `captureMatPath` 设为具体文件的绝对路径。

```powershell
& 'M:\Software\Matlab2026b\bin\matlab.exe' -batch "sessionDir='$count'; captureSource='file'; figVisible='off'; enableSaveOutputs=true; run('$PWD\code\hil_rv_live_debug.m')"
```

> 两个脚本均不覆盖历史 `.mat` 和既有会话报告。同一目录重复导出会更新同名调试图表。服务器桌面卡顿时优先用 SSH `-batch` 导出 PNG 查看。

### 2. 波形产生机箱 `.1`（`selftest_dds`）

**停触发并关闭相关 RF 输出，断开 CH2 的 `.3` RV 中频抽头，临时将 `.1` 合路 12–18 GHz 射频经衰减器接至示波器 CH2。** CH1 保持接拍频抽头。核对衰减量、输入量程和通带。`lo-eval` 和 `run-preset -Preset selftest_dds` 仅接受 `-Channel 1..2`，改用 CH1 时同步调整接线。

1. **在 M8195A 面板点 Stop，接好 AWG CH3+ → `.1` B12 并保持连线。** 热插拔 B12 产生的接触抖动沿可能让 `.1` 锁在随机相位。预设提示 `reconnected` 时只需确认连线，切勿拔插。确认 `.1` 已从 SD 启动、射频接线就绪。
2. 保持 AWG 停止输出，依次运行 `dds` 和 `dds-push`。`dds` 使用默认 `chassis18_H.mat` 标定。若板卡仍在自循环（`busy=1`），`dds` 会自动停止旧循环，等板卡空闲后清队列并重试一次配置。
3. **确认 `LO_PUSH_PASS` 后**，若已载入 `zxt4`，在 M8195A 面板点 **Run**。核对 33.2 ms 帧同步（1.2 ms 静默窗加 32 个 1 ms PRI）、背侧 AUX 负沿 0.4 V 和采集通道，再运行 `lo-eval`。

已载入 `zxt4` 时，推荐按下方分步操作，或一键执行 `.\bench\exp.ps1 run-preset -Preset selftest_dds -Mode A -SkipAwg`。外部 33.2 ms 触发源也可用 `-SkipAwg`，同样在推表成功后才开启。

若 AWG 仍是 `.3` 自测的 1.2 ms 短帧，执行 `.\bench\exp.ps1 run-preset -Preset selftest_dds -Mode A`。分步时去掉下方 `preflight` 的 `-SkipAwg`，确认 `LO_PUSH_PASS` 后执行 `.\bench\exp.ps1 awg -Waveform zxt4 -Session $dds`。该命令自动启动 33.2 ms 输出，无需再点 Run。

```powershell
$dds = (.\bench\exp.ps1 init -Mode A -Tag dds) -replace '^SESSION=', ''
.\bench\exp.ps1 preflight -Preset selftest_dds -SkipAwg
# zxt4 已载入，AWG 为 Stop，B12 保持连接
.\bench\exp.ps1 dds -Session $dds
.\bench\exp.ps1 dds-push -Session $dds
if ((Read-Host '确认 LO_PUSH_PASS 后启动 33.2 ms 输出，核对 背侧 AUX 负沿 0.4 V 和 CH2 本振输入就绪后输入 YES') -ne 'YES') { throw '暂停采集' }
.\bench\exp.ps1 lo-eval -Session $dds -SampleRateGSa 40 -CaptureDurationMs 1.0 -TimebaseDelayMs 1.2 -PushedTableJson "$dds\lo_pushed_table.json"
```

**采样窗口**　`lo-eval` 默认跳过 1.2 ms 静默窗，在 CH2 以 **40 GSa/s** 采满 PRI 0 的 1.0 ms，共 40 Mpts，低于双通道每路 50 Mpts。40 GSa/s 是原生档位（160/4），高于 12–18 GHz 本振所需的 36 GSa/s，且是 200 MSa/s 的 200 倍。请求 64 GSa/s 可能被量化到 80 GSa/s，导致记录截断。改档时按实际采样率和可用存储深度核对时长。 `-SampleRateGSa` 可取 40、50、64、80、128、160。

**验收**　核对 `LO_PUSH_PASS`、`lo_pushed_table.json` 中 10 个活动槽和 `LO_EVAL_PASS`。以已下发的 `lo_quantized_delays_us` 为准，`lo_eval_*.json` 应有 `matchedCount=10`、缺峰和多峰均为 0，最大绝对误差 ≤ 0.5 µs，扣除公共偏置后的最大相对误差 ≤ 0.05 µs，`passed=true`。一键结果见 `selftest_dds_result.json`。

已有 MAT 可在 `lo-eval` 命令后追加 `-CaptureMat` 和文件路径离线重算。`lo_eval_*.json` 优先记录文件中的实际通道。无静默窗的单次突发另开 `init -Mode B` 会话，使用 `dds -CycleMode single`、`dds-push` 和 `lo-eval -TimebaseDelayMs 0`，按第 0.2 节同步调整触发。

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

**SSH 无头实采并导出 PNG/CSV**　在服务器工程根目录用 Windows PowerShell 5.1 执行。沿用上面的 `$dds`，一键自测时先将其设为打印的 `SESSION=` 右侧路径。

```powershell
& 'M:\Software\Matlab2026b\bin\matlab.exe' -batch "sessionDir='$dds'; captureSource='live'; figVisible='off'; enableSaveOutputs=true; run('$PWD\code\hil_lo_live_debug.m')"
```

**SSH 离线回放已保存的 `.mat`**　设 `captureSource='file'`，脚本优先找 `lo_debug_ch2_*.mat`，只接受实际采样率高于 36 GSa/s 的记录，跳过 200 MSa/s 的 RV 文件。用 `captureMatPath` 指定绝对路径可回放历史 CH4 文件。

```powershell
& 'M:\Software\Matlab2026b\bin\matlab.exe' -batch "sessionDir='$dds'; captureSource='file'; figVisible='off'; enableSaveOutputs=true; run('$PWD\code\hil_lo_live_debug.m')"
```

### 3. 匹配滤波机箱 `.2` 与三机箱联调（`selftest_hrrp`）

**停触发并关闭相关 RF 输出，将 `.1` 合路 RF 接回混频器 LO 口，将 `.3` RV 中频抽头接回示波器 CH2，核对 CH1 仍接去斜拍频的 −20 dB 耦合抽头。** 核对 AWG CH4 两路功分至 `.3`、`.2`，手动确认 `.2` 的 COM23 偏压。配置 DDS 前暂停 B12。本项改用 33.2 ms 完整 `zxt4` 帧。

推荐将前两项 `SESSION=` 的目录短名分别填入 [selftest_calibration.json](../bench/profiles/selftest_calibration.json) 的 `countSession`（`.3`）和 `ddsSession`（`.1`）。后续联调复用该文件，无需每次输入两个长目录名。

```powershell
.\bench\exp.ps1 run-preset -Preset selftest_hrrp -Mode A -MaxCpiFrames 20 -CalibrationJson .\bench\profiles\selftest_calibration.json
```

上例按第 4 节换算距偏和本振偏移，验包和采集均用 `--dt-sec 0`。`selftest_hrrp` 不接受 `-DtSec`，需补偿 `1.2 ms` 时按下方手工流程采集。已有自测报告须满足 `passed=true`。未指定目录或自动校准时只有原始测量文件，按提示人工确认。若只需核对前置报告，单独传 `-CountSelfTestSession` 和 `-DdsSelfTestSession`。

`-SkipPrereqCheck` 显式跳过前置检查。需要重烧两块接收板时加 `-ColdBoot`。仅在服务器远程桌面内直接打开的 PowerShell 中加 `-ShowGui`，SSH 保持默认无头模式。预设需保留 BIN，长时间观摩请按第 3.3 节单独运行 `capture start -DtSec 0.0012 -ShowGui -NoSaveBin -MaxCpiFrames 0`。

分步时先按前两项判据核验。接收器采满 20 个完整 CPI 后，保持中继运行至 CH1 处理和 ILA 导出完成。

```powershell
$hrrp = (.\bench\exp.ps1 init -Mode A -Tag hrrp) -replace '^SESSION=', ''
.\bench\exp.ps1 preflight -Preset selftest_hrrp
# 如需冷启动，先执行 .\bench\exp.ps1 boot -Target all -Session $hrrp
.\bench\exp.ps1 arm -Target all -Session $hrrp
.\bench\exp.ps1 dds -Session $hrrp
.\bench\exp.ps1 awg -Waveform zxt4 -Session $hrrp
.\bench\exp.ps1 dryrun -MaxFrames 3 -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $hrrp
.\bench\exp.ps1 capture start -MaxCpiFrames 20 -DtSec 0.0012 -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $hrrp
.\bench\exp.ps1 capture wait -WithUxr -WithIla -AutoStop -Session $hrrp
.\bench\exp.ps1 eval-single -Waveform zxt4 -Session $hrrp
.\bench\exp.ps1 eval-latency -Session $hrrp
```

`zxt4` 复合波形的 RV 段与间隙共占 `1.2 ms`，ISAR 首脉冲从 `t = 1.2 ms` 开始。单帧联调时，在 `capture start` 中传入 `-DtSec 0.0012`，中继将 `.3` 在 `t = 0` 测得的距离前推 `v × 1.2 ms`，供 `.1` 和 `.2` 使用，避免拍频整体偏高。暂不用自测校准文件时，两条命令均可去掉 `-CalibrationJson` 及其路径，沿用默认偏移或显式指定 `-RangeOffsetM`、`-LoOffsetUs`。

`capture wait` 自动读取上一行 `capture start` 设置的 `-MaxCpiFrames`，如需分步观察，仍可随时用 `capture status` 查看进度、`capture stop` 手动停采。

**验收**　完整 CPI 数达到指定值且无 LO 错误。CH1 的 `processing.isar` 有效成像，`eval-single` 的二维归一化互相关（NCC）覆盖全部真值，逐目标复核分值及位移，不设统一分值门槛。确认 `.2` 的 ILA 从处理开始到 MAC 完成的最大耗时 ≤ 33.2 ms。`latency_summary.json` 应同时有 RV 处理、主机收发与 LO 应答、`.2` ILA 和 HRRP 到包记录，`.3` ILA 可选。一键结果见 `selftest_hrrp_result.json`。

#### MATLAB 手动直采 32 ms 拍频与成像评估

[`code/hil_isar_live_debug.m`](../code/hil_isar_live_debug.m)

闭环中继开始下发表后，用示波器 CH1 观察去斜拍频。默认由背侧 AUX 下降沿 0.4 V 触发，按 **200 MSa/s 采集 33.3 ms**（666 万点），覆盖 1.2 ms 的 RV 段与间隙、32 ms ISAR 和 0.1 ms 余量。

- `sessionDir` 填联调会话绝对路径或 `results` 下短名。`captureSource='live'` 实采并默认保存 MAT，`'file'` 读取会话内最新 CH1 MAT（可用 `captureMatPath` 指定），`'workspace'` 复用工作区的 `dsoCapture`。
- `motionSource='auto'` 依次尝试 `'manifest'`（`frame_manifest.jsonl` 下发值）、`'rv_csv'`（`rv_frames.csv` 实测值）和 `'truth'`（场景真值）。可显式指定来源，用 `motionFrameIndex` 选对应帧，默认 `'last'`。清单已含中继距偏，勿用 `motionRangeOffsetM` 再补一次。
- `plotTargetIndex` 可取标量（默认 `1`）、向量（`1:10`、`[1 3 5]`）或 `'all'`。多目标时按网格绘制各目标的二维 ISAR 图。`plotRangeHalfWidthM=[]` 时，单目标显示完整距离轴，多目标按各自主峰 `±3 m` 放大。设为 `Inf` 显示全轴，正标量指定半宽（米）。只调显示参数时，重跑第 4 节即可。

**桌面 MATLAB**　按 `Ctrl+Enter` 依次运行第 1–4 节，只有第 2 节的 `'live'` 分支连接示波器。选中 `rcmcRadiusBins`、`phaseCompMode` 或 `motionRangeOffsetM` 的新赋值按 `F9`，**只重跑第 3、4 节**即可在同一帧上比较 HRRP、ISAR 图像与逐目标指标。

**SSH 无头导出**　在工程根目录将 `$hrrp` 设为本轮 `SESSION=` 对应的路径。下面实采一帧，离线复算时改用 `captureSource='file'`。

```powershell
& 'M:\Software\Matlab2026b\bin\matlab.exe' -batch "sessionDir='$hrrp'; captureSource='live'; motionSource='auto'; figVisible='off'; enableSaveOutputs=true; run('$PWD\code\hil_isar_live_debug.m')"
```

结果写入会话的 `uxr\isar_debug\<时间戳>`，包括 `isar_raw_hrrp.png`、`isar_image_eval.png`、`isar_metrics.csv` 和 `isar_motion_prior.csv`。

#### MATLAB 评估上位机 HRRP-UDP 矩阵（特显点补偿与 ISAR 成像）

[`code/hil_hrrp_udp_eval.m`](../code/hil_hrrp_udp_eval.m) 读取上位机保存的完整 CPI 帧（`32×1024×N`，脉冲×距离单元×目标），逐目标补偿相位、成像并评估聚焦质量。

- `sessionDir` 填会话绝对路径或 `results` 下短名。`binFile` 可直接指定 `.bin` 文件，留空时按 `binFrameIndex` 从会话的 `cpi_*.bin` 中选帧。默认 `'last'` 取最新完整帧，正整数按写入时间从早到晚计数，从 1 开始。
- 默认用 `phaseCompMode='VARIANCE_UNIT'` 做特显点补偿，设为 `'NONE'` 可对比未补偿结果。特显点最低平均功率 `phaseMinPowerDb` 默认相对最强格 `-6` dB，方差诊断门限 `phaseThreshold` 默认 `0.12`（超限仍补偿），方位窗 `windowType` 默认 `'NO'`（不加窗）。
- `plotTargetIndex` 可取 `1`、`1:10`、`[1 3 5]` 或 `'all'`。`plotRangeHalfWidthM=[]` 时单目标显示全轴，多目标网格按各自主峰 `±3 m` 放大。`Inf` 显示全轴，正标量指定半宽（米）。缩放仅作用于二维 ISAR 图。

**桌面 MATLAB**　脚本沿用工作区变量，从直采脚本切换时建议使用新工作区。设置 `sessionDir` 后按 `Ctrl+Enter` 逐节运行第 1–4 节。选中新赋值按 `F9`，同帧改补偿或窗函数只重跑第 3、4 节，仅改显示只重跑第 4 节。

**SSH 无头导出**　在工程根目录沿用本轮会话 `$hrrp`。下例适用于 10 目标帧，目标数不足 10 时改用 `plotTargetIndex='all'`。

```powershell
& 'M:\Software\Matlab2026b\bin\matlab.exe' -batch "sessionDir='$hrrp'; plotTargetIndex=1:10; figVisible='off'; enableSaveOutputs=true; run('$PWD\code\hil_hrrp_udp_eval.m')"
```

脚本默认不保存结果。上例将结果写入会话的 `hrrp_eval\<时间戳>`，包括 `hrrp_profile.png`、`hrrp_isar_eval.png` 和全帧逐目标指标 `hrrp_isar_metrics.csv`。

---

## 第 1 节：通过 SSH 连接 AMD 服务器并控制 PowerShell

### 1.1 本机 SSH 配置与两大网络排坑

本地 `~/.ssh/config` 已配置免密别名 `amd495`：

```sshconfig
Host amd495
    HostName 183.173.108.62
    User Exp
    Port 22
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
    HostKeyAlias amd495
    StrictHostKeyChecking yes
```

若 `ssh amd495` 无法连接，按已实测的两条必查项排查：

1. **本机虚拟网卡 / 代理（Mihomo / Clash TUN）**：若 `ssh -v amd495` 先显示 `Connection established` 随即报 `kex_exchange_identification: Connection closed by remote host`，说明流量被本机 TUN 接管。请在 TUN 绕过列表排除服务器网段（如 `183.173.108.0/22` 或 `183.173.0.0/16`），并用 `Find-NetRoute -RemoteIPAddress 183.173.108.62` 确认直走物理网卡。
2. **服务器 WLAN 防火墙配置文件**：若绕过 TUN 后报 `Connection timed out`，检查服务器（管理员 PowerShell）中 `Get-NetConnectionProfile` 是否把 `WLAN` 设为了 `Public`（`OpenSSH-Server-In-TCP` 仅放行 `Private`）。若是，在服务器执行一次：
   ```powershell
   Set-NetConnectionProfile -InterfaceAlias "WLAN" -NetworkCategory Private
   ```

### 1.2 SSH 登录并初始化远端 PowerShell 环境

> **重要说明**：AMD 服务器 OpenSSH 默认登录后是 `cmd.exe`，安装的是 **Windows PowerShell 5.1（`powershell.exe`，未安装 PowerShell 7 `pwsh`）**，且 Vivado / Vitis / Anaconda 默认不在 SSH 的 `PATH` 中。

**方式 A（推荐：交互式远程终端）**：

```powershell
# 1) 在本地终端登录 AMD 服务器
ssh amd495

# 2) 进入 Windows PowerShell 5.1
powershell -NoProfile
```

进入远端 PowerShell 后，每个 SSH 窗口都先设置工具和仓库路径。

```powershell
# === 工具绝对路径（AMD 服务器实测路径）===
$VIVADO = "M:\Xilinx\Vivado\2020.2\bin\vivado.bat"
$XSCT   = "M:\Xilinx\Vitis\2020.2\bin\xsct.bat"
$MATLAB = "M:\Software\Matlab2026b\bin\matlab.exe"
$PY     = "M:\Software\Anaconda3\python.exe"
$env:XILINX_VITIS  = "M:\Xilinx\Vitis\2020.2"
$env:XILINX_VIVADO = "M:\Xilinx\Vivado\2020.2"

# === 仓库与工作目录 ===
$env:RV_ROOT    = "M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\RV_ISAR_Path"
$env:MD_ROOT    = "M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\MD_ZT"
$env:FPGA_ROOT  = "M:\FPGAProj\lms\47DR_ISAR_HRRP_UDP"
$env:COUNT_ROOT = "M:\FPGAProj\lms\count_rvudp_vio"
$env:DDS_ROOT   = "M:\FPGAProj\lms\DDS_MultiLFM_UDP_motion_2x10"
```

**仅在首个窗口**为本轮实验创建一次会话目录，保留打印的绝对路径。新窗口运行上面的公共初始化段，然后按第 7 节复用同一路径。

```powershell
$env:SESSION    = "$env:RV_ROOT\results\session_$(Get-Date -Format 'yyyyMMdd_HHmmss')"
New-Item -ItemType Directory -Path $env:SESSION -ErrorAction Stop | Out-Null
Write-Output "SESSION=$env:SESSION"
```

**方式 B（自动化单条远程执行，避免 `cmd.exe` 引号转义导致挂死）**：
- 若想从本地把一段较长的 PowerShell 脚本发到服务器执行，先写本地 `.ps1` 后 `scp` 上传再运行，或用 `-EncodedCommand`：
  ```powershell
  scp .\my_step.ps1 amd495:C:/Users/Exp/AppData/Local/Temp/my_step.ps1
  ssh amd495 "powershell -NoProfile -ExecutionPolicy Bypass -File C:\Users\Exp\AppData\Local\Temp\my_step.ps1"
  ```

### 1.3 上电后先检网卡、仪器、JTAG 与串口

在远端 PowerShell 中运行，确认全部物理连线已恢复到位：

```powershell
# 1) 检查 10GbE 网卡状态、IP (192.168.10.100 须为 Preferred 且 10 Gbps) 与 MTU (9000)
Get-NetAdapter | Select-Object Name, InterfaceDescription, Status, LinkSpeed | Format-Table -AutoSize
Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -like '192.168.*' } | Select-Object InterfaceAlias, IPAddress, PrefixLength, AddressState | Format-Table -AutoSize
Get-NetIPInterface -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -like '*以太网*' } | Select-Object InterfaceAlias, NlMtu | Format-Table -AutoSize
# 注：若以太网 5 (QNA-UC10G1SF) 为 Disconnected 或 192.168.10.100 为 Tentative，须先检查 10GbE 光模块/交换机连通后再继续第 3–4 节！

# 2) 检查千兆仪器网连通性（DSOZ592A 192.168.1.2，M8195A 192.168.1.3）
Test-Connection -ComputerName 192.168.1.2, 192.168.1.3 -Count 1 -Quiet

# 3) 检查两块 XCZU47DR 的 JTAG 线缆序列号（应同时出现 47DRCOUNT001A 与 47DRHRRP0002A）
& $XSCT -eval "connect; jtag targets; exit"

# 4) 检查固定串口 COM11/13 (count) 与 COM21/23 (HRRP)
Get-CimInstance Win32_SerialPort | Select-Object DeviceID, Name, PNPDeviceID | Sort-Object DeviceID | Format-Table -AutoSize
```

---

## 第 2 节：通过 SSH + PowerShell 烧录与冷启动三台 FPGA 机箱

> **核心原则**：ZynqMP XCZU47DR 必须先由 **XSCT 一次性完成 `rst -system` → `fpga BIT` → `loadhw XSA` → `dow FSBL`（跑到 `XFsbl_Exit`）→ `dow PS_INIT_ELF` → `con`**，完成 LMK04828 锁相与 RFDC/DDR 初始化之后，再在**第 3 节**用 Vivado Hardware Manager 配 VIO（且第 3 节**不再重烧 BIT**，避免冲掉刚跑完的 PS/RFDC 初始化状态）。

### 2.1 `.1` 信号产生机箱（SD 卡 `BOOT.BIN` 冷启动）

1. 确认机箱已插入 `UDP_Jumbo_motion_2x10`（`digital_dac` + `FULL_INIT` PS）`BOOT.BIN` SD 卡并拨到 SD 启动模式。
2. 上电等待 **5–10 s**，等待 PS 自动完成 LMK04828、RFDC、DAC MTS 与 Nyquist 区配置（第 4 节将通过 UDP `STATUS(1)` 读回 `digitalDac=1, rfReady=1, rfFault=0` 验证）。
3. **切勿**通过 JTAG 对 `.1` 执行 `program_hw_devices` 或 `rst -system`。

### 2.2 `.3` 测速测距机箱（`count`）通过 SSH → PowerShell 完整烧录与冷启动

已验证实机交付件全部位于服务器 `M:\FPGAProj\lms\count_rvudp_vio\`：
- Bitstream / LTX / XSA：`myrftest_udp_vio_v1.bit`、`myrftest_udp_vio_v1.ltx`、`myrftest_udp_vio_v1.xsa`
- FSBL / PS 初始化 ELF：`count_rvudp_vio_fsbl.elf`、`count_rvudp_vio_init.elf`
- 多板安全烧录脚本：`launch_count_ps_init.tcl`（强制按 `-cable "*47DRCOUNT001A*"` 唯一绑定线缆与 PL/PS TAP，并在烧录前检查 `reg.jprogram`，不会误烧另一块板）

在远端 PowerShell 中直接粘贴运行（自动后台抓取 **`COM11` 115200** 串口日志并完成烧录）：

```powershell
$ErrorActionPreference = 'Stop'
$uartLog = "$env:SESSION\count_coldboot_com11.log"
Remove-Item $uartLog -Force -ErrorAction SilentlyContinue

# 1) 后台打开 COM11 (115200 8N1) 录制 PS 冷启动串口日志
$uartJob = Start-Job -ScriptBlock {
    param($logPath)
    $sp = New-Object System.IO.Ports.SerialPort 'COM11', 115200, 'None', 8, 'One'
    $sp.ReadTimeout = 500; $sp.Open()
    $sw = [System.IO.StreamWriter]::new($logPath, $false, [System.Text.Encoding]::UTF8)
    $sw.AutoFlush = $true
    $deadline = (Get-Date).AddSeconds(65)
    try {
        while ((Get-Date) -lt $deadline) {
            try { $c = $sp.ReadExisting(); if ($c.Length -gt 0) { $sw.Write($c) } } catch {}
            Start-Sleep -Milliseconds 100
        }
    } finally { $sw.Close(); $sp.Close() }
} -ArgumentList $uartLog
Start-Sleep -Seconds 1

# 2) 通过 XSCT 烧录 BIT + XSA + FSBL + count_rvudp_vio_init.elf
& $XSCT "$env:COUNT_ROOT\launch_count_ps_init.tcl" `
    -cable "*47DRCOUNT001A*" `
    -bit   "$env:COUNT_ROOT\myrftest_udp_vio_v1.bit" `
    -xsa   "$env:COUNT_ROOT\myrftest_udp_vio_v1.xsa" `
    -fsbl  "$env:COUNT_ROOT\count_rvudp_vio_fsbl.elf" `
    -elf   "$env:COUNT_ROOT\count_rvudp_vio_init.elf"
$xsctRc = $LASTEXITCODE
Write-Output "COUNT_XSCT_RC=$xsctRc"

# 3) 等待 15 s 让 LMK 锁相 + RFDC MTS 打印完毕，随后停止抓串口并显示日志
Start-Sleep -Seconds 15
Stop-Job $uartJob -ErrorAction SilentlyContinue
Remove-Job $uartJob -Force -ErrorAction SilentlyContinue
Write-Output "=== COM11 UART LOG ==="
if (Test-Path $uartLog) { Get-Content $uartLog -Raw }
if ($xsctRc -ne 0) { throw "count XSCT boot failed with $xsctRc" }
```

**验收判据**：
- 终端输出 **`COUNT_PS_INIT_LAUNCH_PASS`** 且 `COUNT_XSCT_RC=0`；
- `COM11` 日志包含 LMK 双 PLL 锁相及 **`Successfully ran MTS Example`**。

**（按需）开启 `.3` 机箱 DDMZM 偏置点自动锁定（`COM13`，9600 bps）**：

```powershell
& $PY "$env:COUNT_ROOT\ddmzm_bias_ctl.py" start --port COM13 --baud 9600
# 实验结束后如需停止偏压控制：
# & $PY "$env:COUNT_ROOT\ddmzm_bias_ctl.py" stop  --port COM13 --baud 9600
```

### 2.3 `.2` 匹配滤波机箱（`HRRP_UDP`）通过 SSH → PowerShell 完整烧录与冷启动

**脚本烧录**　在 RV 工程根目录使用第 1.2 节的本轮目录。`boot -Target hrrp` 默认按模式选镜像，Mode A → `fixg5_d2`，Mode B → `dly_d3`。手工目录没有模式记录时默认 A，B 模式请加 `-Mode B`。也可显式传 `-Image fixg5_d2|dly_d3|6us_d1`，下例仅用于第 12 节。

```powershell
$s = $env:SESSION
.\bench\exp.ps1 boot -Target hrrp -Image 6us_d1 -Session $s
```

确认 `hrrp boot PASS` 并核对 `$s\logs` 下的 XSCT、COM21 日志。`-Image` 仅对当次 `.2` 操作生效，后续 `arm`、`ila`、`fft-scale` 也要选与 BIT 匹配的镜像。`6us_d1` 烧录后返回第 12 节，跳过常规 A/B 配置。

**手工 XSCT 参考**　`.2` 复用 `launch_count_ps_init.tcl`，按 `-cable "*47DRHRRP0002A*"` 冷启动，后台抓取 **COM21（115200）**。若已用脚本烧录，后续手工 Vivado 只需运行下方变量选择段，勿重复烧录。

```powershell
$ErrorActionPreference = 'Stop'

$HRRP_MODE = "A"   # 三机箱选 A 或 B，第 12 节改为 "6us_d1"

if ($HRRP_MODE -eq "A") {
    $BIT_HRRP  = "$env:FPGA_ROOT\exports\fixg5_d2\myrftest_dual_trig_delay_fixed_g5.bit"
    $LTX_HRRP  = "$env:FPGA_ROOT\exports\fixg5_d2\myrftest_dual_trig_delay_fixed_g5.ltx"
    $XSA_HRRP  = "$env:FPGA_ROOT\exports\fixg5_d2\47DR_ISAR_HRRP_UDP.xsa"
    $FSBL_HRRP = "$env:FPGA_ROOT\exports\fixg5_d2_init\fsbl_a53.elf"
    $ELF_HRRP  = "$env:FPGA_ROOT\exports\fixg5_d2_init\ISAR_PL_UDP_init.elf"
} elseif ($HRRP_MODE -eq "B") {
    $BIT_HRRP  = "$env:FPGA_ROOT\exports\dly_d3\myrftest_dual_trig_delay.bit"
    $LTX_HRRP  = "$env:FPGA_ROOT\exports\dly_d3\myrftest_dual_trig_delay.ltx"
    $XSA_HRRP  = "$env:FPGA_ROOT\exports\dly_d3\47DR_ISAR_HRRP_UDP.xsa"
    $FSBL_HRRP = "$env:FPGA_ROOT\exports\dly_d3_init\fsbl_a53.elf"
    $ELF_HRRP  = "$env:FPGA_ROOT\exports\dly_d3_init\ISAR_PL_UDP_init.elf"
} elseif ($HRRP_MODE -eq "6us_d1") {
    $BIT_HRRP  = "$env:FPGA_ROOT\exports\6us_d1\myrftest_dual_6us.bit"
    $LTX_HRRP  = "$env:FPGA_ROOT\exports\6us_d1\myrftest_dual_6us.ltx"
    $XSA_HRRP  = "$env:FPGA_ROOT\exports\6us_d1\47DR_ISAR_HRRP_UDP.xsa"
    $FSBL_HRRP = "$env:FPGA_ROOT\exports\6us_d1_init\fsbl_a53.elf"
    $ELF_HRRP  = "$env:FPGA_ROOT\exports\6us_d1_init\ISAR_PL_UDP_init.elf"
} else {
    throw '请选择 A、B 或 6us_d1'
}
```

仅手工烧录时继续执行。

```powershell
$uartLog = "$env:SESSION\hrrp_coldboot_com21.log"
Remove-Item $uartLog -Force -ErrorAction SilentlyContinue

# 1) 后台打开 COM21 (115200 8N1) 录制 PS 冷启动串口日志
$uartJob = Start-Job -ScriptBlock {
    param($logPath)
    $sp = New-Object System.IO.Ports.SerialPort 'COM21', 115200, 'None', 8, 'One'
    $sp.ReadTimeout = 500; $sp.Open()
    $sw = [System.IO.StreamWriter]::new($logPath, $false, [System.Text.Encoding]::UTF8)
    $sw.AutoFlush = $true
    $deadline = (Get-Date).AddSeconds(65)
    try {
        while ((Get-Date) -lt $deadline) {
            try { $c = $sp.ReadExisting(); if ($c.Length -gt 0) { $sw.Write($c) } } catch {}
            Start-Sleep -Milliseconds 100
        }
    } finally { $sw.Close(); $sp.Close() }
} -ArgumentList $uartLog
Start-Sleep -Seconds 1

# 2) 通过 XSCT 烧录 BIT + XSA + FSBL + ISAR_PL_UDP_init.elf
& $XSCT "$env:COUNT_ROOT\launch_count_ps_init.tcl" `
    -cable "*47DRHRRP0002A*" `
    -bit   $BIT_HRRP `
    -xsa   $XSA_HRRP `
    -fsbl  $FSBL_HRRP `
    -elf   $ELF_HRRP
$xsctRc = $LASTEXITCODE
Write-Output "HRRP_XSCT_RC=$xsctRc"

# 3) 等待 15 s 让 LMK(7s) + RFDC ADC1/ADC0 初始化打印完成
Start-Sleep -Seconds 15
Stop-Job $uartJob -ErrorAction SilentlyContinue
Remove-Job $uartJob -Force -ErrorAction SilentlyContinue
Write-Output "=== COM21 UART LOG ==="
if (Test-Path $uartLog) { Get-Content $uartLog -Raw }
if ($xsctRc -ne 0) { throw "HRRP XSCT boot failed with $xsctRc" }
```

**验收判据**：
- 终端输出 **`COUNT_PS_INIT_LAUNCH_PASS`** 且 `HRRP_XSCT_RC=0`；
- `COM21` 日志出现 **`PL_UDP_INIT_READY: LMK and RFDC ADC1+ADC0 initialized, no PS TCP`**，且 `ADC1/ADC0 TileState=0x0F`。

---

## 第 3 节：通过 SSH + PowerShell 配置 `.3` 与 `.2` 的 VIO 网络与参数

### 3.1 配置 `.3` 测速测距机箱（`count_board_arm.tcl`）

在远端 PowerShell 中运行（把 `.3` 配置为 `MAC 02:00:00:00:00:03`、`192.168.10.3:5000 -> 192.168.10.100:12002`、`board_id=3`、`240000` 采样点 = 1.2 ms RV 段）：

```powershell
& $VIVADO -mode batch -nolog -nojournal `
    -source "$env:FPGA_ROOT\repo\script\count_board_arm.tcl" `
    -tclargs -device "*/47DRCOUNT001A/xczu47dr*" `
             -local_mac 02:00:00:00:00:03 `
             -local_ip 192.168.10.3 `
             -peer_ip 192.168.10.100 `
             -local_port 5000 `
             -peer_port 12002 `
             -board_id 3 `
             -samples 240000 `
             -run_enable 1

# 核对 AMD 服务器 ARP 表（应看到 192.168.10.3 -> 02-00-00-00-00-03）
Get-NetNeighbor -AddressFamily IPv4 | Where-Object { $_.IPAddress -like '192.168.10.*' } | Select-Object InterfaceAlias, IPAddress, LinkLayerAddress, State | Format-Table -AutoSize
```

**验收判据**：输出中 `udp_link_up=1`、`udp_configured=1`、`udp_cfg_fault=0`、`ARP_peer_ready=1`，且 `u_udp_vio` 回显 `local_ip=192.168.10.3 peer_port=12002 board_id=3`。

### 3.2 配置 `.2` 匹配滤波机箱（`hrrp_board_arm.tcl`）

**下面的 1200 µs 延迟只适用于带 RV 前段的三机箱帧。** `6us_d1` 纯 ISAR 回放改用第 12 节的零延迟命令。正式 arm 会先停板内触发、按参数配置网络与 VIO，再使能采集。回放中调缩放用第 3.3 节。

第 2.3 节已由 XSCT 烧好 BIT 与 PS ELF。服务器部署 P1-1 脚本后，使用原生 `hrrp_board_arm.tcl -ltx <path>` 绑定同一模式的探针，保留 RFDC/LMK 初始化状态。`-ltx` 可与 `-status_only` 组合，与 `-program` 互斥。仅当两项 `-program`、`-ltx` 都省略且设备当前 `PROBES.FILE` 为空时，脚本才回退到旧 `dly_d2.ltx`（完整路径为 `exports/dly_d2/myrftest_dual_trig_delay.ltx`）。

```powershell
$armScript = "$env:FPGA_ROOT\repo\script\hrrp_board_arm.tcl"
$radiusArgs = @()
if ($HRRP_MODE -eq "A") { $radiusArgs = @('-rcmc_radius', '250') }  # 默认 80，范围 0..1024
& $VIVADO -mode batch -nolog -nojournal -source $armScript `
    -tclargs -device "*/47DRHRRP0002A/xczu47dr*" -ltx $LTX_HRRP `
    -local_mac 02:00:00:00:00:02 -local_ip 192.168.10.2 -peer_ip 192.168.10.100 `
    -local_port 5000 -peer_port 12001 -board_id 2 -delay_us 1200 `
    -host_params 1 -mode continuous -clear_sticky 1 @radiusArgs

# 核对 ARP 表（应同时看到 .2 与 .3）
Get-NetNeighbor -AddressFamily IPv4 | Where-Object { $_.IPAddress -like '192.168.10.*' } | Select-Object InterfaceAlias, IPAddress, LinkLayerAddress, State | Format-Table -AutoSize
```

**验收判据**：
- DDR 状态行 `ready=3`，另查 `host_mode=1`、`delay_us=1200`、`enabled=1` 及 `u_udp_vio` 中的 `local_ip=192.168.10.2`、`peer_port=12001`、`board_id=2`。
- 模式 A 下额外确认 **`rcmc_radius=250 effective_radius=250`**。

只读 VIO 状态时使用同一份 LTX。

```powershell
& $VIVADO -mode batch -nolog -nojournal -source "$env:FPGA_ROOT\repo\script\hrrp_board_arm.tcl" `
    -tclargs -device "*/47DRHRRP0002A/xczu47dr*" -ltx $LTX_HRRP -status_only
```

> 历史兼容方式通过 `experiment_hw_helpers_only` Tcl 包装脚本预绑探针，适用于尚未部署 P1-1 的旧脚本。

### 3.3 在线调节三路 FFT 缩放

**脚本入口**　在 RV 工程根目录沿用 `$s = $env:SESSION`。`arm` 只写显式指定的缩放项，未传时保留板上值。只有冷启动 `boot` 重烧 BIT 才自动恢复默认值。采集中使用 `fft-scale`，不停触发、不改网络。

**交互向导**　运行 `.\bench\exp.ps1 fft-scale -Session $s`（可加 `-Interactive`），按板上 BIT 选镜像。`[S]` 刷新，`[W]` 改缩放（回车保留），`[C]` 清零复读，`[G]` 快采，`[M]` MATLAB 精评，`[Q]` 退出。仅 `6us_d1` 支持在线清零，`[W]` 写入后等 50 ms 再清零并观察 250 ms。旧版读状态自动加 Tcl `-check_ila`，也可显式传 `-CheckIla`。

**非交互单行**　以下仅用于 `6us_d1`。先查状态，确认 G6 FFT 溢出后再执行第二行。

```powershell
.\bench\exp.ps1 fft-scale -Image 6us_d1 -StatusOnly -Session $s
.\bench\exp.ps1 fft-scale -Image 6us_d1 -RcmcFftScale +1 -ClearOverflow -WatchMs 250 -Session $s
```

**改完直接看 ISAR**　三机箱持续回放时无需重跑 `init`、`arm`、`dds`、`awg`。保持 `relay` 持续下发参数，`.2` 上位机模式的 4 级 FIFO 为空会忽略触发。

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

**MATLAB 16 列精评**　对快照做精评时，`[M]` 需要 `[G]` 保存的 BIN，启动向导时请勿加 `-NoSaveBin`。非交互模式下 `-NoSaveBin` 需要正数 `-GrabFrames`，不能同时加 `-RunMatlabEval`。单用 `-RunMatlabEval` 取会话根目录最新完整 CPI，不搜索快照子目录。手工启动的中继不在受管进程列表中，确认外部已持续下发参数时可加 `-AllowWithoutRelay` 直收。

**手工 Vivado 参考**　`repo/script/hrrp_board_arm.tcl` 负责初始化，`hrrp_fft_scale.tcl` 复用同目录的 arm 脚本，在线只操作 `u_isar_vio` 的缩放与状态。两份脚本须一起部署。

| PowerShell / Tcl 参数 | 寄存器与用途 | `fixg5_d2` / `dly_d3` 默认值 | `6us_d1` 默认值 |
|---|---|---|---|
| `-RangeFftScale` / `-range_fft_scale` | `probe_out1`，G4 两路共用的距离 FFT，4096 点核只用低 12 位 | `0x6AAA` | `0x0AAA` |
| `-RcmcFftScale` / `-rcmc_fft_scale` | `probe_out2`，G6 RCMC 正向 FFT，12 位 | `0x000` | `0x000` |
| `-RcmcIfftScale` / `-rcmc_ifft_scale` | `probe_out3`，G6 RCMC 逆向 IFFT，12 位 | `0x2AA` | `0x2AA` |

XFFT 自低位起每 2 bit 编码一级，`00/01/10/11` 分别右移 0/1/2/3 bit，总右移量为各级之和。`fft-scale` 的 `+N/-N` 调整总右移量。`-ClearOverflow` 对应 Tcl `-clear_overflow`，通过 `probe_out0[7]` 与 `-clear_sticky 1` 共用清零脉冲。

**先读回。** 沿用第 1.2、2.3 节变量。`6us_d1` 直接读 VIO。`fixg5_d2` 和 `dly_d3` 需要 `-check_ila`，不要与第 7 节的 ILA 抓取并发。

```powershell
$fftScript = "$env:FPGA_ROOT\repo\script\hrrp_fft_scale.tcl"
$fftArgs = @('-mode','batch','-nolog','-nojournal','-source',$fftScript,
             '-tclargs','-device','*/47DRHRRP0002A/xczu47dr*','-ltx',$LTX_HRRP)
if ($HRRP_MODE -eq '6us_d1') {
    & $VIVADO @fftArgs -status_only
} else {
    & $VIVADO @fftArgs -status_only -check_ila
}
```

| 板上版本 | 如何判读 |
|---|---|
| `6us_d1` | `probe_in4[9:5]` 从低到高为 `[5]` G4 lane 0、`[6]` G4 lane 1、`[7]` G6 FFT、`[8]` G6 IFFT、`[9]` G9 总错误。只有前四项参与 `overflow_detected` 和 `-fail_on_overflow`。单独出现 `g9_error_sticky=1` 时还要排查其他错误。 |
| `fixg5_d2` / `dly_d3` | 可调三路缩放。`-check_ila` 立即抓 `u_isar_ila`，从 128 位 `isar_status_1` 读 `isar_status[48]` 总错误位。无法定位具体 FFT 核，也不支持在线清零。`overflow_detected=unknown` 表示缺少逐核探针。 |

**按回波调整，再重新观察。** 缩放字是各级右移量的编码，可用十进制或 `0x` 十六进制。强回波出现溢出时，从最先报错的级开始增加右移量。弱回波且持续无溢出时，逐级减少右移量，对照同一目标的峰值和噪声底。每轮只改一路，保留可回退的原值。

```powershell
# 仅 6us_d1，分行执行。第一行示范写回三路基线，微调时只传要改的一项
& $VIVADO @fftArgs -range_fft_scale 0x0aaa -rcmc_fft_scale 0x000 -rcmc_ifft_scale 0x2aa
# 等旧 CPI 处理完，保存状态后再清零。确保观察期内有新参数和有效回波
& $VIVADO @fftArgs -clear_overflow -watch_ms 250
& $VIVADO @fftArgs -status_only -fail_on_overflow
```

脚本只写指定的影子寄存器，回读后翻转 `probe_out0[6]` 一并提交，从新接收的 CPI 生效。`-clear_overflow` 同时清触发和主机参数相关粘滞状态。`-watch_ms 250` 等待 250 ms 后读一次，`-status_only` 只读不清。确认有新 CPI 落盘后再看四个溢出位和总错误位。`HRRP_FFT_SCALE_PASS` 只说明脚本执行完成。

---

## 第 4 节：通过 SSH + PowerShell（无头 MATLAB）配置 `.1` 信号产生机箱

本节命令按三机箱 A/B 模式装表。6 µs 回放须先按第 12.2 节调整 `compileChassis18` 脉宽并选择触发模式，不能直接沿用下面的默认装表命令。

> **冷启动必做**：`.1` 机箱从 SD 卡 `BOOT.BIN` 冷启动后仅完成 PS/RFDC 初始化（`rfReady=1`），PL 侧复位值为 `configured=0, armed=0, burst_mode=0, motion=0, quiet_words=0`。每次 `.1` 断电重启后，**必须**在启动中继前执行一次波形与 18 GHz 机箱实测标定表装载。

实测标定文件 `chassis18_H.mat` 已核验并同步就位于服务器：
`M:\FPGAProj\lms\DDS_MultiLFM_UDP_motion_2x10\build\compress_20261207_232359\chassis18_H.mat`（纯时序排查也可临时填 `"unity"`）。

服务器在 `$env:DDS_ROOT` 下直接部署 `MATLAB/`。开发机完整检出 `UDP_Jumbo_motion_2x10` 分支时，驱动位于 `D:\FPGAProj\UDP_Jumbo_motion_2x10\DDS_MultiLFM_UDP\MATLAB\`，其下同样有 `reference/`。

在远端 PowerShell 中直接通过无头 MATLAB 执行（**执行前请先暂停外部 AWG B12 触发**）：

```powershell
# 模式 A（推荐：移动本振 step2x10 -> setMotionCycle(1.2, 32)）
# 若切模式 B（旧版固定本振 burst），将 setMotionCycle(1.2, 32) 改为 setBurstCycle(1.2, 32)
$DDS_CYCLE_CMD = if ($HRRP_MODE -eq "A") { "board.setMotionCycle(1.2, 32);" } else { "board.setBurstCycle(1.2, 32);" }

$mCmd = @"
addpath('M:\FPGAProj\lms\DDS_MultiLFM_UDP_motion_2x10\MATLAB', 'M:\FPGAProj\lms\DDS_MultiLFM_UDP_motion_2x10\MATLAB\reference');
modelFile = 'M:\FPGAProj\lms\DDS_MultiLFM_UDP_motion_2x10\build\compress_20261207_232359\chassis18_H.mat';
board = prepare_chassis18(modelFile, '192.168.10.100', '192.168.10.1');
board.stop();
board.clearQueue();
$DDS_CYCLE_CMD
board.arm();
st = board.status();
bst = board.burstStatus();
disp(st);
disp(bst);
assert(st.digitalDac && st.rfReady && ~st.rfFault && st.configured, 'DDS status check failed');
assert(bst.enabled && bst.cyclic, 'DDS burst cycle check failed');
clear board;
fprintf('DDS_COLDBOOT_CONFIG_PASS\n');
"@

& $MATLAB -batch $mCmd
```

**验收判据**：
- `st`：`digitalDac=1`、`rfReady=1`、`rfFault=0`、`configured=1`；
- `bst`：`enabled=1`、`cyclic=1`、`silenceMs=1.2`、`subframes=32`，且模式 A 下 **`motion=1`**（模式 B 下 `motion=0`）；
- 打印 `DDS_COLDBOOT_CONFIG_PASS` 且 `matlab -batch` 退出后自动释放本机 UDP `12000` 端口。

### 用前两机箱自测结果校准中继

在 RV 工程根目录沿用联调时填写的 `selftest_calibration.json` 和第 1.2 节的本轮目录。以下参数作用于后续中继，不改变 DDS 配置文件。

`dryrun`、`capture start` 和 `run-preset` 的 `selftest_hrrp`、`single_zxt4`、`single_rcs10`、`multiframe` 均可用 `-CalibrationJson` 自动启用校准。`countSession` 和 `ddsSession` 至少填一项，支持 `-SessionRoot` 下的短目录名或绝对路径。先用 `-DryRun` 读取真实结果，核对 `AUTO_CAL` 中的配置文件、报告来源、公式和生效值。

```powershell
.\bench\exp.ps1 dryrun -Session $env:SESSION -Mode $HRRP_MODE -CalibrationJson .\bench\profiles\selftest_calibration.json -DryRun
```

`-CountSelfTestSession` 和 `-DdsSelfTestSession` 可逐项覆盖 JSON 中的目录。不用 JSON 时，仍可用 `-AutoCalibrate` 加其中一个或两个目录。

- `.3` 优先读 `selftest_count_result.json` 的 `rv`，否则取最新的 `dryrun_*\rv_error_summary.json`。`RangeOffsetM` 直接采用 `suggest_range_offset_m`，缺字段时取 `-range_err_m.mean`。
- `.1` 优先读 `selftest_dds_result.json` 的 `lo`，否则取最新的 `lo_eval_*.json`。`LoOffsetUs = -commonOffsetUs`，仅补偿硬件公共时延。中继已将 `.3` 距偏用于 HRRP 和 LO，**不要再扣一次等效时延**。
- 例如距偏建议为 `-32.55 m`、公共时延为 `0.141 µs` 时，结果为 `-RangeOffsetM -32.55 -LoOffsetUs -0.141`。显式参数逐项优先，追加 `-LoOffsetUs -0.2` 只替换 LO。未提供自测的另一侧沿用显式值或配置默认值。

---

## 第 5 节：向 M8195A AWG 烧写回波数据与触发信号

阶段 2 使用 M8195A `004,16G,SEQ` 和 DSOZ592A。先按第 5.1–5.2 节做 **单帧成像验证**，再按第 5.4 节和第 10 节进行 **3–4 帧重叠循环采集与联合识别**。两条路线都支持 `zxt4` 和 `rcs10`。AWG 在 64 GSa/s 下每帧 `33.2 ms = 1.2 ms RV + 32 ms ISAR`，共 2,124,800,000 点。先按第 0.2 节核对仪器地址、同步输出和可用容量。

**物理历元步长与 `1.2 ms` 偏置**　`33.2 ms` 是 AWG 播放一帧复合波形的时长。`Δt_scene = t_{k+1} - t_k` 是生成相邻回波时目标飞行与微动演化的时间，与播放周期和换批等待无关。默认稀疏抽帧 `0:0.2:2.0` 共 11 帧，步长 `0.2 s`。连续实时帧 `0, 0.0332, 0.0664, … s` 的步长为 `0.0332 s`。

默认 `rvDurationSec = 1.2e-3`、`rvIsarGapSec = 0`。第 k 帧的 RV 参考时刻为 `t_k`，ISAR PRI 0 为 `t_k + 0.0012 s`。除回卷边界外，`RV(k)` 到 `ISAR(k+1)` 要外推 `Δt_scene + 0.0012 s`。MD_ZT 重建 ISAR 时刻时已计入偏置，相邻首脉冲间隔仍为 `Δt_scene`。

| 实验步骤 | `bench/exp.ps1` 参数与偏置处理 |
|---|---|
| `dryrun` 验包 | 固定用 `-DtSec 0`，只核对 `.3` 在 `t=0` 的距速与真值，不发本振 |
| 单帧手工采集 | `capture start -DtSec 0.0012` 补偿帧内时差。默认 `0` 仅留作零外推基线或纯链路联测 |
| 单帧预设 | `selftest_hrrp`、`single_zxt4`、`single_rcs10` 均用 `0`，不接受独立 `-DtSec`。需补偿时改手工采集 |
| 路径 A · 多帧循环 | `capture start -CyclicPlayback -EpochStepSec 0.2 -CompensateRvDelay` 只将中继 `--dt-sec` 增至 `0.2012`。连续实时帧给 `0.0332`，中继为 `0.0344`。与 `-DtSec`、`-UseSchedule` 互斥 |
| 重叠循环批联合评估 | `eval-md -Sessions … -BatchFrameSelection cyclic` 自动读取各批 RV 历元和 ISAR 延迟，不另加偏置 |
| 路径 A · 循环评估 | `eval-md -CyclicMode force -CyclicEpochStepSec` 填真实步长 `0.2` 或 `0.0332`，不加偏置 |
| 路径 B · 计划分批 | `awg -Waveform multiframe` 和 `run-preset -Preset multiframe` 的 `-Epochs` 填 RV 段起始历元，不加偏置。`capture start -UseSchedule` 由中继自动加，不能再传 `-DtSec` |
| 路径 B · 按计划评估 | `eval-md` 自动恢复 RV 和 ISAR 时刻，无需再加 |
| 单会话与 `last` / `all` 合并 | `eval-md -Epochs` 填 ISAR 首脉冲绝对时刻，从对应 RV 历元换算时加 `0.0012 s`。`eval-md -Sessions … -EpochStepSec` 填相邻选中帧的真实间隔，不加偏置 |

路径 A、B 区分回放方式，板卡模式 A、B 见第 0.2 节。**重复播放同一历元的单帧不能用 `-CyclicPlayback`**，否则会按非零步长错误外推距离。K = 1 逐历元独立采集与 `last` 联合评估仍保留。

已有外部循环源可用 `run-preset -Preset multiframe -CyclicPlayback -EpochStepSec 0.2 -CompensateRvDelay`。自动 `force` 评估仍用 0.2 s。此预设用于单会话，重叠循环批按第 5.4 节手工上传。

单帧 AWG 播放并通过第 6 节验包后，若需长时间观摩，请按第 7 节在服务器远程桌面内直接打开 PowerShell，运行 `capture start -DtSec 0.0012 -ShowGui -NoSaveBin -MaxCpiFrames 0`。SSH 采集保留默认 `--no-gui`。

**提前准备 H3：离线缓存与零合成回放**

可以在上电前完成本步。仓库根目录运行以下命令，`awg-cache` 独立于 `results\.current_session`，不访问仪器或 UDP。变速版保留默认初距和加速度，10 个径向速度覆盖 3468–3808 m/s；H3 还需选择 `coneSwingSpin`。两版后台任务建议错峰运行，每库预留至少 47 GB。默认 `BelowNormal`、约一半逻辑核；可加 `-MaxThreads 8` 或 `-Foreground`。

```powershell
$truth = '.\bench\profiles\targets_h3_varvel10.json'
$zxt = '.\cache\h3_zxt4'; $rcs = '.\cache\h3_rcs10'
$h3 = @{MicroMotionMode='coneSwingSpin'; TargetsJson=$truth; Epochs='0:0.2:2.0'}
.\bench\exp.ps1 awg-cache start -LibraryDir $zxt -TargetModel zxt4 @h3
.\bench\exp.ps1 awg-cache status -LibraryDir $zxt
.\bench\exp.ps1 awg-cache logs -LibraryDir $zxt -Tail 30
# 第二版：另用目录后台生成；以下 stop 和重启仅在需要时执行
.\bench\exp.ps1 awg-cache start -LibraryDir $rcs -TargetModel rcs10 @h3
.\bench\exp.ps1 awg-cache stop -LibraryDir $rcs
.\bench\exp.ps1 awg-cache status -LibraryDir $rcs
# 确认进程退出后原样重跑
.\bench\exp.ps1 awg-cache start -LibraryDir $rcs -TargetModel rcs10 @h3
```

`cache_job.json` 管理 PID 和日志。首帧扫描完成前中断需重扫；此后所有帧共用首帧峰值 × 1.20，单遍量化 CH1 和 CH3/CH4 双帧同步标记。每写完一块即更新 `.state.json`，恢复时只保留 `.bin.part` 已提交前缀，完整 `.bin` 直接跳过。更换模型、微动、历元或目标须换库。以 `AWG_CACHE_DONE` 和 `progress.json` 的 `completed` 确认成功；核对清单中每帧 4,249,600,000 字节及削波点数。

完成台架预检与配置后，用 `init -TargetsJson $truth` 为单帧及每一批分别建会话。以下 `$s`、`$b1` 是各自的会话路径。仅需替换第 5.1 或 5.4 节的发波命令，不再传 `-Waveform`、`-TargetModel` 或 `-TargetsJson`：

```powershell
.\bench\exp.ps1 awg -FromCacheDir $zxt -EpochSec 0.2 -Session $s
# 单帧采集结束后
.\bench\exp.ps1 awg -Stop -Session $s
$batch = @{FromCacheDir=$rcs; CyclicSequence=$true; BatchIndex=1; Session=$b1; FramesPerBatch=3; OverlapFrames=1}
.\bench\exp.ps1 awg @batch -ScheduleOnly
.\bench\exp.ps1 awg @batch
```

上述普通库单帧 ARB 按 RV 历元匹配（容差 1 ns）。循环默认 Sequence，按库内全部历元分批，可用 `-Epochs` 取子集。需要单段回退时两步都传 `-PlaybackMode arb`。四帧确认容量后改用 `-FramesPerBatch 4 -MaxBatchSamples 8589934592`。核对 `awg_cyclic_batch.json` 的模型和有效历元，采集完成后 `awg -Stop -Session $b1`。`awg-cache stop` 只停止建库，不会关闭 AWG 输出。

**单目标紧凑 Sequence 与 H3 参数对照**

以下命令在仓库根目录依次生成 A、B、C 三组 21 帧库，固定默认列表第 5 个目标，只改六个微动标量。省略的字段取工程默认值。检查 `waveform_library.json` 中的 `microMotionParams` 确认生效值，换参数或存储格式须另选目录。

```powershell
$compact = @{TargetModel='zxt4'; TargetIndices='5'; MicroMotionMode='coneSwingSpin';
             Epochs='0:0.1:2.0'; CompactZeroRuns=$true; Foreground=$true}
.\bench\exp.ps1 awg-cache start @compact -LibraryDir .\cache\h3_a -SpinHz 1 -PrecessionHz 1 -PrecessionAngleDeg 10 -SwingHz 1 -SwingMinDeg -5 -SwingMaxDeg 5
.\bench\exp.ps1 awg-cache start @compact -LibraryDir .\cache\h3_b -SpinHz 1.25 -PrecessionHz 1.5 -PrecessionAngleDeg 8 -SwingHz 2.5 -SwingMinDeg -6 -SwingMaxDeg 6
.\bench\exp.ps1 awg-cache start @compact -LibraryDir .\cache\h3_c -SpinHz 2 -PrecessionHz 2 -PrecessionAngleDeg 12 -SwingHz 3 -SwingMinDeg -4 -SwingMaxDeg 7
```

每个双标记采样字同时含 DAC 和标记位。建库只压缩连续至少 12 个全零的 5,120 点区间，合计 61,440 点或 0.96 µs。有效段字节原样存入 `.cbin`，`.runs.json` 编排有效段及共享零段。断电后原命令按 `.state.json` 恢复 `.cbin.part`。M8195A 段 1 只上传一次，序列表第 4 个参数 `segLoopCount` 决定重复次数。物理段和序列表各自最多 524,288 项。

以下在新会话预览 B 组，检查 `awg_cyclic_batch.json` 后再按第 10 节的台架流程发波、采集和停播。采集步长设为 0.1 s。换组时同步更换库路径与会话。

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

计划中 `logicalSamplesAwg=44620800000`，`samplesAwg=5120+sum(activeSamples)`。单目标预计约 4.5–6.1 GSa，以每批实际占用不超过 8,000,000,000 点为准。应有 `cycleLength=21`、`numBatches=1`，剔除回卷首帧后 `validEpochsSec` 共 20 项。紧凑库单帧自动连续播放 Sequence，循环也仅支持 Sequence。22 帧请在新目录使用 `0:0.1:2.1`、`FramesPerBatch=22` 和零重叠，保留 21 个有效历元。

**在 MATLAB 中切换目标微动模式与参数**

在线 `awg -Waveform` 在 `bench/matlab/bench_awg_tx.m` 中设置 H1。离线 `awg-cache start` 可用 `-MicroMotionMode` 选择，默认 H3。直接运行 MATLAB 发波脚本时可预置 `hilCfg.simCfg.isar.bodyRotationMode`（替换第 5.1、5.3 节示例中的对应赋值）。

| 锥尖微动 | `bodyRotationMode` |
|---|---|
| H0 静止锥尖 | `'spin'`，若还要停止自旋，设 `spinFrequencyHz = 0` |
| H1 纯进动（在线默认） | `'coneSpin'` |
| H2 纯摆动 | `'swingSpin'` |
| H3 进动 + 摆动（建库默认） | `'coneSwingSpin'` |

离线建库时可用上述六个命令行参数覆盖 `config/rv_isar_default_config.m` 中的默认值，库内全部目标共用这些标量。默认 `spinFrequencyHz`、`precessionFrequencyHz`、`swingFrequencyHz` 均为 1 Hz，`precessionHalfAngleDeg` 为 10°，`swingAngleMinDeg`、`swingAngleMaxDeg` 分别为 −5°、+5°。

### 5.1 单帧 10 目标四散射点锥体（ZXT4）

**逐历元循环**　在 RV 工程根目录将 `$s` 设为本批新会话目录（如 `$s = $env:SESSION`）。用 `awg -Waveform zxt4 -EpochSec <t_k>` 烧录并连续循环播放一帧。`t_k` 是 RV 段起始历元（秒，默认 `0`），不加 `0.0012 s`。下例取 `t_k = 0.2 s`，使用 FEKO RCS 时将 `zxt4` 换为 `rcs10`。

```powershell
.\bench\exp.ps1 awg -Waveform zxt4 -EpochSec 0.2 -Session $s
```

**单帧成像验证**　确认 `AWG_TX_DONE` 后，按第 6 节验包，再执行下列命令。`-EpochSec` 可省略。用 `rcs10` 时发波和评估选同一模型。需要同时检查 DSOZ592A 拍频时按第 8 节操作，或给 `capture wait` 加 `-WithUxr`。

```powershell
.\bench\exp.ps1 capture start -DtSec 0.0012 -MaxCpiFrames 10 -NoRvError -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $s
.\bench\exp.ps1 capture wait -AutoStop -Session $s
.\bench\exp.ps1 awg -Stop -Session $s
.\bench\exp.ps1 eval-single -Waveform zxt4 -BinIndex last -Session $s
```

**零历元备选脚本**　仅需 `t_k = 0` 时，也可单独运行服务器上已验证的 `M:\FPGAProj\lms\upload_zxt4_f0.m`。

```powershell
& $MATLAB -batch "run('M:\FPGAProj\lms\upload_zxt4_f0.m')"
```

> **上传耗时与防断连提示**：
> - 脚本启动后会先在内存执行一遍 64 GSa/s 全长 `exactScan` 峰值扫描（静默计算 **1–3 分钟**、屏幕无输出属正常现象），随后开始打印 `F0 upload chunk 1/130 ... 130/130`，看到 **`AWG_ZXT4_F0_PASS`** 即完成；
> - 如需防止误关 SSH 打断上传，可用 `Start-Process` 后台运行，或用 `& $PY "M:\FPGAProj\lms\query_awg.py"` 随时确认 AWG 状态（成功标志：`:INST:DACM? = MARK`、`:TRAC1:CAT? = 1,2124800000`、`:VOLT1/3/4? = 0.5/0.8/1.0`、`:OUTP1/3/4? = 1/1/1`、`:INIT:CONT? = 1`）。

**底层 MATLAB 参考**　使用 `RV_ISAR_Path` 自定义上传时，将下例的 `hilCfg.tx.frameEpochsSec = 0.0` 改为本批单个 RV 起始历元 `t_k`（秒），保持连续播放。示例写入 `CH3/CH4 = frame_sync`，电平为 `amplitudeVpp=[0.5 0.8 1.0]`、`offsetV=[0 0.4 0.5]`。

```powershell
& $MATLAB -batch @"
rvRoot = getenv('RV_ROOT');
run(fullfile(rvRoot, 'startup_project.m'));
sim = rv_isar_default_config();
hilCfg = hil_default_config();
hilCfg.simCfg.targets = sim.targets;
hilCfg.simCfg.scatterer = sim.scatterer;
hilCfg.simCfg.isar.bodyRotationMode = 'coneSpin';
hilCfg.tx.waveformType = 'composite_rf';
hilCfg.tx.frameEpochsSec = 0.0;
hilCfg.awg.ipAddress = '192.168.1.3';
hilCfg.awg.markerMode = 'ch3_ch4';
hilCfg.awg.ch3MarkerType = 'frame_sync';
hilCfg.awg.ch4MarkerType = 'frame_sync';
hilCfg.awg.amplitudeVpp = [0.5 0.8 1.0];
hilCfg.awg.offsetV = [0 0.4 0.5];
hilCfg.awg.useMock = false;
hilCfg.awg.timeoutSec = 240;
scene = rv_isar_build_scene(hilCfg.simCfg);
stream = hil_stream_composite_rf(scene, hilCfg, struct('priorMotion', []));
conn = hil_awg_connect(hilCfg);
guard = onCleanup(conn.close);
conn.writeLine('*CLS'); conn.writeLine(':ABOR'); conn.writeLine(':INIT:CONT ON');
info = hil_awg_stream_upload(conn, stream, hilCfg);
if str2double(conn.query(':INIT:CONT?')) == 0
    conn.writeLine(':ABOR'); conn.writeLine(':INIT:CONT ON'); conn.writeLine(':INIT:IMM');
end
fprintf('AWG_ZXT4_PASS samples=%d elapsed=%.1fs ERR=%s\n', info.totalSamples, info.elapsedSec, conn.query(':SYST:ERR?'));
"@
```

### 5.2 单帧 10 目标 FEKO RCS 查表回波（含锥尖偏移初始进动相位）

部署 P1-2 后，单帧沿用第 5.1 节的 `hil_stream_composite_rf.m`，多帧直接沿用第 5.3 节的 `hil_run_multiframe_batch_tx.m`。两者均通过 `hil_stream_isar_rf.m` 在 64 GSa/s 下渲染 FEKO RCS 稀疏回波，并相干累加跨块尾迹。保留原示例的 AWG 电平和帧同步设置，在复制 `sim.scatterer` 后、构造场景或调用分批脚本前加入以下两行。

```matlab
hilCfg.simCfg.scatterer.modelTypes = 'rcs_cone';
hilCfg.simCfg.scatterer.overrides.initialAttitudeYprRad = [-3*pi/4, pi/2, 0];
```

服务器仍保留实验批 A 实测使用的独立单帧脚本。该脚本使用公共库 `docs/rcs_data/RCS_data.xlsx` 与 `radar.rcs_freq_to_rf_taps`，均衡 RV / ISAR 幅度并写入 AWG Segment 1 及 CH3/CH4 触发。复现该历史单帧可执行：

```powershell
& $MATLAB -batch "run('M:\FPGAProj\lms\upload_rcs10_awg.m')"
```

### 5.3 多帧分批外推 / 微动识别序列（生成 `epoch_schedule.json`）

> **路径 B · 计划单播**　`-UseSchedule` 按计划外推，不会在换批时重锁 `.1`。模式 A 下保留中继、长时间停 AWG 换批，`.1` 恢复触发后不能自动重新对齐。实板推荐第 10 节每批独立循环、停采重锁。若要稀疏单次触发，须按第 0.2 节同步改配 `.1` 和 CH3（`isar_frame_sync`）。

沿用第 1.2 节创建的 `$env:SESSION`。将同一个目录以工作区变量 `sessionDir` 传给分批脚本，计划会写入其根目录的 `epoch_schedule.json`，第 7 节的接收器和正式中继也写入此处。多帧 FEKO RCS 使用第 5.2 节的两行模型设置即可。

如需采集 **≥ 9 个不同物理历元**用于第 10 节（例如 11 帧、步长 `0.1 s`），先以 `scheduleOnly = true` 生成计划。启动第 7 节的两路接收后，将其改为 `false`，保持同一计划并按 `batchIndex = 1..11` 逐批上传。

`allFrameEpochsSec` 与分批 `-Epochs` 均从 RV 段起点计时。`epoch_schedule.json` 保存 `epochs`、`isar_delay_s = 0.0012` 和 `rv_ref_offset_s = 0`，不存逐帧 `dt_sec`。中继按 `dt_k = epochs[k+1] - epochs[k] + isar_delay_s - rv_ref_offset_s` 自动计算，写入 `frame_manifest.jsonl`。本例步长 `0.1 s` 对应 `0.1012 s`，默认 `"0:0.2:2.0"` 对应 `0.2012 s`。

```powershell
& $MATLAB -batch @"
rvRoot = getenv('RV_ROOT');
sessionDir = getenv('SESSION');
assert(isfolder(sessionDir), 'Set SESSION to the directory created in section 1.2');
run(fullfile(rvRoot, 'startup_project.m'));
sim = rv_isar_default_config();
hilCfg = hil_default_config();
hilCfg.simCfg.targets = sim.targets;
hilCfg.simCfg.scatterer = sim.scatterer;
hilCfg.simCfg.isar.bodyRotationMode = 'coneSpin';
hilCfg.tx.waveformType = 'composite_rf';
hilCfg.awg.ipAddress = '192.168.1.3';
hilCfg.awg.markerMode = 'ch3_ch4';
hilCfg.awg.ch3MarkerType = 'frame_sync';
hilCfg.awg.ch4MarkerType = 'frame_sync';
hilCfg.awg.amplitudeVpp = [0.5 0.8 1.0];
hilCfg.awg.offsetV = [0 0.4 0.5];
hilCfg.awg.useMock = false;
batchMode = 'multi_batch';
allFrameEpochsSec = (0:10) * 0.1;   % 11 个物理历元（满足 >= 9 帧识别要求）
framesPerBatch = 1;                 % 阶段 1 的 ARB 示例按每批 1 帧执行
batchIndex = 1;                     % 采集完第 1 批后依次改 2, 3, ..., 11
scheduleOnly = true;                % 计划审查后改为 false 上传所选批
autoContinue = true;
run(fullfile(rvRoot, 'code', 'hil_run_multiframe_batch_tx.m'));
"@
```

---

### 5.4 阶段 2 · 16G MARK 重叠循环分批

配置与验包完成后，每批新建独立会话。下面示例使用 `rcs10`，四散射点模型将各批统一改为 `-TargetModel zxt4`。`$k` 是从 1 起的批号。先做第 1 批，按第 10 节完成采集、停采和停播，再设下一批号并重新执行。记录各批 `$bk` 路径为 `$b1`、`$b2` 等。

```powershell
$k = 1
$bk = (.\bench\exp.ps1 init -Mode A -Tag "md$k") -replace '^SESSION=', ''
Set-Variable -Name "b$k" -Value $bk
.\bench\exp.ps1 awg -Waveform multiframe -TargetModel rcs10 -Epochs "0:0.2:2.0" -CyclicSequence -FramesPerBatch 3 -OverlapFrames 1 -BatchIndex $k -Session $bk
```

| 方案 | 计划分批（RV 起始历元，s） | 上传和采集参数 |
|---|---|---|
| 3 帧，5 批 | [0, 0.2, 0.4]、[0.4, 0.6, 0.8]、[0.8, 1, 1.2]、[1.2, 1.4, 1.6]、[1.6, 1.8, 2] | 默认预算 8,000,000,000 点，采 `-MaxCpiFrames 10` |
| 4 帧，4 批 | [0, 0.2, 0.4, 0.6]、[0.6, 0.8, 1, 1.2]、[1.2, 1.4, 1.6, 1.8]、[1.6, 1.8, 2] | 确认可用容量后显式传 `-FramesPerBatch 4 -MaxBatchSamples 8589934592`，采 `-MaxCpiFrames 12` |

3 帧共 6,374,400,000 点，4 帧共 8,499,200,000 点。`-CyclicSequence` 默认 `-PlaybackMode sequence`，可加 `-PlaybackMode arb` 回退为单段循环。加 `-ScheduleOnly` 可只生成计划，正式上传去掉该开关。每批保存 `awg_cyclic_batch.json`，用 `batchEpochsSec` 和 `cycleLength` 核对实际内容。末批不足三帧时向前补齐到三帧，因此实际重叠可多于一帧。

## 第 6 节：网络与链路连通性干跑自检

用参数化脚本验包时，去掉第 4 节 `dryrun` 示例末尾的 `-DryRun` 即可实际收包。验包保持 `--dt-sec 0`，不补帧内偏置。正式采集沿用同一组校准参数，按第 7 节另设外推时间。若第 5.3 节的多帧数据按批独立采集，逐批保留会话目录和实际历元，采完按第 10 节用 `eval-md -Sessions` 联合评估。

AWG 连续输出触发后，中继仍通过 RV 接收 socket 从 `.3` 收取 3 帧。发送侧的 `--dry-run` 仅离线验证报文解析、范围与并发检查、命令打包及日志记录。即使同时传 `--lo-sync-status`，中继也不会创建 LO UDP socket 或调用 `sync_status()`，不会向 `.1`、`.2` 发包。

```powershell
# 1) 确认 12000 / 12001 / 12002 未被残留进程占用
netstat -ano -p UDP | Select-String ":12000|:12001|:12002"

# 2) 中继接收 .3 的 3 帧 RV，每次干跑使用独立日志子目录
$LO_MODE = if ($HRRP_MODE -eq "A") { "step2x10" } else { "burst" }
$smokeDir = Join-Path $env:SESSION ("net_smoke_{0:yyyyMMdd_HHmmssfff}" -f (Get-Date))

& $PY "$env:FPGA_ROOT\repo\script\rv_hrrp_host_relay.py" `
    --rv-bind 192.168.10.100 --rv-port 12002 --rv-peer 192.168.10.3 --rv-board 3 `
    --hrrp-host 192.168.10.2 --hrrp-port 5000 --hrrp-board 2 `
    --lo-host 192.168.10.1 --lo-port 5000 --lo-board 1 --lo-mode $LO_MODE `
    --lo-bind 192.168.10.100 --lo-local-port 12000 `
    --lo-relock-first --dt-sec 0 --max-frames 3 --dry-run --output $smokeDir
```

**干跑验收**：输出含 `frames=3 invalid=0`、`hrrp_sent=0 lo_sent=0 lo_errors=0`。实机校验 `.1` 的 STATUS / ACK 请使用第 7 节联调命令，去掉 `--dry-run` 并传 `--lo-sync-status --lo-ack-timeout-ms 200`。

> **若干跑一直停在 `READY RV ('192.168.10.100', 12002)` 无输出**：先在另一终端用 `count_board_arm.tcl -device "*/47DRCOUNT001A/xczu47dr*" -samples 240000 -run_enable 1 -soft_trig` 发一次软触发；若随后连续恢复 30 Hz 收包则说明 `.3` 已进入外部触发稳态，否则排查 `AWG CH4` 功分器连线及 `以太网 5` 防火墙配置。

---

## 第 7 节：启动网口通信、参数下发与 HRRP-UDP 矩阵采集

> **顺序说明**：第 6 节为 `--dry-run` 干跑模式，不会向 `.1` 或 `.2` 下发参数。**必须先执行本节正式闭环中继**，`.1` 机箱收到目标时延表开始输出 LFM 本振后，示波器 CH1 才会出现 20 / 45 MHz 去斜拍频信号，随后再执行第 8 节示波器采集。

窗口 1 沿用第 1.2 节打印的 `$env:SESSION`。窗口 2 在完成工具和仓库路径初始化后，粘贴同一个绝对路径。按第 5.3 节分批时两个窗口都应能看到本轮生成的 `epoch_schedule.json`。中继发现已有 `rv_frames.jsonl`、`rv_frames.csv`、`frame_manifest.jsonl` 或 `lo_delays_us.csv` 任一日志就会拒绝启动。另开一轮实验时，按第 1.2 节创建新目录。仅路径 B 需为该轮生成计划。`session_live_fixg5` 是实验批 B 的历史归档。

### 可选 · 桌面实时刷新 ISAR 窗口

以下单帧观摩命令同时启动接收器与中继，**与下方双窗口方案任选其一**。在 RV 工程根目录新建模式 A 会话 `$s`，沿用第 4 节的自测校准文件，将 `zxt4` 的 RV 测距结果外推 1.2 ms。后续步骤若使用 `$env:SESSION`，请将其设为本次 `$s` 的路径。

**必须在服务器远程桌面内直接打开的 PowerShell 窗口中运行 `-ShowGui`。不要在 VS Code Remote-SSH 终端里启动，Windows Session 0 隔离会使 GUI 窗口不可见。不加 `-NoSaveBin` 时，viewer 默认保存 BIN，约按 78 MB/s（4.7 GB/min）持续写盘，容易占满存储。**

新窗口若默认采用 `Restricted` 策略，会拦截 `.ps1` 脚本。第 1 步仅放行当前进程。**分步执行，观摩及示波器采集结束后再执行第 4 步。**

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

上例不保存 `cpi_*.bin`。如需第 9 节离线评估，去掉 `-NoSaveBin` 并将 `-MaxCpiFrames` 设为所需帧数（如 `20`）。第 4 节列出的四种 `run-preset` 也支持 `-ShowGui`，均保留 BIN。`-ShowGui` 仅限 viewer，不能与 `-Receiver udp` 或 `-NoIsarRender` 同用。SSH 保留默认 `--no-gui`，仍会成像，可加 `-SavePng` 存图。

### 窗口 1：启动 HRRP 10GbE 无头接收与落盘（端口 `12001`）

```powershell
# 在首个窗口核对本轮路径，供窗口 2 粘贴
Write-Output "SESSION=$env:SESSION"

# SSH 下使用 --no-gui（可选加 --save-png 同步导出成像预览图，或 --max-frames N 采满自动退出）
& $PY "$env:FPGA_ROOT\repo\script\hrrp_realtime_isar_viewer.py" `
    --bind 192.168.10.100 --port 12001 --peer 192.168.10.2 --board 2 `
    --no-gui --output "$env:SESSION"

# （或使用精简无头接收器：
# & $PY "$env:FPGA_ROOT\repo\script\hrrp_udp_receive.py" --bind 192.168.10.100 --port 12001 --peer 192.168.10.2 --board 2 --output "$env:SESSION"）
```

### 窗口 2：启动 RV → HRRP + LO 参数外推转发中继（收 `12002` / 控 `.1` `12000`）

> **关键参数防踩坑**：
> 1. **新开窗口显式写明 `--lo-mode step2x10`（模式 A）或 `--lo-mode burst`（模式 B）**，不要依赖旧窗口未继承的 `$HRRP_MODE` 变量；
> 2. **连续重播单帧**（如 `upload_zxt4_f0.m` / `upload_rcs10_awg.m`）时，手工用 `--dt-sec 0.0012` 将 `t=0` 的 RV 前推到 `t=1.2 ms` 的 ISAR 首脉冲。仅做零外推基线或纯链路联测时用 `--dt-sec 0`。切勿按播放周期填 `0.0332`，场景历元未推进。
> 3. 两个脚本正常运行时屏幕会**静默停在 `READY ...`**（不会逐帧刷屏），可通过检查 `$env:SESSION\cpi_*.bin` 文件数量确认实时落盘。

```powershell
$env:SESSION = Read-Host '粘贴窗口 1 打印的 SESSION 绝对路径（仅路径）'
if (-not (Test-Path -LiteralPath $env:SESSION -PathType Container)) { throw '会话目录不存在' }

# 模式 A（新版移动本振 PUSH_MOTION 15 + 固定 G5）：--lo-mode step2x10
# 模式 B（旧版固定本振 PUSH_BURST 12 + 移窗 G5）：改为 --lo-mode burst
& $PY "$env:FPGA_ROOT\repo\script\rv_hrrp_host_relay.py" `
    --rv-bind 192.168.10.100 --rv-port 12002 --rv-peer 192.168.10.3 --rv-board 3 `
    --hrrp-host 192.168.10.2 --hrrp-port 5000 --hrrp-board 2 `
    --lo-host 192.168.10.1 --lo-port 5000 --lo-board 1 `
    --lo-mode step2x10 --lo-pri-sec 0.001 `
    --lo-bind 192.168.10.100 --lo-local-port 12000 `
    --range-offset-m -90 --lo-offset-us -0.095 `
    --lo-sync-status --lo-relock-first --lo-ack-timeout-ms 200 `
    --dt-sec 0.0012 `
    --output "$env:SESSION"
```

- **多帧循环外推（路径 A）**　将上例改为 `--dt-sec 0.2012`（稀疏 `0.2 s`）或 `--dt-sec 0.0344`（连续 `0.0332 s`）。评估按第 10 节传真实步长。
- **多帧批处理外推（路径 B）**　将整项 `--dt-sec 0.0012` 替换为 `--epoch-schedule "$env:SESSION\epoch_schedule.json"`。中继自动计入 `1.2 ms`，两项互斥。
- **B12 锁相说明**：`--lo-relock-first` 在收到第 1 帧有效 RV 后自动执行 **`STOP(2) → CLEAR(3) → PUSH_MOTION(15) [或 PUSH_BURST(12)] → ARM(4)`**（每步验 ACK），确保 1.2 ms 静默窗严格对齐帧头，彻底避免末尾脉冲缺失；后续帧仅发 `PUSH_MOTION(15)` / `PUSH_BURST(12)`。
- **采够帧数后**：可在窗口 1 先按 `Ctrl+C` 停止 HRRP 接收，**保持窗口 2 中继继续运行**，随后在窗口 1 直接执行下面的 ILA 时延抓取与第 8 节示波器采集。

### （可选）抓取板内 ILA 阶段时延验证预算

```powershell
# 在窗口 1 沿用第 2.3 节所选模式。切换到模式 B 时，ILA 必须同步换用 dly_d3 的 LTX
switch ($HRRP_MODE) {
    'A' { $LTX_HRRP = "$env:FPGA_ROOT\exports\fixg5_d2\myrftest_dual_trig_delay_fixed_g5.ltx" }
    'B' { $LTX_HRRP = "$env:FPGA_ROOT\exports\dly_d3\myrftest_dual_trig_delay.ltx" }
    default { throw '请按第 2.3 节的实板镜像设置 HRRP_MODE 为 A 或 B' }
}

& $VIVADO -mode batch -nolog -nojournal `
    -source "$env:FPGA_ROOT\repo\script\hrrp_ila_export.tcl" `
    -tclargs "$env:SESSION\ila_perf.csv" -device "*/47DRHRRP0002A/xczu47dr*" -immediate -ltx $LTX_HRRP

& $PY "$env:FPGA_ROOT\repo\script\hrrp_stage_timing.py" "$env:SESSION\ila_perf.csv" --out "$env:SESSION\ila_timing.csv"
```

实测参考（`fixg5_d2` + 10 目标）：`trigger to DDR ready ≈ 32.01 ms`、`processing start to MAC complete ≈ 28.03 ms`（低于 `33.2 ms` 周期预算，余量约 `5.17 ms`）。

---

## 第 8 节：示波器采集两种回波数据并评估

在第 7 节中继闭环下发期间，用 DSOZ592A（`192.168.1.2`）以 200 MSa/s 依次采集 **CH1 的 `.2` ISAR 拍频**和 **CH2 的 `.3` RV 中频**。`AWG CH3-` 接背侧 **AUX**，触发设为 `NEG`、`0.4 V`。两路各留 0.1 ms 余量。

```powershell
& $MATLAB -batch @"
rvRoot     = getenv('RV_ROOT');
sessionDir = getenv('SESSION');
run(fullfile(rvRoot, 'startup_project.m'));

% 8.1 采集 CH1（.2 匹配滤波拍频，33.2 ms 全帧加 0.1 ms 余量，AUX 下降沿 0.4 V）
hilCfg = hil_default_config();
hilCfg.simCfg = rv_isar_default_config();
hilCfg.simCfg.isar.bodyRotationMode = 'coneSpin';
hilCfg.tx.waveformType              = 'composite_rf';
hilCfg.dso.ipAddress                = '192.168.1.2';
hilCfg.dso.channel                  = 1;
hilCfg.dso.sampleRateHz             = 200e6;
hilCfg.dso.captureDurationSec       = 33.3e-3;
hilCfg.dso.timebasePositionSec      = 0;
hilCfg.dso.triggerSource            = 'AUX';
hilCfg.dso.triggerSlope             = 'NEG';
hilCfg.dso.triggerLevelV            = 0.4;
enableSaveCapture = true;
uxrDir = fullfile(sessionDir, 'uxr');
if ~isfolder(uxrDir), mkdir(uxrDir); end
stem = fullfile(uxrDir, ['uxr_' char(datetime('now','Format','yyyyMMdd_HHmmss_SSS'))]);
captureSavePath = [stem '_ch1.mat'];
run(fullfile(rvRoot, 'code', 'hil_run_dso_rx.m'));

% 8.2 采集 CH2（.3 RV 中频，1.2 ms 加 0.1 ms 余量）
hilCfg.dso.channel            = 2;
hilCfg.dso.captureDurationSec = 1.3e-3;
captureSavePath = [stem '_ch2.mat'];
run(fullfile(rvRoot, 'code', 'hil_run_dso_rx.m'));

% 8.3 评估 CH1 拍频频谱（isar_only）
captureMatPath = [stem '_ch1.mat'];
hilCfg.dso.channel = 1;
captureStartsAtFrame = true;
useTimeOrigin = true;
rxChain        = 'isar_only';
doAssess       = true;
doPlot         = false;
enableSave     = true;
run(fullfile(rvRoot, 'code', 'hil_run_process_assess.m'));
fprintf('UXR_CAPTURE_AND_ASSESS_DONE\n');
"@
```

> **命令行采集**　在台架会话中用 `.\bench\exp.ps1 uxr -Channels CH1,CH2 -Assess -Process both -Session $s` 同时生成采集摘要和处理结果。旧版服务器脚本 `run_exp1_rcs10_capture.py` 使用历史接线，换机后不可直接套用。

**合格判据**：
- `CH1` 32 个 ISAR 脉冲完整无缺失（`32/32` 均有清晰主峰，SNR ≥ 25 dB）；
- 模式 A 下，32 个脉冲的偶/奇目标拍频锁定在 **20 MHz / 45 MHz**（整数 400 MHz tick 步进引起的残余线性漂移须落在 `.2` VIO `-rcmc_radius` 覆盖范围内）。

---

## 第 9 节：单帧 ISAR 成像与 MATLAB 理想参考评估

读取落盘的单帧 HRRP-慢时间矩阵（`32 × 1024 × N`），支持 **特显点法（`VARIANCE_UNIT`，适合四散射点二维分辨率评估）** 与 **真值加速度模型补偿（`MODEL_CA`，适合 RCS 锥尖 0 多普勒偏移评估）**，使用纯基础 MATLAB `fft2 / ifft2`（不依赖 Image Processing Toolbox）计算全部 10 个目标的去平移 2D NCC：

```powershell
& $MATLAB -batch @"
rvRoot   = getenv('RV_ROOT');
fpgaRoot = getenv('FPGA_ROOT');
sessDir  = getenv('SESSION');
run(fullfile(rvRoot, 'startup_project.m'));
addpath(fullfile(fpgaRoot, 'repo', 'script'));

% 9.1 选取会话中最新一帧完整 cpi_*.bin
bins = dir(fullfile(sessDir, 'cpi_*.bin'));
assert(~isempty(bins), 'No cpi_*.bin found in SESSION');
[iq, meta] = read_hrrp(fullfile(sessDir, bins(end).name));  % 32 x 1024 x N

% 9.2 生成同参数 MATLAB 理想参考（对齐 upload_zxt4_f0.m 的 coneSpin 参数）
simCfg = rv_isar_default_config();
simCfg.switches.runMode                       = 'isar';
simCfg.isar.bodyRotationMode                  = 'coneSpin';
simCfg.isar.Na                                = 32;
simCfg.isar.postprocess.loTrackingMode        = 'MOVING_QUANTIZED_400MHZ'; % 模式 B 改 'FIXED_FIRST_PULSE'
simCfg.isar.postprocess.cropWindowMode        = 'FIXED_FIRST_PULSE';       % 模式 B 改 'MOVING_VELOCITY'
simCfg.isar.postprocess.timeWindowMode        = 'MOVING_PULSE';
simCfg.isar.postprocess.rcmcSearchRadiusBins  = 250;                       % 与板端 VIO 一致
simCfg.isar.postprocess.phaseCompensationMode = 'VARIANCE_UNIT';           % 第 5.2 节 FEKO 实验切为 'MODEL_CA'
useModelCA = strcmpi(simCfg.isar.postprocess.phaseCompensationMode, 'MODEL_CA');
if useModelCA
    simCfg.scatterer.modelTypes = 'rcs_cone';
    simCfg.scatterer.overrides.initialAttitudeYprRad = [-3*pi/4, pi/2, 0];
end
scene = rv_isar_build_scene(simCfg);
if useModelCA
    scene.cfgISAR.priorAccelerationMps2 = scene.truth.a_radial;
end
refRes = rv_isar_run(scene);
isarScene = refRes.isar.scene;
p = isarScene.sharedParameters;

% 9.3 同后处理成像并计算全部目标的去平移 2D NCC（零工具箱依赖）
nT = min(size(iq, 3), numel(refRes.isar.post.image));
fprintf('Evaluating %s (%d targets):\n', bins(end).name, nT);
for k = 1:nT
    H = double(iq(:, :, k));
    if useModelCA
        % 同一注入场景的理想参考，按目标取逐脉冲 RCMC 位移与 G5 中心
        shifts = refRes.isar.post.rangeMigrationBins(k, :).';
        centers = refRes.isar.post.cropCenterBins(k, :).';
        ref = isarpath_prior_phase(isarScene.cfg, isarScene.priors(k), ...
            isarScene.pulseTimeSec, p, shifts, 'MODEL_CA', centers);
        H_comp = isarpath_phase_compensate(H, p, ref);
    else
        H_comp = isarpath_phase_compensate(H, p);
    end
    img_fpga = abs(isarpath_azimuth_fft(H_comp, p));
    img_ref  = abs(refRes.isar.post.image{k});
    A = img_ref  - mean(img_ref(:));
    B = img_fpga - mean(img_fpga(:));
    xc = real(ifft2(fft2(A) .* conj(fft2(B)))) / (norm(A(:)) * norm(B(:)));
    [ncc, idx] = max(xc(:));
    [rShift, cShift] = ind2sub(size(xc), idx);
    fprintf('  Target %2d: 2D NCC = %.4f (shift=[%d, %d])\n', k-1, ncc, rShift-1, cShift-1);
end
"@
```

单帧真值示例假设注入历元、姿态和目标槽序与仿真一致，使用理想参考的本振起点、G5 中心和 RCMC 位移。如有本帧实际记录，应使用对应槽的实测值生成 `ref`。第 10 节给出按清单自动恢复本振起点的多帧入口。

> **偏心校准提示**：若输出中距离向 `cShift` 整体偏离 0 超过 `150 bin`（每 `164 bin ≈ 1 MHz ≈ 0.0167 µs`），按对应量微调第 7 节中继的 `--lo-offset-us` 即可把所有目标拉回 1024-bin 截窗中心，进一步提高远距目标相关度。

---

## 第 10 节：多帧采集 → 距速拟合加速度 → 锥尖轨迹提取 → 微动识别

### 10.1 阶段 2 · 逐批采集和自动合并

按第 5.4 节上传，每批确认 `AWG_TX_DONE` 后运行以下命令。`-CyclicPlayback` 设置中继外推，保留默认 BIN 落盘。`-NoRvError` 关闭对固定初始真值的误差提示。四帧方案改为 `-MaxCpiFrames 12`。

```powershell
.\bench\exp.ps1 capture start -CyclicPlayback -EpochStepSec 0.2 -CompensateRvDelay -MaxCpiFrames 10 -NoRvError -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $bk
.\bench\exp.ps1 capture wait -AutoStop -Session $bk
.\bench\exp.ps1 awg -Stop -Session $bk
```

换批前确认中继、AWG 和 B12 均已停止。`capture stop -Service awg` 只管理上传进程。若等待期间报告 LO 错误，仍要停播，核对清单和已保存 CPI，必要时另建会话重采。各批保留 `awg_cyclic_batch.json`、`cpi_*.bin`、`rv_frames.csv`、`frame_manifest.jsonl` 和可选的 `hrrp_frames.jsonl`。

全部采完后执行一次，四帧方案只列前四个会话。无需单独给每批指定 `-CyclicMode`、历元或周期长度。

```powershell
.\bench\exp.ps1 eval-md -Sessions "$b1,$b2,$b3,$b4,$b5" -BatchFrameSelection cyclic
```

- **批内**　按实际 K 和物理步长调用 `md_zt_unwrap_cyclic_frames`。`-CyclicStrategy best_cycle` 默认选最佳周期，`merge_cycles` 允许跨周期择优。按目的帧号读取 LO，按同号 RV 恢复当前相位。剔除相位 1 的错配 HRRP、未完整写入的 CPI 和 LO 错误图像，保留入选周期内所有有效 RV。
- **批间**　分别在 HRRP 和 RV 流中按物理历元去重（容差 1 µs），优先无 LO 错误、目标较全的记录。四帧方案最后两批都能在 1.8 s 成像，只留一次。按时间排序并从 CPI 0 重编号，关闭二次解卷后交给 `md_zt_eval_measured_session`。
- **验收**　`eval_md_*.json` 中 `batchCyclicInfo` 记录 `rawCpis`、`selectedCpis`、`excludedCpis`、`loErrorCpis` 和去重后的 `retainedCpis`。查 `deduplicatedEpochsSec` 和 `mergedEpochsSec`，齐帧时应有 10 个成像历元（0.2 至 2.0 s）。`mergedRvEpochsSec` 应有 11 个 RV 时刻（0 至 2.0 s）。`mergedIsarEpochsSec` 和 `tip_trajectories_*.csv` 使用首脉冲时刻（0.2012 至 2.0012 s）。每个目标至少 9 个有效锥尖峰才识别 H0–H3，结果见 `eval_md_*.csv` 的 `selectedMode`。

缺少批次 JSON 时按批号顺序提供会话，传 `-ExpectedCycleLength 3 -CyclicEpochStepSec 0.2`，也可用 `-EpochStepSec 0.2`。默认重叠 1 帧，可改 `-OverlapFrames`。仅凭步长会从零等间隔铺满各批。四帧短尾例需传 `-ExpectedCycleLength 4 -Epochs "0:0.2:2.0" -EpochStepSec 0.2`，此处 `-Epochs` 为完整 RV 计划。

### 10.2 单会话循环源和计划单播

**路径 A**　外部源单会话循环回放用 `eval-md -CyclicMode force`，用 `-CyclicEpochStepSec` 指定真实物理步长以重建时间。`auto` 未检出回卷且没有计划和显式历元时，会从 `frame_manifest.jsonl` 按 `dt_sec - 0.0012` 反推步长。若采集未补偏置，`0.2 s` 会被还原成 `0.1988 s`。

**路径 B**　`eval-md` 默认按计划与清单匹配 CPI，RV 时刻为 `epochs`，ISAR 首脉冲时刻为 `epochs + 0.0012`，无需再加。显式覆盖时，`eval-md -Epochs` 要按 CPI 升序给出 ISAR 首脉冲绝对时刻，例如对应 RV 历元 `0.2 s` 的 CPI 填 `0.2012 s`。

当第 5.3 节与第 7 节在同一 `$env:SESSION` 目录下采齐 **≥ 9 个有效物理历元**的 `cpi_*.bin` 及配套的 `rv_frames.csv`、`frame_manifest.jsonl`、`epoch_schedule.json` 后，可用已部署 P1-3 的 `MD_ZT` 评估。使用 viewer 采集时一并保留 `hrrp_frames.jsonl`。先运行 `MD_ZT/startup_project.m`，它同时加入 `MD_ZT/config`（含 `md_zt_default_config.m`）、共享 RV 函数和公共库。

```powershell
& $MATLAB -batch @"
mdRoot     = getenv('MD_ROOT');
sessionDir = getenv('SESSION');
run(fullfile(mdRoot, 'startup_project.m'));

options = struct();
options.rcmcSearchRadiusBins = 250;          % 实板 VIO 半径，仅作记录
options.includeVarianceImage = true;
options.tipGateSearchBoundsM = [-0.85, -0.36]; % 示例：锥尖位于先验中心的近距侧，单位 m
options.tipGateRangeOffsetM = 0;               % 标定偏心加到两端，正值向远距平移

% 完整闭环：
%  1. 跨帧关联 cpi_*.bin / hrrp_frames.jsonl / rv_frames.csv / epoch_schedule.json（兼容目标换槽）
%  2. 根据多帧 (t, R, V) 距离二次拟合与速度斜率拟合估计加速度 aHat
%  3. 默认 AUTO 按当帧有效 step2x10 槽恢复本振，以 aHat 做 MODEL_CA 补偿与方位 FFT
%  4. 逐帧提取锥尖多普勒轨迹 tracksHz 与距离门 gateCenterBins
%  5. 有效帧数 >= 9 时自动调用 md_identify_tip_mode_batch 输出微动模式 (H0/H1/H2/H3) 与参数
res = md_zt_eval_measured_session(sessionDir, options);
disp(res.summaryTable);
save(fullfile(sessionDir, 'md_zt_eval_result.mat'), 'res');

t0 = res.perTarget(1);
disp(t0.frameMetadata(:, {'cpi','descriptorSlot','loSource','loTrackingMode','cropWindowMode','tipGateHit'}));
fig = figure('Visible', 'off', 'Position', [100 100 900 600]);
subplot(2,1,1); plot(t0.tFrames, t0.tracksHz, '-o', 'LineWidth', 1.5); grid on;
xlabel('Slow Time (s)'); ylabel('Cone-Tip Doppler (Hz)');
title(sprintf('Target %d: Mode=%s, aHat=%.2f m/s^2, fp=%.2f Hz', ...
    t0.targetIndex, res.summaryTable.selectedMode(1), t0.aHat, res.summaryTable.fpHz(1)));
subplot(2,1,2); plot(t0.fitRecord.epochSec, t0.fitRecord.rangeM, 's-', 'LineWidth', 1.5); grid on;
xlabel('Epoch (s)'); ylabel('Measured Range (m)');
exportgraphics(fig, fullfile(sessionDir, 'target0_tip_track_and_accel.png'), 'Resolution', 200);
fprintf('MD_ZT_SESSION_EVAL_DONE\n');
"@
```

模式 A 下，评估函数按 `hrrp_frame_id` 匹配 `frame_manifest.jsonl`，再取目标在**当帧**的描述符槽。对有效的 `lo_init_ticks_10` / `lo_step_ticks_10`，它自动按 400 MHz 展开 32×1 的 `loStartSecPerPulse`（秒），启用 `MOVING_QUANTIZED_400MHZ` 本振与 `FIXED_FIRST_PULSE` 截窗，并将该向量传入先验相位计算。可在上例的逐帧表中核对 `loSource = manifest_step2x10`。旧 `burst` 清单、停放槽或缺少有效步进表时沿用标量起点。

`tipGateSearchBoundsM` 的两端相对于先验中心，按本次标定的锥尖位置选取。限定距离门后，锥尖搜索和谱积分都在门内进行，可排除门外的强锥底。用 `tipGateHit` 核对逐帧命中情况，门内无有效能量的帧以 `NaN` 记录。

### 10.3 换批重锁、K = 1 逐历元循环与轨迹导出

**模式 A 换批必须重锁 `.1`。** `setMotionCycle(1.2, 32)` 只在 `ARM` 后的首次 B12 上升沿启动，随后按 `33.2 ms` 自由循环。后续 B12 只参与切表，不重置周期相位。中继的 `--lo-relock-first` 仅在进程启动后收到首帧有效 RV 时执行一次 `STOP → CLEAR → PUSH_MOTION → ARM`。若保留中继、停 AWG 重烧，恢复触发时 `.1` 会失步。循环播时手动停机，`.2` FIFO 留下的也可能是批内任意帧的参数，不能当作末帧。

**推荐每批独立循环、停采重锁。** 每批新建会话并重新 `capture start`，由新中继自动重锁 `.1`。采满后先 `capture stop` 停中继，再停 AWG 重烧下一批。批内 RV 驱动后续 ISAR，跨批无需保留运动参数。

- **K = 1（阶段 1 单帧 ARB 回放）**　按第 5.1 节用 `.\bench\exp.ps1 awg -Waveform zxt4 -EpochSec <t_k> -Session $s` 逐批烧录并循环播放单帧。将 `<t_k>` 依次换为 `0:0.2:2.0 s` 中的单个数值（默认 `0`，也支持 `rcs10`）。每批用 `capture start -DtSec 0.0012 -MaxCpiFrames 10 -CalibrationJson .\bench\profiles\selftest_calibration.json -Session $s`，其中 `$s` 为本批会话目录。首帧 `RV(t_k)` 驱动后续稳态 `ISAR(t_k + 0.0012)`。不用 `-CyclicPlayback` 或 `-UseSchedule`。`t_k > 0` 时可加 `-NoRvError`，避免按 `t = 0` 真值误报距速偏差。采齐后按下方 `last` 示例联合评估。
- **K = 3 或 4**　按第 10.1 节直接合并原始会话，使用 `cyclic`。下方 `last` 和 `all` 示例仅适用于无循环错配的输入。

**普通合并（`last` / `all`）**　按物理历元顺序列出实际会话目录（绝对路径或 `-SessionRoot` 下短名）。第一行以 `e00` 至 `e20` 代指 11 个单帧会话，`last`（默认）每批取 CPI 最大的完整帧。第二行的 `all` 按批内 CPI 升序取全部完整帧，适用于已按历元排好且无重复、无错配的数据，示例将航迹关联门从 500 m 放宽到 800 m。


```powershell
.\bench\exp.ps1 eval-md -Sessions "e00,e02,e04,e06,e08,e10,e12,e14,e16,e18,e20" -BatchFrameSelection last -EpochStepSec 0.2
.\bench\exp.ps1 eval-md -Sessions "batch1,batch2,batch3" -BatchFrameSelection all -EpochStepSec 0.2 -TrackGateM 800
```

`-EpochStepSec` 填**相邻选中帧的真实物理间隔**，不加 `0.0012 s`。`bench_eval_md_zt.m` 从 0 起按该步长生成 ISAR 首脉冲相对时刻，按 `rv_time = isar_time - 0.0012` 还原 RV 时刻，与单帧采集的帧内偏置一致。非等间隔或需保留绝对起点时，用 `-Epochs` 给出与选中帧等长、严格递增的 ISAR 首脉冲绝对时刻。结果默认写到 `-SessionRoot` 下新建的 `eval_md_merged_<时间戳>\eval_md`，不改当前会话指针。可用 `-Session` 指定新的输出根目录。

有轨迹时，`tip_trajectories_*.csv` 按目标和帧记录 `targetIndex`、`epochSec`、`tipPeakHz`、`tipRangeBin` 和拟合状态。默认导出 `eval_md_*_fig*.png`，无评估图窗时绘制 `eval_md_*_tip_tracks.png`。`-NoPlots` 跳过 PNG，保留 CSV。可从汇总 JSON 的 `tipCsvPath` 和 `pngPaths` 定位。

> **重复播放同一 `t=0` 帧**不会产生新历元。手工采集用 `-DtSec 0.0012` 补偿帧内时差，仅零外推基线或纯链路联测用 `-DtSec 0`。离线测试关联时可模拟 ≤ 0.1 s 的间隔（如 `-EpochStepSec 0.0332`），或放宽 `-TrackGateM` 并核对有无串轨。轨迹可能近似直线，重复帧不能替代每目标至少 9 个有效微动历元。

---

## 第 11 节：全链路常见问题与排障速查

| 阶段 / 现象 | 排查要点与处理 |
| --- | --- |
| **SSH 报 `kex_exchange_identification: Connection closed`** | 本机 Mihomo/Clash TUN 拦截了服务器网段；排除 `183.173.108.0/22` 并用 `Find-NetRoute` 验证直出物理网卡。 |
| **SSH 报 `Connection timed out`** | 服务器 `WLAN` 处于 `Public` 配置导致防火墙丢包；在服务器管理员 PowerShell 执行 `Set-NetConnectionProfile -InterfaceAlias "WLAN" -NetworkCategory Private`。 |
| **SSH 下执行 `vivado` / `xsct` 报找不到命令或缺少 `zynqmp_utils.tcl`** | 服务器工具不在默认 SSH `PATH`；必须使用绝对路径 `M:\Xilinx\...\vivado.bat` / `xsct.bat` 并设置 `$env:XILINX_VITIS = "M:\Xilinx\Vitis\2020.2"`。 |
| **`.3` 或 `.2` 烧录完 VIO 报 `DDR` 超时或无 ADC 数据** | 未经 `launch_count_ps_init.tcl` 完整执行 `FSBL + PS_INIT_ELF`，或在第 3 节误传了 `-program` 冲掉刚跑完的 PS 初始化。重跑第 2.2 / 2.3 节并确认 `COM11` / `COM21` 串口就绪日志。 |
| **`.2` 配置 `-rcmc_radius 250` 报找不到 `probe_out11`** | 核对模式 A 的 BIT 与 LTX 是否同出 `fixg5_d2`，按第 3.2 节用 `-ltx $LTX_HRRP -status_only` 读回，再用同一份 LTX 配置半径。 |
| **`.1` 返回 `result=2 (BAD_LENGTH)`** | `step2x10` 必须发 Opcode `15`（`PUSH_MOTION`，92 B 载荷）；`burst` 发 Opcode `12`（1292 B）。核对服务器使用的是 `M:\FPGAProj\lms\47DR_ISAR_HRRP_UDP\repo\script\rv_hrrp_host_relay.py`（提交 `d0e5897` 及之后版本）。 |
| **`.1` `sync_status` 报 `config_valid=0` 或 `12000` 端口被占用** | SD 卡冷启动后未跑第 4 节 MATLAB 装表；或 MATLAB 跑完未执行 `clear board` 导致 `12000` 仍被占用。 |
| **示波器或 HRRP 末尾脉冲缺失（如 `p=22..31` 缺失）** | `.1` 提前 `ARM` 导致 1.2 ms 静默窗落入 32 ms 采集中段；确保开启 `--lo-relock-first`，在首帧 RV 到达时执行 `STOP → CLEAR → PUSH → ARM` 锁相。 |
| **`.2` 帧间隔变为 `66.4 ms`（隔帧丢弃）** | 核对 `.2` 烧录的是 `fixg5_d2` 或 `dly_d3`（旧 `dly_d2` 存在 `delay_us=1200` 提前拦截问题）。 |
| **`step2x10` 高速目标（如 `3468 m/s`）后半段脉冲未完全对齐** | 400 MHz 整数 tick 步进在 31 脉冲内累积漂移约 `189 bin`，用第 3.2 节将 `.2` 板 VIO `-rcmc_radius` 设为 `250`（最高 `1024`）即可完全吸收。 |
| **`.1` `prepare_chassis18` 报 `Unable to bind to LOCALHOST and LOCALPORT`** | 先查 `Get-NetAdapter -Name "以太网 5"` 与 `Get-NetIPAddress -IPAddress 192.168.10.100`：若 `QNA-UC10G1SF` 为 `Disconnected` 且 IP 为 `Tentative`，检查 10GbE 光模块/交换机连通后再重试；若已 `Up/Preferred`，再查 `netstat -ano -p UDP` 是否残留进程占用了 `12000`。 |
| **第 7 节左窗收不到 `cpi_*.bin`、右窗看似停在 `READY RV`** | 两个脚本正常运行时均静默落盘不刷屏。检查 `.2` VIO 状态：若在 `以太网 5` 未通前跑过第 3.2 节，`hrrp_board_arm.tcl` 可能在等 ARP 超时退出导致 `host_mode=0 / delay_us=0 / mode=stop` 且 `queue=4`，重跑第 3.2 节即可恢复。 |
| **示波器无触发、采错通道或报 `UXR SCPI 错误：0`** | 核对 `hilCfg.dso.ipAddress = '192.168.1.2'`，`AWG CH3-` 接背侧 `AUX`（`NEG`、`0.4 V`），CH1 接 `.2` 拍频，CH2 接 `.3` RV 中频或临时接衰减后的 `.1` 本振。确认服务器已部署支持纯数字 `:SYST:ERR?` 回包的 `hil_dso_capture.m`。 |
| **第 9 节报未定义函数 `normxcorr2`** | 服务器 MATLAB 未装 Image Processing Toolbox，按第 9 节改用纯基础 MATLAB `fft2 / ifft2` 2D NCC 即可。 |
| **`.3` 收不到有效目标或信噪比偏低** | 检查 `.3` DDMZM 偏压控制（`COM13` 运行 `ddmzm_bias_ctl.py start`）及 `.2` 手动偏压开关位置（切勿对 `COM23` 下发脚本命令）。 |
| **`md_zt_eval_measured_session` 返回 `INSUFFICIENT_FRAMES`** | 微动模式识别要求单目标至少 `9` 个有效历元帧，请检查 `allFrameEpochsSec` 数量与 `cpi_*.bin` 完整性。 |

## 第 12 节 双机箱宽带回放

100 µs、12–18 GHz 本振在 14.8 GHz 换路前的镜像排查和新版单根 LFM 实验见 [DAC0 辅助扫频与四相标定](LO_MIRROR_GUIDE.md)。`mirror` 只做文件编译、标定和验证，不改变本手册中的在用配置。

**短本振前置检查**　当前 AMD495 单根 LFM 驱动和同版 compileDac 对 4.5 µs 扫频返回 `MultiLFM:DacSlope`。后文是有匹配 DDS 支持时的设计条件。只修改脉宽或 Python 参数无法通过这项校验。无人机实测数据走 [Raw ADC 回放流程](RAW_ADC_REPLAY_GUIDE.md)，使用 100 µs 重建波形。

**适用条件**　回放源提供 6 µs / 10–18 GHz 回波，目标初距和径向速度已知。上位机直接给 `.1` 推本振时延表、给 `.2` 推距离和速度，免去 `.3` 测速测距及 UDP 12002 接收。跳过 `.3` 烧录、调偏和 RV 验包，也不要启动第 7 节窗口 2 的常规中继。`bench/exp.ps1` 的 A/B 预设仍对应原三机箱帧。

### 12.1 本振为什么取 4.5 µs

去斜要让两路扫频斜率相同，才能把同一距离的回波压到稳定拍频。回波扫过 8 GHz，`.1` 可用的 12–18 GHz 只覆盖其中的 6 GHz。

$$
K=\frac{8000\ \mathrm{MHz}}{6\ \mu\mathrm{s}}
 =\frac{6000\ \mathrm{MHz}}{4.5\ \mu\mathrm{s}}
 \approx 1333.33\ \mathrm{MHz}/\mu\mathrm{s}.
$$

- **起点**　回波到达后再过 `2 GHz / K = 1.5 µs` 才扫到 12 GHz。推荐拍频偏置 `+50 MHz`，本振提前 `50 MHz / K = 37.5 ns`。不计链路校准时，首脉冲本振起点为 `2R/c + 1.4625 µs`，例如 `R=10050 m` 时为 `68.4625 µs`。下文的波形配置已算入这两项，勿再用 `--lo-offset-us` 补 1.5 µs，也不要套用旧 RV 距偏。
- **截窗**　200 MS/s 下取 900 点，G4 补零做 4096 点 FFT，频率间隔 48.828125 kHz。+50 MHz 落在零基 bin 1024，G5 固定截取 512–1535 共 1024 点，可避开旧 +20 MHz 方案左侧跨过直流的问题。按 `c = 3×10⁸ m/s`，距离窗宽 `1024 × (200 MHz / 4096) × c / (2K) = 5.625 m`。名义距离分辨率由有效 6 GHz 决定，约 2.5 cm。

### 12.2 准备固件和触发

1. 按第 1.2 节初始化环境并新建 `$env:SESSION`。暂停 AWG 和 B12，保留第 0 节的共参考、电平与 `.2` 手动调偏。核对 10GbE、`.2` JTAG、COM21 及本机 UDP 12000、12001。
2. `.2` 冷启动用下方 `boot`，也可按第 2.3 节手工选择 `$HRRP_MODE = "6us_d1"` 烧录，二选一。`exports/6us_d1/` 提供 `myrftest_dual_6us.bit`、`myrftest_dual_6us.ltx`、`47DR_ISAR_HRRP_UDP.xsa`，`exports/6us_d1_init/` 提供 `ISAR_PL_UDP_init.elf` 和 `fsbl_a53.elf`。核对 XSCT 与 COM21 后禁止再次 `-program`。

   ```powershell
   Set-Location $env:RV_ROOT
   $s = $env:SESSION
   .\bench\exp.ps1 boot -Target hrrp -Image 6us_d1 -Session $s
   ```

3. `.1` 沿用 SD 卡 `BOOT.BIN`，**无需重编固件**。在第 4 节所用 MATLAB 驱动的 `compileChassis18` 波形配置中保留 12–18 GHz，仅把脉宽设为 4.5 µs（秒制 `4.5e-6`），重新编译并装载波形和标定表。核对 `configured=1`、`rfReady=1`、`rfFault=0`，退出 MATLAB 释放 12000。Python 的 `--waveform-profile` 只决定推表时序与占用检查，不会改写 DDS 波形。

**以 ISAR 首个 PRI 起点为 `.2` 的外触发时刻。** 没有 RV 前段时，CH4 不再提前 1200 µs 触发。`.1` 的 B12 时刻要和所选出波模式配对，先用示波器核对首尾脉冲。

| 回放方式 | `.1` 设置与推表 | 时序 |
|---|---|---|
| 低速单帧、无静默窗 | `board.setBurstMode(true)`，`--lo-mode burst` | CH3+ 和 CH4 都对齐 ISAR 起点。一次推表配一次触发，输出 32 个 PRI |
| 步进本振、保留原周期静默窗 | `board.setMotionCycle(1.2, 32)`，`--lo-mode step2x10` | B12 比 CH4 提前 1.2 ms，静默后进入 32 × 1 ms 的 ISAR 段。CH4 仍在 ISAR 起点触发 |

### 12.3 零延迟初始化 HRRP

保持触发暂停，确认 `.2` 已烧录 `6us_d1`。在 RV 工程根目录将 `$s` 设为 `$env:SESSION` 后执行下行。该镜像默认延时 0 µs、16 槽统一偏频 50000 kHz、半径 80 bin（离线低速用例）。这里显式写入三路缩放并清零。

```powershell
.\bench\exp.ps1 arm -Target hrrp -Image 6us_d1 -DelayUs 0 -BiasKhz 50000 -RcmcRadius 80 -RangeFftScale 0x0AAA -RcmcFftScale 0x000 -RcmcIfftScale 0x2AA -ClearOverflow -Session $s
```

**手工 Vivado 等效命令**　仅在未执行上面的 `arm` 时使用，沿用第 2.3 节的变量。直接调用 Tcl 需显式传 `-bias_khz 50000`，否则沿用 20/45 MHz 交替值。

```powershell
if ($HRRP_MODE -ne '6us_d1') { throw '先核对第 2.3 节所选镜像' }
& $VIVADO -mode batch -nolog -nojournal -source "$env:FPGA_ROOT\repo\script\hrrp_board_arm.tcl" `
    -tclargs -device "*/47DRHRRP0002A/xczu47dr*" -ltx $LTX_HRRP `
    -local_mac 02:00:00:00:00:02 -local_ip 192.168.10.2 -peer_ip 192.168.10.100 `
    -local_port 5000 -peer_port 12001 -board_id 2 -host_params 1 -mode continuous `
    -delay_us 0 -bias_khz 50000 -rcmc_radius 80 `
    -range_fft_scale 0x0aaa -rcmc_fft_scale 0x000 -rcmc_ifft_scale 0x2aa -clear_overflow
```

应读到 `ready=3`、`link=1`、`configured=1`、`ARP_peer_ready=1`、`host_mode=1`、`delay_us=0 enabled=0`。这里的 `enabled` 仅表示延迟门，零延迟时为 0，采集模式仍为 `continuous`。核对 `effective_radius=80` 和三路缩放回读。

### 12.4 上位机直推与采集

先在同一窗口用 `--dry-run` 核对打包。下面按**低速单帧**操作，真值文件应与回放源一致，如 `{"targets":[{"R0_m":10050,"v_radial_mps":10}]}`。距离单位 m，径向速度单位 m/s，正值表示远离。只做报文预演也可用 `--push-rv default10`，该组速度为 3468 m/s，与低速仿真场景不同。

```powershell
$relay = "$env:FPGA_ROOT\repo\script\rv_hrrp_host_relay.py"
$truth = Read-Host '与回放一致的目标 JSON 绝对路径'
$pushArgs = @('--push-rv',$truth,'--push-to','both','--waveform-profile','6us_8ghz_lo4p5us',
              '--lo-mode','burst','--lo-bind','192.168.10.100','--lo-local-port','12000',
              '--lo-sync-status','--lo-relock-first','--push-frames','1','--push-period-ms','0')
& $PY $relay @pushArgs --dry-run --output "$env:SESSION\plan"
Get-Content -Raw -Encoding UTF8 "$env:SESSION\plan\rv_push_summary.json" | ConvertFrom-Json
```

`--dry-run` 不打开套接字，会写摘要。核对 `dry_run=true`、`lo_bias_khz`、`lo_delays_us`、`lo_ticks_per_pulse`、`hrrp_targets_q5` 和 `hrrp_frame_ids`。若换步进本振，同步改用表中的 `step2x10` 并核对 32 个 PRI 的时延。400 MHz 整数步进与逐脉冲独立取整可能有累积差，高速目标须检查末脉冲是否仍在窗内。

| 参数 | 实推行为 |
|---|---|
| `--push-to both`（默认） | 向 `.1:5000`（板 1）推一张表，收到 ACK 后才向 `.2:5000`（板 2）发参数。含 LO 最多 10 个目标 |
| `--push-to lo` / `--push-to hrrp` | 分别只发 `.1` 或 `.2`。单发 HRRP 可用最多 16 个目标，去掉示例里的 `--lo-*` 选项 |
| `--push-frames N` | 默认 1。仅重复发送同一组 HRRP 距离、速度，帧号从 0 递增，无逐帧外推。LO 只推一次 |
| `--push-period-ms T` | HRRP 发送间隔，默认 0 ms。FIFO 深度 4，超过 4 帧必须给正间隔，并按实际触发消耗节奏补送。该参数不产生硬件触发 |

另开窗口，按第 1.2 节设置路径并复用同一会话，先启动第 7 节窗口 1 的 HRRP 接收器。回到推送窗口，保持 B12 暂停，换用新输出目录实推。

```powershell
& $PY $relay @pushArgs --output "$env:SESSION\live"
Get-Content -Raw -Encoding UTF8 "$env:SESSION\live\rv_push_summary.json" | ConvertFrom-Json
```

看到 `RV_PUSH_PASS` 后核对 `dry_run=false`、`lo_result=0` 和 `hrrp_sent_frames`。`.2` 无参数 ACK，发送计数只能证明主机已发出。按计划恢复触发，核对 `queue` 消耗、`reject_sticky`、完整 `cpi_*.bin` 与第 3.3 节溢出位。每轮使用新路径，已有摘要不会被覆盖。

在线调节用 `.\bench\exp.ps1 fft-scale -Image 6us_d1 -Session $s`。双机箱由 `--push-rv` 下发参数，改完按本节继续推送和触发。若用第 3.3 节快采代替独立接收器，须独占 UDP 12001，加 `-AllowWithoutRelay` 并确保推送与触发帧数足够。

### 12.5 离线复核与实测边界

在 RV_ISAR_Path 根目录用 MATLAB 运行 [code/sim_verify_6us_partial_lo.m](../code/sim_verify_6us_partial_lo.m)。不传目录只计算并打印，对照全带宽、同带宽和三种部分带宽配置。

```matlab
startup_project
summary = sim_verify_6us_partial_lo();
assertSuccess(runtests('tests/test_partial_band_dechirp_6us.m'))
```

**离线验证已通过。** MATLAB 8 项测试通过。10 m/s 四点目标的 `partial_moving_q400_4096` 距离窗为 5.625 m，与同带宽参考的配准 NCC 约 0.997。FPGA 仓库 `reports/audit_6us_d1/PASS.json` 记录实现审查结果，`tb/reports/golden_6us_4096/gate_6us_d1/PASS.json` 记录用例 0、目标 0 的 32 脉冲比对，首脉冲经 DDR 模型，其余经 G2 回放。

**尚未真机上板实测。** 仍需实测短脉宽出波、两机箱触发对齐、UDP 收帧及在线调缩放和清溢出效果。以上仿真指标仅作离线对照。
