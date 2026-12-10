# 三机箱联合实验完整操作指南（适配新版移动本振 / 固定 G5 与旧版兼容模式）

本文档面向 **AMD 实验服务器（`192.168.10.100`）+ Keysight M8195A AWG + Keysight UXR 示波器 + 三个 XCZU47DR 机箱（信号产生 `.1` / 匹配滤波 `.2` / 测速测距 `.3`）** 的全链路联调复现。文档同时兼容两套工作模式：

- **模式 A（推荐新版：移动本振 + 固定 HRRP 频域截窗）**
  - `.1` 信号产生机箱：`DDS_MultiLFM_UDP`（`UDP_Jumbo_motion_2x10` 分支，SD 卡 `BOOT.BIN` 冷启动，**无需服务器烧录**，支持 Opcode `15` `PUSH_MOTION` `2×10` 步进本振）
  - `.2` 匹配滤波机箱：`47DR_ISAR_HRRP_UDP` **`exports/fixg5_d2`**（固定 G5 首脉冲中心 `3387 / 7483` + `trigger_delay_gate` 连续无跳帧修复 + VIO 可配 RCMC 搜索半径 `0..1024`）
  - 上位机中继：`rv_hrrp_host_relay.py --lo-mode step2x10`
- **模式 B（旧版兼容：固定本振 + 随速度移动 HRRP 频域截窗）**
  - `.1` 信号产生机箱：同张 SD 卡 `SET_BURST` 切 `motion=0`（接受 Opcode `12` `PUSH_BURST` `32×10` 重复行）
  - `.2` 匹配滤波机箱：`47DR_ISAR_HRRP_UDP` **`exports/dly_d3`**（G5 随速度移窗 + `trigger_delay_gate` 修复）
  - 上位机中继：`rv_hrrp_host_relay.py --lo-mode burst`

---

## 0. 路径约定、网络地址与物理连线

### 0.1 目录约定（在 AMD 服务器 PowerShell 中先设置环境变量）

```powershell
$env:RV_ROOT   = "M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\RV_ISAR_Path"
$env:MD_ROOT   = "M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\MD_ZT"
$env:FPGA_ROOT = "M:\FPGAProj\lms\47DR_ISAR_HRRP_UDP"
$env:DDS_ROOT  = "M:\FPGAProj\lms\DDS_MultiLFM_UDP"          # UDP_Jumbo_motion_2x10 检出目录（供 MATLAB 配表）
$env:SESSION   = "$env:RV_ROOT\results\session_$(Get-Date -Format 'yyyyMMdd_HHmmss')"
New-Item -ItemType Directory -Path $env:SESSION -Force | Out-Null
```

### 0.2 三机箱 + 仪器地址与端口表

| 设备 | IP / 接口 | 端口 / 板号 | 作用 |
| --- | --- | --- | --- |
| AMD 服务器（10GbE 网卡） | `192.168.10.100/24` | `12000` (LO ACK)、`12001` (HRRP 接收)、`12002` (RV 接收) | 统一调度、外推转发、接收存档与成像 |
| `.1` 信号产生机箱（DDS） | `192.168.10.1` | UDP `5000`，board `1` | 产生 12–18 GHz 多目标 LFM 本振（SD 卡自启动） |
| `.2` 匹配滤波机箱（HRRP） | `192.168.10.2` | UDP `5000`，board `2` | 接收混频拍频 ADC、执行 G1–G6 并 10GbE 回传 HRRP |
| `.3` 测速测距机箱（Count） | `192.168.10.3` | 源发往 `.100:12002`，board `3` | 对 1.2 ms RV 回波测距测速并 UDP 上报 |
| Keysight M8195A AWG | VISA / TCPIP | CH1 射频回波、CH3 帧同步触发、CH4 辅助触发 | 64 GSa/s 复合射频回波（1.2 ms RV + 32 ms ISAR = 33.2 ms） |
| Keysight UXR 示波器 | `192.168.1.100:5025` | CH1 匹配滤波拍频监视、CH2 RV 监视、CH3 触发监视 | 采集拍频与监视波形，离线校验信噪比与频偏 |

> **安全电平红线**：AWG 触发输出严格控制在 `CH3 = 0.8 Vpp / +0.4 V`、`CH4 = 1.0 Vpp / +0.5 V`（满足 47DR `LVCMOS18` 触发口安全范围）。

---

## 步骤 1：向 AWG 烧写回波数据与触发信号（支持四散射点与 FEKO RCS）

M8195A Option 002 单段内存为 `2 GSa`（`64 GSa/s` 下最长 `33.554 ms`，单段刚好容纳 1 帧完整 `33.200 ms = 1.2 ms RV + 32 ms ISAR`）。

### 1.1 四散射点锥体目标（单帧 / 多帧分批）

在 MATLAB 中执行：

```matlab
rvRoot = getenv('RV_ROOT');
sessionDir = getenv('SESSION');
run(fullfile(rvRoot, 'startup_project.m'));

% 单帧 10 目标四散射点（ZXT4）复合射频波形上传至 AWG Segment 1
hilCfg = hil_default_config();
hilCfg.simCfg.targets.targetIndices = 1:10;
hilCfg.simCfg.scatterer.modelTypes  = repmat("zxt4", 1, 10);
hilCfg.simCfg.isar.Na               = 32;
hilCfg.tx.waveformType              = "composite_rf";   % 1.2 ms RV + 32 ms ISAR
hilCfg.tx.sessionDir                = sessionDir;
run(fullfile(rvRoot, 'code', 'hil_run_awg_tx.m'));
```

**多帧外推 / 微动轨迹实验**（生成 `epoch_schedule.json` 并按批依次上传各物理历元）：

```matlab
% 例如生成 11 帧（间隔 0.1 s，总时长 1.0 s，满足微动识别 >= 9 帧要求）
hilCfg = hil_default_config();
hilCfg.simCfg.targets.targetIndices = 1:10;
hilCfg.simCfg.scatterer.modelTypes  = repmat("zxt4", 1, 10);
hilCfg.simCfg.isar.Na               = 32;
hilCfg.tx.waveformType              = "composite_rf";
hilCfg.tx.sessionDir                = sessionDir;

batchMode         = "multi_batch";
allFrameEpochsSec = (0:10) * 0.1;     % 11 个物理历元（可根据微动周期调整步长）
framesPerBatch    = 1;                % Option 002 (2 GSa) 每批 1 帧
batchIndex        = 1;                % 逐批切换 1, 2, ..., 11 上传触发
scheduleOnly      = false;            % 首次可设 true 仅生成 epoch_schedule.json 审查
run(fullfile(rvRoot, 'code', 'hil_run_multiframe_batch_tx.m'));
```

### 1.2 FEKO RCS 查表目标（真实 `RCS_data.xlsx` 64 GSa/s 复合射频上传）

> **注意**：当前 `hil_stream_composite_rf` 仅按四点骨架渲染，**上传真实 FEKO RCS 射频波形时**请使用下述独立合成脚本（直接调用公共库 `radar.echo_generate_rcs_lfm` 在 `64 GSa/s` 合成真 RCS 回波并经 `hil_build_marker_chunk` + `hil_awg_stream_upload` 写入 M8195A，且可任意设置初始进动相位 `initialAttitudeYprRad`）：

```matlab
rvRoot = getenv('RV_ROOT');
run(fullfile(rvRoot, 'startup_project.m'));

simCfg = rv_isar_default_config();
simCfg.targets.targetIndices        = 1:10;
simCfg.scatterer.modelTypes         = repmat("rcs", 1, 10);
simCfg.scatterer.rcsSource          = "default";   % 公共库 docs/rcs_data/RCS_data.xlsx
simCfg.scatterer.initialAttitudeYprRad = [-3*pi/4, pi/2, 0];  % 45.9°→47.7° 明显锥尖偏移
simCfg.isar.Na                      = 32;
simCfg.isar.postprocess.loTrackingMode       = "MOVING_QUANTIZED_400MHZ";
simCfg.isar.postprocess.cropWindowMode       = "FIXED_FIRST_PULSE";
simCfg.isar.postprocess.timeWindowMode       = "MOVING_PULSE";
simCfg.isar.postprocess.rcmcSearchRadiusBins = 80;

scene  = rv_isar_build_scene(simCfg);
hilCfg = hil_default_config();
hilCfg.simCfg = simCfg;
[plan, ~] = hil_plan_waveforms(scene, hilCfg);

% 按 64 GSa/s 逐段调用 rcs_eval_aspect_gain + radar.echo_generate_rcs_lfm 合成 RV(1.2 ms) + ISAR(32 ms)
% 校验 RV 段与 ISAR 段峰值幅度均衡（避免饱和或落入底噪）后，使用 hil_awg_connect / hil_awg_stream_upload 写入 Segment 1，
% 并同时启用 CH3 (frame_sync, 0.8 Vpp/+0.4 V) 与 CH4 (aux_sync, 1.0 Vpp/+0.5 V) 触发输出。
```

---

## 步骤 2：烧写 FPGA 工程与确认 SD 卡启动

### 2.1 `.1` 信号产生机箱（SD 卡 `BOOT.BIN` 冷启动，无需服务器烧录）
1. 确认机箱插有装好 `UDP_Jumbo_motion_2x10`（`digital_dac` + `FULL_INIT` PS）`BOOT.BIN` 的 SD 卡并上电。
2. 等待约 5–10 s 让 PS 完成 LMK04828、RFDC、DAC MTS 与 Nyquist 区初始化（详见步骤 4 的 `STATUS(1)` 验收）。
3. **不要**从 Vivado 对 `.1` 执行 `program_hw_devices`。

### 2.2 `.2` 匹配滤波机箱（烧录新版 `fixg5_d2` 或旧版 `dly_d3`）

在 AMD 服务器执行（先确认 JTAG 目标串号，例如 `*47DRHRRP0002A*`）：

- **模式 A（新版：固定 G5 + VIO 可配 RCMC 半径）**：
  1. 烧录 PL Bitstream（`exports/fixg5_d2/myrftest_dual_trig_delay_fixed_g5.bit` + `.ltx`）；
  2. 通过 XSCT/Vitis 下载并运行配套 PS 启动程序 `exports/fixg5_d2_init/ISAR_PL_UDP_init.elf`（串口输出 `PL_UDP_INIT_READY: LMK and RFDC ADC1+ADC0 initialized, no PS TCP`，且 `ADC1/ADC0 TileState=0x0F`）。

```powershell
# 1) 烧录 PL Bitstream 并绑定 LTX（可与步骤 3 合并通过 -program 参数一键执行）
$BIT_HRRP = "$env:FPGA_ROOT\exports\fixg5_d2\myrftest_dual_trig_delay_fixed_g5.bit"
$LTX_HRRP = "$env:FPGA_ROOT\exports\fixg5_d2\myrftest_dual_trig_delay_fixed_g5.ltx"
$ELF_HRRP = "$env:FPGA_ROOT\exports\fixg5_d2_init\ISAR_PL_UDP_init.elf"

# 2) 下载并运行配套 PS 启动 ELF（板载晶振或外参考均适用）
xsct -eval "connect; targets -set -filter {name =~ {*A53*#0*} && jtag_cable_serial =~ {*47DRHRRP0002A*}}; rst -processor; dow {$ELF_HRRP}; con"
```

- **模式 B（旧版：随速度移窗 G5）**：仅将上述路径替换为 `exports\dly_d3\myrftest_dual_trig_delay.bit` / `.ltx` 与 `exports\dly_d3_init\ISAR_PL_UDP_init.elf`。

### 2.3 `.3` 测速测距机箱（Count）
- 按既有流程烧录测速测距机箱位流与 PS 初始化程序（目标串号如 `*47DRCOUNT001A*`），确认串口就绪。

---

## 步骤 3：配置各板卡 VIO

### 3.1 配置 `.2` 匹配滤波机箱 VIO（含触发延时与新版 RCMC 位移上限）

```powershell
# 模式 A（推荐：fixg5_d2，触发延时 1200 us，RCMC 搜索半径放宽至 250 bin 以吸收整数 tick 步进累积漂移）
# 注：-rcmc_radius 支持 0..1024（上电默认 80；0=禁用移位；1024=全窗长）
vivado -mode batch -source "$env:FPGA_ROOT\repo\script\hrrp_board_arm.tcl" -tclargs `
    -device "*47DRHRRP0002A*" `
    -program "$BIT_HRRP" "$LTX_HRRP" `
    -delay_us 1200 `
    -rcmc_radius 250 `
    -host_params 1 `
    -mode continuous `
    -local_ip 192.168.10.2 -peer_ip 192.168.10.100 `
    -local_port 5000 -peer_port 12001 -board_id 2 `
    -clear_sticky 1
```

> 若仅查看当前 `.2` 状态与 `rcmc_radius` 回读（不改配置、不重烧），追加 `-status_only`：
> ```powershell
> vivado -mode batch -source "$env:FPGA_ROOT\repo\script\hrrp_board_arm.tcl" -tclargs -device "*47DRHRRP0002A*" -status_only
> ```
> 确认输出中 `ddr_ready=1`、`net_ready=1`、`rcmc_radius=250 effective_radius=250`、`delay_us=1200`。

### 3.2 配置 `.3` 测速测距机箱 VIO

```powershell
vivado -mode batch -source "$env:FPGA_ROOT\repo\script\count_board_arm.tcl" -tclargs `
    -device "*47DRCOUNT001A*" `
    -local_ip 192.168.10.3 -peer_ip 192.168.10.100 -peer_port 12002 -board_id 3
```

---

## 步骤 4：配置 `.1` 信号产生机箱（SD 冷启动后必做一次）

> **重要审核提示**：`.1` 机箱从 SD 卡 `BOOT.BIN` 冷启动后仅完成 PS/RFDC 初始化（`rf_ready=1`），PL 侧复位态为 `config_valid=0, armed=0, burst_mode=0, motion=0, quiet_words=0`，因此**每次冷上电必须由上位机执行一次波形/标定装载与模式设置**。

在 MATLAB 中执行（**注意**：执行完后必须关闭 MATLAB 的 UDP `12000` 句柄，以便步骤 7 的 `rv_hrrp_host_relay.py` 绑定 `192.168.10.100:12000`）：

```matlab
addpath(fullfile(getenv('DDS_ROOT'), 'MATLAB'));

% 1) 暂停外部 B12 触发，连接 .1 (192.168.10.1:5000 <-> 本机 192.168.10.100:12000)
cli = multilfm.Client('BoardIp', '192.168.10.1', 'BoardPort', 5000, ...
                      'LocalIp', '192.168.10.100', 'LocalPort', 12000, 'BoardId', 1);
st = cli.status();
assert(st.digitalDac && st.rfReady && ~st.rfFault, 'SD 卡冷启动 RF 未就绪，请检查串口日志');

% 2) 冷启动装载：BEGIN(5) -> WAVES(6) -> DAC_DESC(14, DAC0/1) -> CAL(7) -> COMMIT(8)
%    帧长 400000 字 (1 ms)，10 路描述符 (0..9)，100 us 脉宽 (12-18 GHz)，载入本机箱标定表
%    （纯时序核对可先用 unity 标定，正式成像加载实测 chassis18_H.mat）
%    具体调用详见 $env:DDS_ROOT\MATLAB\run_motion_fpga.m

% 3) 设置工作模式：SET_BURST (Opcode 11) = [11, version, enable=1, quiet_words=480000, rows=32, motion]
%    模式 A (移动本振 step2x10): motion = 1 -> [11, V, 1, 480000, 32, 1]
%    模式 B (固定本振 burst)   : motion = 0 -> [11, V, 1, 480000, 32, 0]
%    再用 BURST_STATUS(13) 读页 0 确认 enabled=1, cyclic=1, motion=1 (或 0)，页 1 确认 480000/32。

% 4) 释放本机 12000 端口，交由 rv_hrrp_host_relay.py 接管
clear cli;
```

---

## 步骤 5：网络与链路连通性自检

在启动正式采集前，在 AMD 服务器 PowerShell 中逐项核查：

```powershell
# 1) 检查 10GbE 网卡 IP (192.168.10.100/24) 与链路速率 10 Gbps
Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } | Select-Object Name, LinkSpeed
Get-NetIPAddress -IPAddress 192.168.10.100 | Select-Object InterfaceAlias, IPAddress, PrefixLength

# 2) 确认 12000 / 12001 / 12002 未被残留进程占用
netstat -ano -p UDP | Select-String ":12000|:12001|:12002"

# 3) 用干跑模式单测 .1 STATUS 同步（核验 config_valid=1, rf_ready=1, rf_fault=0）与 .3 RV 收包
python "$env:FPGA_ROOT\repo\script\rv_hrrp_host_relay.py" `
    --rv-bind 192.168.10.100 --rv-port 12002 --rv-peer 192.168.10.3 --rv-board 3 `
    --hrrp-host 192.168.10.2 --hrrp-port 5000 --hrrp-board 2 `
    --lo-host 192.168.10.1 --lo-port 5000 --lo-board 1 --lo-mode step2x10 `
    --lo-bind 192.168.10.100 --lo-local-port 12000 `
    --lo-sync-status --lo-relock-first --lo-ack-timeout-ms 200 `
    --dt-sec 0 --max-frames 3 --dry-run --output "$env:SESSION\net_smoke"
```

确认输出 `frames=3 invalid=0` 且无 `STATUS` 报错，即说明 `.3 → PC` 与 `PC ↔ .1` 双向 10GbE 链路正常。

---

## 步骤 6：示波器采集两种回波数据并评估

在 AWG 开启输出与触发（或闭环锁定）状态下，使用 UXR 示波器分别采集 **RV 监视信号** 与 **匹配滤波拍频信号（CH1）**，核查脉冲完整性（32/32 无缺失）与拍频中心（20 / 45 MHz）：

```matlab
rvRoot = getenv('RV_ROOT');
sessionDir = getenv('SESSION');
run(fullfile(rvRoot, 'startup_project.m'));

% 6.1 采集匹配滤波拍频 / RV 监视波形
hilCfg = hil_default_config();
hilCfg.dso.address = 'TCPIP0::192.168.1.100::inst0::INSTR';
enableSaveCapture  = true;
captureSavePath    = fullfile(sessionDir, 'dso_capture_beat.mat');
run(fullfile(rvRoot, 'code', 'hil_run_dso_rx.m'));

% 6.2 评估 RV 测距测速与 ISAR 拍频频谱（支持 rxChain = "both" / "rv_only" / "isar_only"）
captureMatPath = captureSavePath;
rxChain        = "both";
doAssess       = true;
doPlot         = true;
enableSave     = true;
run(fullfile(rvRoot, 'code', 'hil_run_process_assess.m'));

% 6.3 单独核查 .1 本振逐 PRI 时延精度（如在 CH1 直接观测本振包络）
sourceMode = "dso_live";
run(fullfile(rvRoot, 'code', 'hil_run_lo_delay_eval.m'));
```

**合格判据**：
- 32 个 ISAR 脉冲无缺失（`32/32` 均有明显拍频主峰，SNR ≥ 25 dB）；
- 模式 A 下，全部 32 个脉冲的偶/奇目标拍频均锁定在 **20 MHz / 45 MHz**（允许由 `.1` 整数 tick 步进带来的缓慢线性残余漂移，须在 `.2` VIO `-rcmc_radius` 覆盖范围内）。

---

## 步骤 7：启动网口通信、参数下发与 HRRP-UDP 矩阵采集

在 AMD 服务器上打开**两个 PowerShell 窗口**：

### 窗口 1：启动 HRRP 10GbE 接收与落盘（端口 `12001`）

```powershell
# 实时接收并保存 cpi_*.bin 与 hrrp_frames.jsonl（兼容后续多帧 MD_ZT 入口）
python "$env:FPGA_ROOT\repo\script\hrrp_realtime_isar_viewer.py" `
    --bind 192.168.10.100 --port 12001 --peer 192.168.10.2 --board 2 `
    --output "$env:SESSION"
# （若无需实时窗口，也可直接用无头接收器：
#  python "$env:FPGA_ROOT\repo\script\hrrp_udp_receive.py" --bind 192.168.10.100 --port 12001 --out "$env:SESSION\hrrp.bin"）
```

### 窗口 2：启动 RV → HRRP + LO 参数外推转发中继（端口 `12002` 收 / `12000` 控 `.1`）

- **模式 A（推荐新版：移动本振 `PUSH_MOTION(15)` + 固定 G5 `fixg5_d2`）**：

```powershell
python "$env:FPGA_ROOT\repo\script\rv_hrrp_host_relay.py" `
    --rv-bind 192.168.10.100 --rv-port 12002 --rv-peer 192.168.10.3 --rv-board 3 `
    --hrrp-host 192.168.10.2 --hrrp-port 5000 --hrrp-board 2 `
    --lo-host 192.168.10.1 --lo-port 5000 --lo-board 1 `
    --lo-mode step2x10 --lo-pri-sec 0.001 `
    --lo-bind 192.168.10.100 --lo-local-port 12000 `
    --range-offset-m -90 --lo-offset-us -0.095 `
    --lo-sync-status --lo-relock-first --lo-ack-timeout-ms 200 `
    --dt-sec 0.0332 `
    --output "$env:SESSION"
```

- **模式 B（旧版兼容：固定本振 `PUSH_BURST(12)` + 移窗 G5 `dly_d3`）**：仅将 `--lo-mode step2x10` 改为 `--lo-mode burst`。
- **多帧批处理外推**：将 `--dt-sec 0.0332` 替换为 `--epoch-schedule "$env:SESSION\epoch_schedule.json"`。

> **B12 锁相说明**：`--lo-relock-first` 会在收到第 1 帧有效 RV 后自动执行 **`STOP(2) → CLEAR(3) → PUSH_MOTION(15) → ARM(4)`**（每步均验 ACK），确保 1.2 ms 静默窗严格对齐帧头，杜绝脉冲缺失；后续帧仅发 `PUSH_MOTION(15)`。

### （可选）抓取板内 ILA 阶段时延验证预算

```powershell
# -immediate 立即抓取锁存的 8 组 64-bit 帧级时间戳（秒级完成，不超时）
vivado -mode batch -source "$env:FPGA_ROOT\repo\script\hrrp_ila_export.tcl" -tclargs `
    "$env:SESSION\ila_perf.csv" -device "*47DRHRRP0002A*" -immediate -ltx "$LTX_HRRP"

python "$env:FPGA_ROOT\repo\script\hrrp_stage_timing.py" "$env:SESSION\ila_perf.csv" --out "$env:SESSION\ila_timing.csv"
```

---

## 步骤 8：单帧 ISAR 成像与 MATLAB 理想参考评估

读取采集到的单帧 HRRP 矩阵（`32 × 1024 × N`），分别用 **特显点法（`VARIANCE_UNIT`，适合四散射点分辨率评估）** 或 **真值加速度模型补偿（`MODEL_CA`，适合 RCS 锥尖 0 多普勒偏移评估）** 成像并与 `RV_ISAR_Path` 理想仿真对比：

```matlab
rvRoot   = getenv('RV_ROOT');
fpgaRoot = getenv('FPGA_ROOT');
run(fullfile(rvRoot, 'startup_project.m'));
addpath(fullfile(fpgaRoot, 'repo', 'script'));

% 8.1 读取板卡回传的 HRRP-慢时间矩阵（以目标 0 为例）
[iq, meta] = read_hrrp(fullfile(getenv('SESSION'), 'cpi_000001.bin')); % 32 x 1024 x N
H_fpga = double(iq(:, :, 1));

% 8.2 生成同参数 MATLAB 理想参考（模式 A 启用移动本振 + 固定 G5）
simCfg = rv_isar_default_config();
simCfg.targets.targetIndices                 = 1:numel(meta.targetId);
simCfg.isar.Na                               = 32;
simCfg.isar.postprocess.loTrackingMode       = "MOVING_QUANTIZED_400MHZ";
simCfg.isar.postprocess.cropWindowMode       = "FIXED_FIRST_PULSE";
simCfg.isar.postprocess.timeWindowMode       = "MOVING_PULSE";
simCfg.isar.postprocess.rcmcSearchRadiusBins = 250;   % 与板端 VIO 一致
simCfg.isar.postprocess.phaseCompensationMode = "VARIANCE_UNIT"; % RCS 锥尖偏移测试改 "MODEL_CA"
refRes = rv_isar_run(simCfg);

% 8.3 用相同后处理对板卡 HRRP 成像并计算二维相关度（门禁 >= 0.95）
p = refRes.isar.scene.sharedParameters;
H_comp = isarpath_phase_compensate(H_fpga, p);
img_fpga = abs(isarpath_azimuth_fft(H_comp, p));
img_ref  = abs(refRes.isar.post.image{1});

% 去平移二维归一化互相关
c2 = normxcorr2(img_ref, img_fpga);
fprintf('Target 0 FPGA vs MATLAB max 2D NCC = %.4f\n', max(c2(:)));
```

---

## 步骤 9：多帧采集 → 距速拟合加速度 → 锥尖轨迹提取 → 微动识别

当步骤 1（多帧 `epoch_schedule.json`）与步骤 7 采集到 **≥ 9 帧连续（或按物理历元分批的）`cpi_*.bin`** 以及同目录的 `rv_frames.csv`、`frame_manifest.jsonl`、`hrrp_frames.jsonl` 后，直接调用 `MD_ZT` 的多帧实测评估闭环：

```matlab
rvRoot     = getenv('RV_ROOT');
mdRoot     = getenv('MD_ROOT');
sessionDir = getenv('SESSION');
run(fullfile(rvRoot, 'startup_project.m'));
addpath(genpath(fullfile(mdRoot, 'functions')));

evalOptions = struct();
evalOptions.rcmcSearchRadiusBins = 250;       % 记录实板 VIO 半径（板端已对齐，不重复搬移）
evalOptions.includeVarianceImage = true;      % 同时留存特显点法图像供人工核对

% 执行完整闭环：
%  1. 跨帧关联 cpi_*.bin / hrrp_frames.jsonl / rv_frames.csv / epoch_schedule.json（支持目标换槽）
%  2. 根据多帧 (t, R, V) 执行距离二次拟合（isar_ca_record_acceleration）与速度斜率拟合，求得加速度 aHat
%  3. 以拟合加速度 aHat 做 MODEL_CA 相位补偿与方位向 FFT，得到每帧 ISAR 图像
%  4. 逐帧提取锥尖多普勒轨迹 tracksHz 与距离门 gateCenterBins
%  5. 当有效帧数 >= 9 时自动调用 md_identify_tip_mode_batch 输出微动模式（H0 静止 / H1 进动 / H2 摆动 / H3 进动+摆动）与参数
res = md_zt_eval_measured_session(sessionDir, evalOptions);

% 查看汇总表（每目标：帧数、拟合加速度、速度斜率、距离拟合 RMS、微动模式与频率/锥角参数）
disp(res.summaryTable);

% 查看目标 0 的逐帧锥尖轨迹与拟合记录
t0 = res.targets(1);
disp(t0.fitRecord);
figure('Name', 'Cone-Tip Trajectory & Acceleration Fit');
subplot(2,1,1); plot(t0.tFrames, t0.tracksHz, '-o', 'LineWidth', 1.5);
xlabel('Slow Time (s)'); ylabel('Cone-Tip Doppler (Hz)');
title(sprintf('Target 0: Mode=%s, aHat=%.2f m/s^2, fp=%.2f Hz', ...
      t0.identification.model, t0.aHat, res.summaryTable.fpHz(1))); grid on;
subplot(2,1,2); plot(t0.fitRecord.epochSec, t0.fitRecord.rangeM, 's-');
xlabel('Epoch (s)'); ylabel('Measured Range (m)'); grid on;
```

> **适配边界提示（新版移动本振 + 固定 G5 多帧后处理）**：
> - 当前 `md_zt_eval_measured_session.m` 已完成对 `hrrp_realtime_isar_viewer.py` / 独立 `hrrp_udp_receive.py` 归档索引与 `rcmcSearchRadiusBins` 元数据的兼容；
> - 在 `MODEL_CA` 逐帧相位重建中，若使用新版 `step2x10` + 固定 G5 实采数据，请将 `frame_manifest.jsonl` 中每帧的 `lo_init_ticks_10 / lo_step_ticks_10` 展开为 32 行 `loStartSecPerPulse` 并设置 `p.cropWindowMode = "FIXED_FIRST_PULSE"` 传入 `isarpath_prior_phase`（`RV_ISAR_Path` 已完整支持该接口）；若场景中锥底散射点强于锥尖，需在 `extract_peak` 中限定相对锥尖的距离门窗（参考 `MD_ZT/functions/md_track_extract_tip.m`）以避免轨迹跳至尾点。

---

## 步骤 10：常见问题与排障速查

| 现象 | 排查要点与处理 |
| --- | --- |
| `.1` 返回 `result=2 (BAD_LENGTH)` | 检查 `rv_hrrp_host_relay.py` 是否使用最新提交 `d0e5897`（`step2x10` 必须发 Opcode `15` `PUSH_MOTION`，92 B 载荷）；`burst` 模式发 Opcode `12`（1292 B）。 |
| `.1` `sync_status` 报 `config_valid=0` | SD 卡冷启动后 PL 未装载配置，按步骤 4 执行一次 `BEGIN..COMMIT` 与 `SET_BURST`。 |
| 示波器或 HRRP 出现末尾脉冲缺失（如 `p=22..31` 缺失） | `.1` 提前 `ARM` 导致 1.2 ms 静默窗错相落入 32 ms 采集段；启用 `--lo-relock-first` 重做 `STOP → CLEAR → PUSH_MOTION → ARM`。 |
| `.2` 帧间隔变为 `66.4 ms`（隔帧丢弃） | 检查 `.2` 烧录的是否为 `dly_d3` 或 `fixg5_d2`（旧 `dly_d2` 存在 `delay_us=1200` 提前拦截 bug）。 |
| `step2x10` 高速目标（如 `3468 m/s`）后半段脉冲未完全对齐 | 整数 400 MHz tick 步进在 31 脉冲内累积漂移约 `189 bin`，用 `hrrp_board_arm.tcl -rcmc_radius 250`（最高可设 `1024`）放宽 `.2` 板 G6 搜索半径即可。 |
| `md_zt_eval_measured_session` 返回 `INSUFFICIENT_FRAMES` | 微动模式识别要求单目标至少 `9` 个有效历元帧，请检查 `allFrameEpochsSec` 帧数与 `cpi_*.bin` 完整性。 |
