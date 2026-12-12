# 三机箱 ISAR / HRRP / 微动识别项目跨机 Agent 交接文档（Handoff）

> 更新时间：2026-12-12
>
> 适用对象：接手本地开发、服务器联调与实验归档的 AI Agent 与研发人员。
>
> 配套操作手册：同目录下 [THREE_CHASSIS_END_TO_END_EXPERIMENT_GUIDE.md](THREE_CHASSIS_END_TO_END_EXPERIMENT_GUIDE.md)。

---

## 1. 仓库清单、Git 地址与当前基线（HEAD）

下表列出三个核心工程和两个配套检出的 Git 同步基线。P1-1、P1-2、P1-3 已完成离线开发与验证，分别在前三个工程的本地工作树中，尚未提交。本次指南与交接文档修订也在 `RV_ISAR_Path` 工作树中。单凭表中提交号只能恢复同步基线。

| 序号 | 本地检出目录名 | 角色 | Git 仓库地址 | 分支 | 同步基线 |
| --- | --- | --- | --- | --- | --- |
| **1** | `47DR_ISAR_HRRP_UDP` | `.2` 匹配滤波机箱 FPGA/PS 工程 + 上位机中继/接收/VIO/ILA 脚本 | `https://github.com/ragiko0104/ISAR_FPGA_repo.git` | `HRRP_UDP` | `d0e5897` |
| **2** | `RV_ISAR_Path` | MATLAB RV+ISAR 联合仿真、移动本振/固定 G5 模型、HIL（AWG/UXR）与实验手册 | `https://github.com/ragiko0104/Radar_Repo.git` | `RV_ISAR_Path` | `2999ef4` |
| **3** | `MD_ZT` | 多帧实测会话关联、距速拟合加速度、锥尖轨迹提取与 `H0–H3` 微动识别 | `https://github.com/ragiko0104/Radar_Repo.git` | `MD_ZT` | `f27f59e` |
| 依赖 A | `matlab_research_lib` | `RV_ISAR_Path` 与 `MD_ZT` 共同复用的底层雷达/散射体/RCS 公共库 | `https://github.com/ragiko0104/matlab-research-lib.git` | `main` | `09dbc88` |
| 依赖 B | `UDP_Jumbo_motion_2x10` | `.1` 信号产生机箱（12–18 GHz 十本振，SD 卡自启动），子工程 `DDS_MultiLFM_UDP/` 含 MATLAB 配表驱动与 RTL 参考 | `https://github.com/ragiko0104/ISAR_FPGA_repo.git` | `UDP_Jumbo_motion_2x10` | `469aae6` |

> **说明**：
> - `RV_ISAR_Path` 与 `MD_ZT` 位于同一个 Git 仓库 `Radar_Repo.git` 的不同分支（`RV_ISAR_Path` / `MD_ZT`），建议分别独立 clone 到两个平级目录；
> - `47DR_ISAR_HRRP_UDP` 与 `DDS_MultiLFM_UDP` 位于同一个 Git 仓库 `ISAR_FPGA_repo.git` 的不同分支（`HRRP_UDP` / `UDP_Jumbo_motion_2x10`）；
> - `47DR_ISAR_HRRP_UDP`、`.3` 测速测距机箱（`count_rvudp_vio`）、`.1` 信号产生机箱实测标定表 `chassis18_H.mat` 等大体积上板产物均已部署在 AMD 服务器上（见第 4 节）。

---

## 2. 在新电脑上拉取三仓库并继续开发的完整指令

### 2.1 本机目录与新机完整检出（PowerShell）

**FPGA 根目录名是构建门禁。** `create_pl_project.tcl`、`build_pl_udp.tcl`、`build_pl_udp_init.tcl`、`udp_final_audit.tcl`、`link_pl_udp_init.ps1` 这五个脚本会核验根目录末级名称严格等于 `47DR_ISAR_HRRP_UDP`（含大小写）。当前开发机的 `D:\FPGAProj\HRRP_UDP` 待更名，以下均使用更名后的路径。保持短路径以满足 Vivado 临时路径的 140 字符限制。

在新机空目录执行以下命令。现有工作树承载未提交改动，应直接沿用。`RV_ISAR_Path`、`MD_ZT` 与 `matlab_research_lib` 在 `D:\MatlabProj\` 下平级时，两个 MATLAB 工程的启动脚本可自动发现公共库，`MD_ZT` 也能找到共享的 `RV_ISAR_Path`。

```powershell
# 1) 创建根目录
New-Item -ItemType Directory -Force -Path "D:\FPGAProj", "D:\MatlabProj" | Out-Null

# 2) 拉取三个核心工程目录
git clone --branch HRRP_UDP     --single-branch https://github.com/ragiko0104/ISAR_FPGA_repo.git "D:\FPGAProj\47DR_ISAR_HRRP_UDP"
git clone --branch RV_ISAR_Path --single-branch https://github.com/ragiko0104/Radar_Repo.git     "D:\MatlabProj\RV_ISAR_Path"
git clone --branch MD_ZT        --single-branch https://github.com/ragiko0104/Radar_Repo.git     "D:\MatlabProj\MD_ZT"

# 3) 拉取必装公共库（RV_ISAR_Path 与 MD_ZT 的 startup_project.m 依赖）
git clone --branch main         --single-branch https://github.com/ragiko0104/matlab-research-lib.git "D:\MatlabProj\matlab_research_lib"

# 4) 完整检出 .1 分支，驱动位于 DDS_MultiLFM_UDP/MATLAB/
git clone --branch UDP_Jumbo_motion_2x10 --single-branch https://github.com/ragiko0104/ISAR_FPGA_repo.git "D:\FPGAProj\UDP_Jumbo_motion_2x10"
```

如果 `matlab_research_lib` 放在自定义路径，可在 `RV_ISAR_Path/local_config.m` 中写入：

```matlab
MATLAB_RESEARCH_LIB_ROOT = 'D:\MatlabProj\matlab_research_lib';
```

### 2.2 拉取后的基线验证命令（确认环境完好）

以下验收数对应含 P1-1 / P1-2 / P1-3 的工作树。新机 clone 后须一并带入第 3 节所列本地改动，包括新增的 `tests/test_hil_rcs_streaming.m`。本机 Vivado 位于 `D:\Xilinx\Vivado\2020.2\bin\`，MATLAB 为 `D:\Software\Matlab\bin\matlab.exe`，Python 为 `D:\Software\Anaconda3\python.exe`，Codex 为 `%LOCALAPPDATA%\Programs\OpenAI\Codex\bin\codex.exe`。服务器工具路径见第 4 节。

```powershell
# 在本窗口使用本机 MATLAB
$env:Path = "D:\Software\Matlab\bin;$env:Path"

# A. 72 项 Python 单测（原 65 项 + 7 项 HRRP -ltx 测试）
& 'D:\Software\Anaconda3\python.exe' -m unittest discover -s "D:\FPGAProj\47DR_ISAR_HRRP_UDP\offline_param_check" -p "test_*.py" -v

# B. RV_ISAR_Path 三套入口回归：FEKO 流式、移动本振/固定窗、UXR/AWG mock
matlab -batch "cd('D:\MatlabProj\RV_ISAR_Path'); startup_project; files = {'tests/test_hil_rcs_streaming.m','tests/test_moving_lo_fixed_window.m','tests/test_hil_instrument_drivers_mock.m'}; for k = 1:numel(files), r = runtests(files{k}); disp(table(r)); assert(~isempty(r) && all([r.Passed]),files{k}); end"

# C. MD_ZT 实测会话、全链路与脚本集成
matlab -batch "cd('D:\MatlabProj\MD_ZT'); startup_project; test_md_zt_measured_session(); test_isarpath_full_chain(); test_isarpath_script_integration();"
```

命令 C 的三个入口均为**普通无返回值函数**，由函数内的断言报告失败。应直接调用，传给 `runtests({...})` 会得到空结果，`all([])` 仍为真，造成假通过。命令 B、C 是交接复核用的测试子集，第 3 节记录完整离线回归的结果。

### 2.3 SSH 连接 AMD 实验服务器与代码同步方法

1. **配置 `~/.ssh/config`**（将原私钥 `id_ed25519` 拷入新电脑 `~/.ssh/`，或把新电脑公钥加入服务器 `C:\Users\Exp\.ssh\authorized_keys`）：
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
2. **网络避坑**：
   - 若新电脑开启了 Mihomo/Clash TUN 虚拟网卡，必须在 TUN 规则中排除 `183.173.108.0/22`（或 `183.173.0.0/16`），否则会报 `kex_exchange_identification: Connection closed by remote host`；
   - 服务器 WLAN 须为 `Private`（否则 `OpenSSH-Server-In-TCP` 丢包导致 `Connection timed out`）。
3. **向 AMD 服务器同步 Git 更新**：
   - 服务器校园网直连 `github.com:22` 会超时，已提交的更新可通过 **`git bundle` + `scp` + `git fetch` + `git merge --ff-only`** 快进同步服务器仓库（`M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\RV_ISAR_Path` 与 `MD_ZT`）。Git bundle 仅包含提交，部署本地 P1 版本时还需传递对应工作树差异和新增文件。

---

## 3. 三个工程的当前开发进度

### 3.1 `47DR_ISAR_HRRP_UDP`（`HRRP_UDP` @ `d0e5897`）

- **P1-1 已完成离线开发与验证，本地未提交**。`hrrp_board_arm.tcl` 原生支持 `-ltx <path>` 与 `-ltx <path> -status_only`，在访问设备前校验与 `-program` 的互斥关系。`generate_isar_alignment_golden.m` 和 `generate_isar_fixed_g5_golden.m` 均自动定位 `RV_ISAR_Path`，并通过 RV 启动脚本或自身的路径解析找到 `matlab_research_lib`。`offline_param_check/test_experiment_host_pipeline.py` 增加 7 项探针绑定测试，Python 全套 **72/72 PASS**（Tcl 硬件接口使用 mock）。
- 下列 `exports/{fixg5_d2,fixg5_d2_init,dly_d3,dly_d3_init}`、`reports/audit_fixg5_d2/PASS.json` 以及 32 脉冲回放数据均为 **Git 忽略、仅存于 AMD 服务器**的产物。记录中的数值来自该归档。
- **核心硬件能力已完成并通过 L1（8/8 XSIM）+ L3 布线终审 + 32 脉冲黄金回放 + L4 PS ELF 验证**：
  - **新版模式 A（`exports/fixg5_d2` + `exports/fixg5_d2_init`）**：
    - 顶层 `myrftest_dual_trig_delay_fixed_g5`（profile `pl_udp_dual_delay_fixed_g5`）；
    - G5 频域截窗固定在首脉冲中心（`3387 / 7483`），适配 `.1` 移动本振；
    - `trigger_delay_gate.sv` 修复了 `delay_us=1200` 导致的 66.4 ms 隔帧拦截问题，支持连续 33.2 ms 无跳帧；
    - 新增 VIO 可配置 11-bit G6 RCMC 搜索半径（`u_isar_vio/probe_out11 = isar_rcmc_search_radius[10:0]`，上电默认 `80`，范围 `0..1024`，CPI 边界随 G1 锁存，支持 `hrrp_board_arm.tcl -rcmc_radius <N>`）；
    - 布线终审（`reports/audit_fixg5_d2/PASS.json`）：`WNS = +0.032 ns`、`WHS = +0.008 ns`、`TNS/THS = 0`、`bus_skew = PASS (2.097 ns)`、`0` 严重 CDC/DRC/Methodology；
    - 32 脉冲 G6/UDP 离线回放：`32/32` 整数位移完全一致、`readout_mismatches = 0`、`aligned_corr = 0.99994`、`isar_corr = 0.99996`；
    - 配套 PS 启动 ELF 与 FSBL（`ISAR_PL_UDP_init.elf`、`fsbl_a53.elf`）已构建并上板通过。
  - **旧版兼容模式 B（`exports/dly_d3` + `exports/dly_d3_init`）**：保留动态 G5 移窗，包含 `trigger_delay_gate.sv` 修复，与旧版 `PUSH_BURST(12)` 兼容。
- **上位机中继 `repo/script/rv_hrrp_host_relay.py` 已对齐 `.1` `UDP_Jumbo_motion_2x10`**：
  - `--lo-mode step2x10` 发送 **Opcode `15`（`PUSH_MOTION`，92 B 载荷 / 108 B 总长）** 并校验 ACK Opcode `15`。RTL 固定测试向量 `motion_payload(0)` 对应 CRC `0xE53EC82C`，该输入的 **108/108 字节逐 bit 一致**。DDS 的 MATLAB 单测 `test_multilfm_burst_host.m` 使用另一组输入，对应 CRC `0x92249341`。
  - `--lo-mode burst` 发送 Opcode `12`（`PUSH_BURST`，1292 B 载荷）；
  - `--lo-relock-first` 在首帧有效 RV 到达时自动执行 `STOP(2) → CLEAR(3) → PUSH(15/12) → ARM(4)` 实现 B12 帧头锁相；
  - 发送 `.2` 前先完成 `.1` 32 行 `[0, 360000]` 范围与并发 `≤ 5` 路预校验；`sync_status()` 强校验 `config_valid = 1`。

### 3.2 `RV_ISAR_Path`（`RV_ISAR_Path` @ `2999ef4`）

- **P1-2 已完成离线开发与验证，本地未提交**。`functions/hil/hil_stream_isar_rf.m` 实现 64 GSa/s FEKO RCS 稀疏渲染与跨块相干累加，单帧 `hil_stream_composite_rf.m` 和多帧分批 `hil_run_multiframe_batch_tx.m` 共用该实现。新增 `tests/test_hil_rcs_streaming.m`，逐点误差 `3.47e-18`、分块差值 `0`，`marginEstimate` 无削波。6 套 MATLAB 离线回归**全部 PASS**。
- **移动本振 + 固定 G5 仿真链路已完成**：
  - 新增 `loTrackingMode`（`FIXED_FIRST_PULSE` / `MOVING_CONTINUOUS` / `MOVING_QUANTIZED_400MHZ`）与 `cropWindowMode`（`MOVING_VELOCITY` / `FIXED_FIRST_PULSE`），单测 `tests/test_moving_lo_fixed_window.m` 全通过；
- **UXR 示波器驱动已修复实机兼容性 Bug**：
  - `functions/hil/hil_dso_capture.m` 现兼容 Keysight UXR 对 `:SYST:ERR?` 返回纯数字（`"0"` / `"-113"`）及带逗号描述两种格式，`tests/test_hil_instrument_drivers_mock.m` **18/18 PASS**；
- **全流程实操手册已纳入本轮复核与离线接口变更**：
  - `docs/THREE_CHASSIS_END_TO_END_EXPERIMENT_GUIDE.md` 完整记录硬件物理接线（含 `AWG CH3+ -> .1 B12`、`AWG CH3- -> UXR CH2 NEG 0.4 V`）、服务器固定串口表（`COM11–15` / `COM21–24`）、SSH + PowerShell 烧录 `.3` (`count`) 与 `.2` (`HRRP`)、`.1` SD 冷启动配表、AWG 上传、闭环采 HRRP、ILA 抓取、UXR 采集及无工具箱 2D NCC 评估。

### 3.3 `MD_ZT`（`MD_ZT` @ `f27f59e`）

- **P1-3 已完成离线开发与验证，本地未提交**。`functions/md_zt_eval_measured_session.m` 从 `frame_manifest.jsonl` 按帧号与有效描述符槽展开 `step2x10` 的 32 行 `loStartSecPerPulse`，自动启用 `MOVING_QUANTIZED_400MHZ + FIXED_FIRST_PULSE`。`tipGateSearchBoundsM` 与 `tipGateRangeOffsetM` 限定锥尖搜索和谱积分的相对距离窗。`tests/test_md_zt_measured_session.m` 新增 16 帧联合回归，覆盖目标换槽、负步进和 8× 强锥底散射。4 套 `MD_ZT` 离线回归**全部 PASS**。
- 已同步基线包含的实测会话支持及回归记录：
  - 新增 `sessionInfo.captureIndex`，兼容 `hrrp_realtime_isar_viewer.py` 与独立 `hrrp_udp_receive.py` 的文件名/日志归档与冲突检测；
  - 新增 `options.rcmcSearchRadiusBins` 元数据记录；
  - 全套 MATLAB 回归 `MD_ZT_ALL_PASS`（11 帧拟合 `absErr = 1.88e-12 m/s²`、`rangeRMS = 4.18e-12 m`、`mode = H1`）。

---

## 4. AMD 实验服务器现状与固定硬件映射

- **主机**：`DESKTOP-JMVORTB`（SSH：`Exp@183.173.108.62`，10GbE 光口 `以太网 5` `QNA-UC10G1SF`：`192.168.10.100/24` MTU 9000，千兆仪器网 `以太网 6`：`192.168.1.101/24`）
- **工具路径**：
  - Vivado 2020.2：`M:\Xilinx\Vivado\2020.2\bin\vivado.bat`
  - Vitis/XSCT 2020.2：`M:\Xilinx\Vitis\2020.2\bin\xsct.bat`（`$env:XILINX_VITIS = "M:\Xilinx\Vitis\2020.2"`）
  - MATLAB：`M:\Software\Matlab2026b\bin\matlab.exe`（注意：未安装 Image Processing Toolbox，无 `normxcorr2`）
  - Python：`M:\Software\Anaconda3\python.exe`
- **已部署且 SHA-256 核验通过的服务器基线目录**（下列为原实机记录，P1-1 / P1-2 / P1-3 仍为本地工作树改动）：
  - `M:\FPGAProj\lms\47DR_ISAR_HRRP_UDP\`（含第 3.1 节四个服务器专有导出目录、两套初始化目录中的 `fsbl_a53.elf` 及基线 `repo/script/`）
  - `M:\FPGAProj\lms\DDS_MultiLFM_UDP_motion_2x10\`（`469aae6` 完整 `MATLAB/` + 实测有效 18 GHz 标定表 `build\compress_20261207_232359\chassis18_H.mat`）
  - `M:\FPGAProj\lms\count_rvudp_vio\`（`.3` 实机交付件 `myrftest_udp_vio_v1.bit/.ltx/.xsa`、`count_rvudp_vio_fsbl.elf`、`count_rvudp_vio_init.elf`、`launch_count_ps_init.tcl`、`ddmzm_bias_ctl.py`）
  - `M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\RV_ISAR_Path\`（已同步至 `2999ef4`）
  - `M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\MD_ZT\`（已同步至 `f27f59e`）
- **三板固定网络 / JTAG / 串口速查**：
  - **`.1` 信号产生**：`02:00:00:00:00:01` | `192.168.10.1:5000 <-> .100:12000` | `board_id=1` | SD 卡冷启动 | 预留 `COM31–35`
  - **`.2` 匹配滤波**：`02:00:00:00:00:02` | `192.168.10.2:5000 <-> .100:12001` | `board_id=2` | SN `47DRHRRP0002` | `COM21` (UART0 115200)、`COM23` (手动 DDMZM 偏压，切勿脚本驱动)
  - **`.3` 测速测距**：`02:00:00:00:00:03` | `192.168.10.3:5000 <-> .100:12002` | `board_id=3` | SN `47DRCOUNT001` | `COM11` (UART0 115200)、`COM13` (DDMZM 偏压 9600, `W1` 启/`S1` 停)
  - **仪器**：M8195A AWG `192.168.1.102`（`CH1` 回波 `0.5 Vpp/0 V`、`CH3+ -> .1 B12` `0.8 Vpp/+0.4 V`、`CH3- -> UXR CH2` `NEG 0.4 V`、`CH4 -> 1分2功分 -> .3/.2` `1.0 Vpp/+0.5 V`）；UXR0134A `192.168.1.100:5025`（`CH1` `.2` 拍频、`CH2` 外触发、`CH3` `.3` RV）。

---

## 5. 已在服务器上完成与复现过的实验记录

### 实验批 A：2026-12-08 旧模式（`dly_d2` + 固定本振 `PUSH_BURST(12)` + 移窗 G5）三机箱联调

- **十目标四散射点单帧与双帧外推**：
  - 数据路径：`M:\FPGAProj\lms\joint_3chassis_final_20261208_195414\`、`M:\FPGAProj\lms\exp2_zxt4_2frame_20261208\`
  - 结果：`.3` 稳定 10/10 目标检出（处理时延 `19.90 ms`，帧周期 `33.20 ms`）；`--lo-relock-first` 解决末尾脉冲缺失问题实现 `32/32` 脉冲完整；单帧与双帧外推成像均已存档并与 MATLAB 理想结果完成相关性对比与组会汇报。
- **十目标 FEKO RCS 单帧明显锥尖偏移实验**：
  - 数据路径：`M:\FPGAProj\lms\exp1_rcs10_20261208\`（上传脚本 `M:\FPGAProj\lms\upload_rcs10_awg.m`）
  - 配置：`initialAttitudeYprRad = [-3*pi/4, pi/2, 0]`，采用真值加速度 `MODEL_CA` 相位补偿（非特显点法），验证了锥尖相对 0 多普勒的理论偏移量。

### 实验批 B：2026-12-11 新模式（`fixg5_d2` + `.1` SD 卡 `PUSH_MOTION(15)` 移动本振 + VIO `rcmc_radius=250`）首次全链路复现成功

- **数据路径**：`M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\RV_ISAR_Path\results\session_live_fixg5\`。实验批 B 的完整会话为 **Git 忽略、仅存于 AMD 服务器**的实测归档，新一轮采集另建 `SESSION`。
- **运行配置**：
  - `.1` SD 卡冷启动 + 实测标定表 `chassis18_H.mat` + `setMotionCycle(1.2, 32)`；
  - `.2` `exports/fixg5_d2` + `rcmc_radius = 250` + `delay_us = 1200` + `host_params = 1` + `continuous`；
  - `.3` `myrftest_udp_vio_v1`（`samples = 240000`, `10/10` 目标检出）；
  - AWG 运行 `upload_zxt4_f0.m`（10 目标四散射点单帧连续循环），中继使用 `--lo-mode step2x10 --dt-sec 0 --lo-relock-first --range-offset-m -90 --lo-offset-us -0.095`。
- **实测核心结果**：
  - **数据完整性**：成功落盘 **`612` 帧**完整 10 目标 HRRP（每帧 `2,621,576 B`）；`frame_manifest.jsonl` 证实 `.1` 板实时接收 `lo_step_ticks_10 = [9,9,9,9,9,9,9,9,9,0]` 且 `lo_result = 0`；
  - **ILA 实测板内时延（`ila_timing.csv`）**：
    - `trigger to DDR ready` = **`32.008 ms`**
    - `DDR ready to processing start` = **`0.00017 ms`**（34 拍）
    - `processing start to MAC complete`（10 目标全流水 + 10GbE 发送）= **`28.032 ms`**（满足 `33.2 ms` 周期预算，余量 **`5.17 ms`**）
  - **10 目标全图（`256 × 1024` 含底噪）去平移 2D NCC**：
    - `Target 0..9` 依次为 `0.9328 / 0.9372 / 0.9095 / 0.9020 / 0.9190 / 0.8862 / 0.8743 / 0.9377 / 0.9227 / 0.8595`；
    - **9/10 目标多普勒零偏移（`shift_az = 0`）**；距离向整体偏心 `shift_rg = 90..312 bin`（约 `0.01–0.03 µs` 残差，导致最远 Target 9 贴近截窗边缘略低）。

---

## 6. 后续开发与实验完善待办（按优先级）

### P0（P0-1 / P0-2 / P0-3 均待上电后实机联调）

1. **P0-1 · UXR 实机回归**：服务器已同步 `2999ef4`（修复 `hil_dso_capture.m` 纯数字 `:SYST:ERR?` 解析），待在闭环下发状态下实机跑通指南第 8 节 MATLAB UXR 采集（`CH1` 33.2 ms 拍频 + `CH3` 1.2 ms RV）。
2. **P0-2 · 微调 `--lo-offset-us` 居中拍频**：按 `session_live_fixg5` 观察到的 `shift_rg = 90..312 bin`，微调 `--lo-offset-us`（约 `±0.025–0.035 µs`）消除偏心，复测全图及主瓣 ROI 2D NCC（目标全部 `> 0.95`）。
3. **P0-3 · 在新模式下补齐 RCS 与多帧微动实验**：
   - 在 `fixg5_d2` + `PUSH_MOTION(15)` 模式下复现 10 目标 FEKO RCS 单帧锥尖偏移实验，部署 P1-2 后使用指南第 5.2 节的统一上传入口，第 9 节用 `MODEL_CA` 成像。
   - 按指南第 5.3 / 7 / 10 节在同一新会话采集 ≥ 9 个物理历元（`epoch_schedule.json`），验证实测加速度拟合、模式 A 清单展开、距离门控锥尖追踪与 `MD_ZT` 的 `H0–H3` 微动识别。

### P1（离线验证状态与待归档事项）

| 项目 | 状态 | 验证记录或待交付内容 |
| --- | --- | --- |
| P1-1 · HRRP 探针与 golden 路径 | 已完成离线开发与验证，本地未提交 | 原生 `-ltx`、`-status_only` 组合、`-program` 互斥与两个 golden 脚本自动定位依赖；Python 72/72 PASS。详见 §3.1。 |
| P1-2 · FEKO RCS 流式上传 | 已完成离线开发与验证，本地未提交 | `hil_stream_isar_rf.m` 以 64 GSa/s 稀疏渲染、跨块相干累加。新增流式回归逐点误差 `3.47e-18`、分块差值 `0`、`marginEstimate` 无削波，6 套 MATLAB 回归全部 PASS。详见 §3.2。 |
| P1-3 · 模式 A 实测会话评估 | 已完成离线开发与验证，本地未提交 | 自动按有效槽展开 32 行本振起点、选择移动量化本振与固定首脉冲截窗，支持锥尖距离门和偏心。16 帧换槽、负步进与 8× 强锥底联合回归在内，4 套 MD_ZT 回归全部 PASS。详见 §3.3。 |
| P1-4 · `.1` SD 卡镜像 | 待上电核实当前镜像并归档 | `UDP_Jumbo_motion_2x10` @ `469aae6` 已有历史 `routing.rpt` / `cdc.rpt`。尚缺与当前 SD 卡 `BOOT.BIN` 明确绑定的布线报告、CDC 报告及长时拷机记录。 |

---

## 7. 给新电脑 Agent 的首轮交接提示词（可直接复制发送）

```text
请先阅读 `RV_ISAR_Path/docs/AGENT_HANDOFF_20261211.md` 与 `RV_ISAR_Path/docs/THREE_CHASSIS_END_TO_END_EXPERIMENT_GUIDE.md`，以及各仓库根目录的 `AGENTS.md` / `GEMINI.md`。

本机三个核心工作树均有已完成离线验证、尚未提交的改动。先查看 git status 和 diff，保留现有工作树与未跟踪测试文件。
1. D:\FPGAProj\47DR_ISAR_HRRP_UDP（HRRP_UDP @ d0e5897 + P1-1，根目录名有硬门禁，见 §2.1）
2. D:\MatlabProj\RV_ISAR_Path（RV_ISAR_Path @ 2999ef4 + P1-2 及 docs 修订）
3. D:\MatlabProj\MD_ZT（MD_ZT @ f27f59e + P1-3）
公共库为 D:\MatlabProj\matlab_research_lib（main @ 09dbc88）。.1 的完整检出为 D:\FPGAProj\UDP_Jumbo_motion_2x10（UDP_Jumbo_motion_2x10 @ 469aae6），子工程在 DDS_MultiLFM_UDP/。

请核对这五个目录的分支、HEAD 与工作树，按交接文档 §2.2 验证本机环境，汇报结果。待台架上电后按 §6 推进 P0-1 / P0-2 / P0-3 实机联调和 P1-4 当前 SD 卡 BOOT.BIN 的报告归档。
```
