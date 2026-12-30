# OEO 实验工程、服务器与 Git 盘点

2026-12-28 核查。[实验结论](OEO_EXPERIMENT_SUMMARY_20261228.md) · [26 组原码路径和动图](OEO_CONE_INDEX_20261228.html) · [历次会话](OEO_CAPTURE_LOG.md)

**结论。** 发生板和接收板的正式发布基线可在 GitHub 找到，现场控制代码、校准表、结果目录内的处理脚本和原码尚未形成一套可从云端还原的版本。服务器有工作副本，GitHub 分支与服务器部署的目录用途不同。

## 1. 服务器和网络

| 名称 | 本次核验 |
|---|---|
| AMD495 管理地址 | **183.173.111.157**，SSH 用户 Exp，端口 22。本机 `C:\Users\MUSHAN\.ssh\config` 的 `Host AMD495` 已更新。使用既有主机密钥核实，严格校验下 `ssh AMD495 hostname` 返回 `DESKTOP-JMVORTB`，已读到原 M 盘实验目录 |
| 实验业务网 | AMD495 为 `192.168.10.100`，本振发生板 `192.168.10.1`，匹配滤波接收板 `192.168.10.2`。此次未动业务网、参考源、触发或板卡 |
| 仪器网 | 现场代码中 M8195A 为 `192.168.1.3`，DSOZ592A 为 `192.168.1.4`。AMD495 旧 profile 中 AwgIp、UxrIp 与这次专用脚本相反，以脚本型号和设备读回核实。此次仅核查文件，没有连接仪器 |
| 运行环境 | AMD495 的 `M:\Software\Matlab2026b\bin\matlab.exe`、`M:\Software\Anaconda3\python.exe`、`M:\Xilinx\Vivado\2020.2`、`M:\Xilinx\Vitis\2020.2`。本轮仅用脚本读取元数据与 Git |

## 2. 哪个工程实际负责什么

| 模块 | 开发机路径及入口 | 本轮用途 |
|---|---|---|
| 联调与分析 | `D:\MatlabProj\RV_ISAR_Path`。基础入口 [bench/exp.ps1](../bench/exp.ps1)、[现场说明](../bench/oeo_run/README.md)、[实验计划](OEO_EXPERIMENT_20261227.md)。另有 `bench/oeo_sync.ps1`、`bench/oeo_preview.ps1`、`bench/lib/BenchOeo.ps1`、`BenchMirror.ps1`、`bench/matlab/bench_oeo_*.m`、`bench_mirror*.m`、`code/hil_oeo_live_debug.m` | 统一入口、仪器控制、仿真和复放。部分为早期实现，具体实采以各会话脚本为准 |
| 通用脚本 | [bench/oeo_run/](../bench/oeo_run/) 内 `scope_io.py`、`scope_rf.py`、`scope_group.py`、`scope_segments.py`、`rf_batch.py`、`rf_timing.py`、`fit_amplified_lo.m`、`marker_schedule.m`、`listen_adc.m`、`capture_adc.ps1`、`cpi32.tcl`、`process_server.ps1`、`form_echo.m`、`render.py` 等 | 示波器、触发、扫频、ADC、公共成像及离线对照。服务器工作目录另有运行依赖，晚间持续录波还调用各自会话中的改版 |
| 本振 FPGA 与控制端 | `D:\FPGAProj\DDS_SingleLFM_47DR_Mirror\DDS_MultiLFM_UDP\` 下 `FPGA\fpga\rtl`、`FPGA\processor`、`MATLAB\+multilfm`、`MATLAB\run_single_lfm.m`、`MATLAB\mirror`、`docs\SINGLE_LFM.md` | 发生机箱 .1。配套发布包 `FPGA\delivery\Mirror_2020_2\47DR_Mirror_44898cad.zip` 已纳入 Git。44898cad 是包版本标识，Git 工作树当前提交见下 |
| 接收 FPGA 与 UDP 主机 | `D:\FPGAProj\UDP_Jumbo_baseline\pl_udp_raw_adc\` 下 `rtl\pl_udp_raw_adc_top.sv`、`rtl\raw_adc_capture.sv`、`raw_adc_events.sv`、`raw_adc_packetizer.sv`、`ps\`、`scripts\raw_adc_arm.tcl`、`host\raw_rx.cpp` | 匹配滤波机箱 .2。实际为 `firmware\pl_udp_raw_adc_a4_r2.zip` / `raw\release_r2`，原 ADC 通道 m00_axis，板内不做 ISAR。`pl_udp_raw_adc_ad1\` 和 `firmware\pl_udp_raw_adc_AD1_J11_server.zip` 为独立备用，未见本批切换使用 |
| 原 HRRP / ISAR 平台 | `D:\FPGAProj\47DR_ISAR_HRRP_UDP\repo`、`docs` | Raw ADC 工程参考了原平台板级、RFDC、10G 与启动设计。当前锥桶成像在主机侧完成，不能将这批结果计作完整 HRRP / ISAR RTL 上板验收 |
| MATLAB 公共库 | `D:\MatlabProj\matlab_research_lib\lib\+radar\ISAR_imaging.m`、`phase_cmp.m`。服务器同名库路径见下 | 现场 `form_full.m` 检查 `radar.ISAR_imaging` 实际加载位置，`spin_views_full.m` 调用该函数。早期支架参考试验还使用 `radar.phase_cmp` |
| 早期或对照依赖 | `D:\FPGAProj\UDP_Jumbo_motion_2x10\DDS_MultiLFM_UDP\MATLAB`、`D:\FPGAProj\count_rvudp_vio`、`D:\MatlabProj\MD_ZT` | 早期多脉冲控制、原标定、模拟/联调配置。旧 profile 仍引用相关根目录。后期单根 Mirror 客户端、Raw ADC 和 80 根滑窗另有入口，不把这些工程全部列成本轮运行依赖 |
| 历史外场参考 | `D:\MatlabProj\20251107-25年合肥外场测试\` 下 `Function\`、`数据\`、`Experiment_Init_20251107.m`、`DataProcessing_LFM.m` 等 | 旧数据 141–143 用于滑窗成像比较。该目录没有独立 Git 工作树 |

## 3. AMD495 实际部署与数据

| 路径 | 内容与版本关系 |
|---|---|
| `M:\MatlabProj\lms\oeo_run_20261227` | 公共脚本的服务器部署。根目录 **33 个执行脚本**与开发机 `bench\oeo_run` 同名脚本逐字节一致。两端 README 有差异，服务器另有 PLAN.md。这个部署目录没有 Git |
| `M:\MatlabProj\lms\oeo_run_20261227\runtime` | `+multilfm\Client.m`、`compileSingleLfm.m`、`reference`、`hil_awg_connect.m`、`hil_awg_stream_upload.m`、`raw_vio.tcl`、`raw_adc_arm.tcl` 等运行副本 |
| `M:\MatlabProj\lms\oeo_run_20261227\kit` | `mirror_beat_plan.m`、`B1_reference.mat`、`chassis18_H_ampOnly_20261226_1536.mat` 和 `lo_678_CH1_20261227_1036.mat`。后者为放大后本振补偿表，适用放大器和光路条件需复核 |
| `M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection` | 子目录 `RV_ISAR_Path`、`matlab_research_lib`、`MD_ZT`、`47DR_ISAR_HRRP_UDP` 分别是 Git 工作树。现场 profile 为 `RV_ISAR_Path\bench\profiles\amd495_default.psd1`，公共成像函数从 `matlab_research_lib\lib` 加载 |
| `M:\OEO_A_200us_20261225_1236` | 现场根目录。`site.psd1` 指向 profile、raw、sessions。`OEO_Mirror_A`、`app`、`offline` 是先前交接或部署副本。后期公共脚本已转至上表的 lms 目录 |
| `M:\OEO_A_200us_20261225_1236\raw\release_r2` | `pl_udp_raw_adc.bit/.ltx/.xsa`、`raw_adc_init.elf`、`raw_rx.exe`、`verified_r2.json`、`VERIFICATION.md` 等。父目录还保留 `pl_udp_raw_adc_a4_r2.zip` 和启动工具。已查到目录与调用路径，未对所有发布文件重做二进制一致性验收 |
| `M:\OEO_A_200us_20261225_1236\sessions` | 各次配置、录波、处理和证据的主目录。常规 ADC 原码为 `<会话目录>\s<12位编号>\rx\adc.i16le`，午间角反另套 `pair2` 至 `pair5`。示波器存为分段 word.i16le、current.i16le、NPZ 或各次原码。上述目录均非 Git 工作树 |
| `D:\MatlabProj\RV_ISAR_Path\results` | 现场结果的本机副本。保存报告、图、部分元数据、会话代码和部分早期原码。`.gitignore` 第 21 行忽略整个 `results/`。27 日 26 组锥桶原码均仅在 AMD495 查到，本机对应会话没有 adc.i16le |

### 按实际执行顺序找代码

下表每项链接都位于开发机 `RV_ISAR_Path\results`，服务器实采会话通常在 `sessions` 下同名目录。部分脚本含该次会话号、前序目录、门限和实机写入，适合复查，不宜在归档目录原地重跑。

| 环节 | 可定位的入口或产物 |
|---|---|
| Mirror 单根交接 | [交接说明](../results/mirror_single_lfm_handoff_20261226/README.md)、[打包件](../results/mirror_single_lfm_handoff_20261226.zip)、[计划生成](../results/mirror_single_lfm_handoff_20261226/mirror_beat_plan.m)。交接默认值与末次实采参数不同 |
| AWG 恢复与触发 | [首次 CH3](../results/oeo_tx_trigger_20261227_0954/stage_trigger.py)、[100 MHz 与组触发](../results/oeo_lo_restore_20261227_1518/sine_and_markers.py)、[组周期核验](../results/oeo_lo_restore_20261227_1518/verify_group.m) |
| OEO 与本振 | [直出采集](../results/oeo_tx_direct_20261227_1549/pair_capture.py)、[脉间相位](../results/oeo_tx_direct_20261227_1549/phase_analysis.py)、[放大后本振拟合](../results/oeo_lo_678_laser_20261227_1033/fit_check.m)、[本振补偿表](../results/oeo_lo_678_laser_20261227_1033/lo_678_CH1_20261227_1036.mat)、[发生板重载](../results/oeo_lo_ant_20261227_1557/boot.tcl)、[斜率与时延配置](../results/oeo_lo_ant_20261227_1557/antenna_lo.m)。同目录 image 下有波形 bit 和配套启动 ELF |
| 角反和接收 | [午间 CH1 与 ADC](../results/oeo_corner5_20261227_1049/measurement.md)、[脉内估计](../results/oeo_corner_equalize_20261227_1617/equalize.py)、[ADC 复核](../results/oeo_corner_equalize_20261227_1617/adc_transfer.py)、[角反补偿表](../results/oeo_corner_equalize_20261227_1617/corner_3us.mat)。这张表用于接收后处理，和 kit 中的本振预补偿用途不同 |
| 示波器备用与离线分析 | [分段采集](../results/oeo_scope_segment32_20261226_2136/segments.py)、[分段回读](../results/oeo_scope_segment32_20261226_2136/bulk.py)、[CH1 成像](../results/oeo_scope_segment32_20261226_2136/form_ch1_cpi.m)、[窄带对消](../results/oeo_blocked_cancel_20261226_1856/cancel.py)、[滑窗对照](../results/oeo_sliding_20261227_0019/README.md)、[静态参考补偿](../results/oeo_intrapulse_20261227_0039/README.md) |

**最后一组回放索引。** [19:15 实测目录](../results/oeo_cone_spin1_p05_9deg_s05_0to15deg_horizontal_20261227_1914/)对应 `s261227191401`。复核该目录顶层及 adc_tools 中的 24 个脚本和 1 份报告，本机与服务器逐字节一致。没有比较所有表、GIF、原码或其他历史会话的字节内容。

| 环节 | 同一会话内文件 |
|---|---|
| 保持本振、布防和收包 | [hold_second.m](../results/oeo_cone_spin1_p05_9deg_s05_0to15deg_horizontal_20261227_1914/hold_second.m) → `listen_hold.m`，核对 `live04.mat` 和 `verify_stopped_table.m`。[adc_tools/capture_adc.ps1](../results/oeo_cone_spin1_p05_9deg_s05_0to15deg_horizontal_20261227_1914/adc_tools/capture_adc.ps1) 调用同级 `cpi32.tcl`、runtime 的 Tcl 与 release_r2 的 `raw_rx.exe` |
| 时间轴和质量 | [timing.py](../results/oeo_cone_spin1_p05_9deg_s05_0to15deg_horizontal_20261227_1914/timing.py)、`check_last.py`、`edge_audit.py`、`edge_influence.py`。对照 `transients.json`、`pulses.json`、`markers/audit.json`、`s261227191401/board.log`、`rx.out`、`rx/capture.json` |
| 脉压与成像 | [profiles.py](../results/oeo_cone_spin1_p05_9deg_s05_0to15deg_horizontal_20261227_1914/profiles.py)、`corner_3us.mat`、`prepare_moving.py`、[form_full.m](../results/oeo_cone_spin1_p05_9deg_s05_0to15deg_horizontal_20261227_1914/form_full.m)、`spin_views_full.m`、`render_full.py`。逐帧清单 `full_frame_index.csv` |
| 运动与对照 | `full_overview.py`、`motion_compare.py`、`prediction.py`、`far_centroid.py`、`all_doppler.py`、`angle_compare.py`、[precession_swing.py](../results/oeo_cone_spin1_p05_9deg_s05_0to15deg_horizontal_20261227_1914/precession_swing.py)。跨组统计依赖之前的录波和派生数组 |

## 4. Git 与云端同步

GitHub 远端为 [Radar_Repo](https://github.com/ragiko0104/Radar_Repo)、[ISAR_FPGA_repo](https://github.com/ragiko0104/ISAR_FPGA_repo) 和 [matlab-research-lib](https://github.com/ragiko0104/matlab-research-lib)。本机用 HTTPS，服务器的 Git 工作树使用同名 GitHub SSH 地址。本次从开发机直接读远端公布的分支头，分别返回 3、14、2 个分支。服务器侧未直接读到远端列表，以下服务器状态取其本地 HEAD 与开发机实时查询的同一远端完整提交号逐一比对。

“改 / 新”分别为有改动的受控文件数和未跟踪文件数，统计不含忽略文件，时间在写入本次三份报告之前。表中提交号展示前十位。“一致”只覆盖标明分支的已提交内容，不证明原码、未提交工作区、忽略文件或其他备份已上云。没有检查个人网盘或未披露的备份。

### 开发机 Git 工作树

| 工作树 | GitHub 仓库 | 本地分支 | HEAD | 改 / 新 | 云端核对 |
|---|---|---|---|---:|---|
| `D:\MatlabProj\RV_ISAR_Path` | Radar_Repo | `codex/raw-adc-bench` | `2be62db8f6` | 27 / 84 | 无同名分支，无匹配分支头，有本地文件待审 |
| `D:\MatlabProj\matlab_research_lib` | matlab-research-lib | `main` | `2a3e6425f0` | 3 / 1 | 同名分支一致，有本地文件待审 |
| `D:\MatlabProj\MD_ZT` | Radar_Repo | `MD_ZT` | `890fdb9881` | 0 / 0 | 同名分支一致 |
| `D:\MatlabProj\ISAR_FPGA_repo` | ISAR_FPGA_repo | `main` | `33e4dc91f8` | 0 / 0 | 同名分支一致 |
| `D:\FPGAProj\47DR_ISAR_HRRP_UDP` | ISAR_FPGA_repo | `HRRP_UDP` | `a1b693c93a` | 0 / 0 | 同名分支一致 |
| `D:\FPGAProj\DDS_SingleLFM_47DR_Mirror` | ISAR_FPGA_repo | `codex/oeo-a-200us` | `56c8083090` | 6 / 0 | 提交对应 DDS_SingleLFM_47DR_Mirror，本分支未发布，有本地文件待审 |
| `D:\FPGAProj\UDP_Jumbo_motion_2x10` | ISAR_FPGA_repo | `codex/tx-single-lfm-151cpi` | `812f6a544c` | 0 / 0 | 无同名分支，无匹配分支头 |
| `D:\FPGAProj\count_rvudp_vio` | ISAR_FPGA_repo | `rvcal/udp-vio-20261207` | `a7488f1ff3` | 0 / 0 | 同名分支一致 |
| `D:\FPGAProj\UDP_Jumbo_baseline` | ISAR_FPGA_repo | `UDP_Jumbo_baseline` | `f5a059c3e3` | 0 / 0 | 同名分支一致 |

- **RV_ISAR_Path。** 当前工作分支没有上游，也没有远端同名分支。与已核实的远端 `RV_ISAR_Path` 头 `fdf5077f50` 比较，开发分支独有 1 个提交，远端独有 2 个提交。两边已分叉，不能用简单覆盖处理。`bench/exp.ps1`、`bench/lib/BenchRaw.ps1`、profile 等已改。`bench/oeo_run/`、`BenchOeo.ps1`、`BenchMirror.ps1`、`bench/matlab/bench_oeo*.m`、`docs/OEO_CAPTURE_LOG.md` 等处于未跟踪状态。此文、总报告与 HTML 也是新增本地文件。
- **Mirror。** 当前提交和远端 `DDS_SingleLFM_47DR_Mirror` 一致，当前工作分支没有同名远端。六处本地修改为 `MATLAB/+multilfm/compileSingleLfm.m`、`MATLAB/run_single_lfm.m`、`MATLAB/test_single_lfm_host.m`、`MATLAB/test_udp_loopback.py`、`docs/SINGLE_LFM.md` 和顶层 `README.md`，前五项相对于 `DDS_MultiLFM_UDP`。
- **UDP_Jumbo_baseline。** 原通道工程和发布件由提交 `0c30a3a` 引入，AD1/J11 备用由 `f5a059c` 引入。两个固件压缩包都在 Git 跟踪列表中。现场会话的主机脚本和运行文件仍需单独保留。
- **公共库。** 本机 `lib/+radar/phase_cmp.m`、API 索引、现有对齐测试有修改，新增 `tests/test_radar/test_phase_cmp.m`。服务器该库工作树干净。复现以实采处理时使用的服务器版为起点。
- **旧多脉冲开发。** 同名开发分支在远端未找到，也没有分支头等于该本机提交。远端 `UDP_Jumbo_motion_2x10` 头为 `0a82560343`，与本机缓存不同，未按过期缓存计算领先数。没有同名分支并不排除历史提交曾被其他分支合并。

### 服务器 Git 工作树

| 工作树 | GitHub 仓库 | 本地分支 | HEAD | 改 / 新 | 云端核对 |
|---|---|---|---|---:|---|
| `M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\RV_ISAR_Path` | Radar_Repo | `RV_ISAR_Path` | `fdf5077f50` | 5 / 19 | 同名分支一致，有本地文件待审 |
| `M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\matlab_research_lib` | matlab-research-lib | `main` | `2a3e6425f0` | 0 / 0 | 同名分支一致 |
| `M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\MD_ZT` | Radar_Repo | `MD_ZT` | `890fdb9881` | 0 / 0 | 同名分支一致 |
| `M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\47DR_ISAR_HRRP_UDP` | ISAR_FPGA_repo | `HRRP_UDP_ETH_TEST` | `9702b3325d` | 0 / 0 | 同名分支一致 |
| `M:\FPGAProj\lms\47DR_ISAR_HRRP_UDP` | ISAR_FPGA_repo | `HRRP_UDP` | `a1b693c93a` | 0 / 3 | 同名分支一致，有本地文件待审 |
| `M:\FPGAProj\lms\DDS_MultiLFM_UDP` | ISAR_FPGA_repo | `PDAC` | `064c29fe7f` | 0 / 0 | 同名分支一致 |

另查 `M:\FPGAProj\lms\DDS_MultiLFM_UDP_motion_2x10`、`M:\FPGAProj\lms\pl_udp_raw_adc_tests`，均未检测到 Git 工作树。`M:\MatlabProj\lms\oeo_run_20261227` 和 `M:\OEO_A_200us_20261225_1236` 是部署和会话目录。不能靠更新服务器的 `RV_ISAR_Path` Git 仓库自动恢复上述目录。

## 5. 建议保存的最小集合

1. 优先单独备份服务器锥桶原码和角反参考，连同 `capture.json`、事件、板端与接收日志、`live04.mat`、两级校准表、触发与脉冲参数、人工运动标签一并保存。只保存 GIF 无法复算。
2. 将通用脚本和当前会话的采集、脉压、绘图、校时、轨迹分析入口整理到版本库内，保留各次配置差异。记录 runtime、kit 依赖与板卡发布版本，用一组静止和一组运动数据回放验证。
3. 单独审查 RV 分叉、Mirror 六处改动和公共库差异。确认哪些改动属于本次实验后分别提交，显式选远端分支。体量较大的原码另做数据备份，版本库保留索引与复现实验用的小型输入。

本轮只做只读 Git 查询。未执行提交、拉取、推送、云端上传或服务器重部署。SSH 管理地址更新与实验文档写入已完成。
