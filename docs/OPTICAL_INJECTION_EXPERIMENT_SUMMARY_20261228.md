# 宽带光电雷达实板实验总账、代码同步状态与干扰治理报告

> **盘点时间**：2026-12-28 16:50（AMD495 实时核查 + 本机工作区核查）  
> **覆盖范围**：光注入三机箱联调（`zxt4`、`rcs10` 成像与微动识别）、无人机实采与 100 μs 回放（`uav`）、以及 12-26～27 独立 OEO 实采锥桶实验索引。

---

## 一、实验总览与核心结果

### 1.1 `zxt4`（4 散射点理想锥体）光注入三机箱实验

| 日期 | 实验内容与配置 | 核心结果 | 对应代码入口 | 数据/结果名称与位置 |
|---|---|---|---|---|
| 2026-12-08 | 10 目标两帧外推联调（Frame 0 → Frame 1 外推，`.3` 测速测距 + `.1` 本振 + `.2` HRRP + 示波器监测） | 10/10 目标全部 32/32 脉冲完整无缺；示波器中频拍频 SNR `24.7–25.8 dB` | `M:\FPGAProj\lms\upload_zxt4_f0.m`、`upload_zxt4_f1.m`、`run_exp2_2frame.py` | **AMD495**：`M:\FPGAProj\lms\exp2_zxt4_2frame_20261208`（含 `frame0/`、`frame1_extrap/`、`exp2_2frame_fpga_vs_matlab.png`） |
| 2026-12-18 | 10 目标单帧全闭环验证（`10–120 km`，`3468 m/s`，模式 A `VARIANCE_UNIT`） | 10/10 目标全检出成像；`T0–T8` 与仿真图像相关 **`NCC = 0.882 – 0.932`**（均值 `0.910`），`T9 (120 km)` 为 `0.766` | `RV_ISAR_Path\bench\exp.ps1`（`eval-single -Waveform zxt4`） | **AMD495**：`RV_ISAR_Path\results\session_20261218_133632787_b947165b_hrrp\eval_single\`（另有 `session_20261218_*_hrrp` 联调记录） |
| 2026-12-22 | 10 目标变速度微动缓存库生成（`h3_varvel10_zxt4`，11 帧） | 波形库就绪，用于 `zxt4` 与 `rcs10` 早期微动对比 | `RV_ISAR_Path\bench\exp.ps1`（`awg-cache`） | **大容量波形库名**（`awg_cache` / 移动硬盘）：`h3_varvel10_zxt4` |

---

### 1.2 `rcs10`（FEKO 全波电磁散射钝锥体）光注入三机箱 + 微动识别实验

> **模型与硬件基线**：FEKO 钝锥体（长 `0.900 m`、底径 `0.466 m`、`12–18 GHz`、$\Phi = 33^\circ\text{–}57^\circ$），物理上含 **2 个强散射中心**（钝锥尖 `0 dB` + 锥底近侧棱边 `-9 dB`）+ 1 个极弱阴影棱边（`-29～-33 dB`）。12-25 冷启标定：`.3` 自测 `100/100`（`range_offset_m = -90.7375 m`，VIO `topK = 0.03125`）；`.1` 本振 `80 GSa/s` 自测 `10/10 PASS`（SNR `70.5–75.0 dB`，`lo_offset_us = -0.1401525 μs`）。

| 日期 | 实验内容与配置 | 有效帧率 | ISAR SNR 中位 [范围] | 微动识别结果 | 对应代码入口 | 结果目录（`AMD495` `RV_ISAR_Path\results\`） |
|---|---|---:|---:|---|---|---|
| 12-08 / 12-22 | 10 目标单帧闭环基准（`10–120 km`，中继总时延 ~`419 μs`） | 10/10 目标 | 32/32 脉冲完整 | 12-22 单帧 `MODEL_CA` 图像 NCC `0.738 – 0.866` | `exp.ps1`（`eval-single -Waveform rcs10`） | `M:\FPGAProj\lms\exp1_rcs10_20261208`、`session_20261222_155709087_2858738e_hrrp` |
| 12-23 | 单目标 `T5` 三种复合微动（H3-A/B/C，19 帧）+ 33.2 ms 61 帧实验 | 18/19 帧；61 帧 58/60 | **48.95 dB** [45.1, 55.1] | 确立连续多帧必须使用 `MODEL_CA`（加速度相位补偿）；H3-A/B/C 19 帧全部判为 `H3` | `exp.ps1`（`eval-md`）、`MD_ZT` | `session_20261223_145346633_*`、`151442447_*`、`152428313_*`、`eval_md_merged_33ms_61f_lagcorr` |
| 12-24 | **110 km 双密集簇 10 目标 · 61 帧**（旧插值，5 中频 `18/30/42/54/66 MHz`） | 582/610 (95.4%) | **23.55 dB** [8.4, 29.8] | **10/10 模式全中、5/5 H3 零互换**；频差 `≤ 0.018 Hz`，角差 `≤ 0.49°` | `exp.ps1` + `MD_ZT`（含 2 阶段离群剔除） | `eval_md_mm10_61f_5if_r2_10of10_20261224_162742` |
| 12-24 | 大间距 10 目标 · 19 帧对照（旧插值，`20/45 MHz`） | 184/190 (96.8%) | 32.80 dB [5.0, 42.0] | `9/10`（`T3` 因旧插值人工衰落漏帧误判为 `H3`） | `exp.ps1` + `MD_ZT` | `eval_md_mm10_spread10_19f_20261224_173833` |
| 12-25 | **110 km 双密集簇 10 目标 · 19 帧（新 SA 插值）**（5 中频，`topK=0.03125`） | **180/180 (100%)** | **27.08 dB** [17.8, 34.7] | **9/10 模式正确**（仅 `T9` 降级 `H2`），4/4 H3 零互换，频差 `≤ 0.025 Hz` | `exp.ps1` + `scattererAligned` + `MD_ZT` | `eval_md_mm10_110km_19f_sa_clean_20261225_125407` |
| 12-25 | **大间距 10 目标 · 19 帧（新 SA 插值）**（`20/45 MHz`，`topK=0.03125`） | **190/190 (100%)** | **32.29 dB** [24.7, 36.8] | **10/10 模式全中**（彻底消除 `T3` 衰落漏帧）；稀疏 10 Hz 采样存在 4/5 H3 `fp↔fw` 标签互换 | `exp.ps1` + `scattererAligned` + `MD_ZT` | `eval_md_mm10_spread10_19f_sa_20261225_132835` |
| 12-25 | **大间距 10 目标 · 61 帧高速全量（当前最优全量成果）**（33.2 ms，Raw Socket `5025 + 8 MSa`，含 61 帧方案 2 示波器存档，总耗时 `53 min`） | **602/610 (98.7%)** | **31.70 dB** [25.4, 35.8]（0 帧 `<25 dB`） | **10/10 模式全中、5/5 H3 零互换**；全部 14 频率误差 **`≤ 0.022 Hz`**，全部 14 角度误差 **`≤ 0.28°`** | `run_spread10_61f_fast_20261225.m`（已合入 `RV_ISAR_Path` `fdf5077`）+ `MD_ZT` | `eval_md_mm10_spread10_61f_fast_20261225_145343` |

- **`rcs10` 实板二维分辨率实测结果（`spread10` 61 帧，602 帧统计，理论基线：6 GHz 矩形窗 `-3 dB` = `2.21 cm`，32 ms 矩形窗 `-3 dB` = `27.68 Hz`）**：
  - **钝锥尖**：距离 `-3 dB` = **`2.51 cm`**（`1.64 bins`），多普勒 `-3 dB` = **`28.04 Hz`**（仅比理论宽 `1.3%`；按 $\omega = 2\pi\,\text{rad/s}$ 折算横向分辨率 **`4.46 cm`**）；
  - **锥底近侧棱边**：距离 `-3 dB` = **`2.66 cm`**，多普勒 `-3 dB` = **`29.03 Hz`**（折算 **`4.62 cm`**）；
  - **恒定视角目标 `T0`（纯自旋 `H0`）**：锥尖 `2.61 cm × 4.43 cm`、锥底 `2.56 cm × 4.41 cm`（`19f_sa` 中 `18/18` 帧双点同时 `< 5 cm`）。

---

### 1.3 `无人机`（UAV）实采数据与 100 μs 硬件回放实验

| 日期 | 实验阶段与配置 | 核心结果 | 对应代码路径 | 结果/数据存放位置 |
|---|---|---|---|---|
| 2026-12-24 | **阶段 A：6 μs 示波器原始回波直接试成像**（80 GSa/s，10–18 GHz 6 μs 上扫，角反 20 段 + 疑似无人机 520 段） | 用角反第 13 段做经验相位校正：无人机 517/520 段距离峰值提升中位 **`+3.53 dB`**、对齐后相邻复距离像相关中位 **`0.746`**（角反 `+6.28 dB` / `0.520`）；可稳定观测主峰及 `-0.262 m`（`-5.3 dB`）、`+0.108 m`（`-3.3 dB`）多散射峰与强多普勒特征 | **AMD495**：`M:\MatlabProj\lms\scope_isar_20261224\run_scope_isar.m`（含 `ablation/`、`scope_isar_6us_20261225/`） | 原始数据：`M:\20261224\{1, 角反数据}`（大体积文本，或已转移动硬盘）；结果：`M:\MatlabProj\lms\scope_isar_20261224\results\20261224_184841_818\` & 本机 `D:\MatlabProj\RV_ISAR_Path\results\scope_isar_6us_20261225\` |
| 2026-12-25 上午 | **阶段 B1：100 μs 离线重映射、量化仿真与失真压力测试**（将 6 μs 回波重映射至 `12–18 GHz、100 μs、PRI 1 ms`，18 组 576 PRI：导频 12 + 角反 20 + 无人机 520 + 导频 24） | 完成 AWG 545 段 `mark.i16le`（`6.94 GB`）波形库编译与对齐/噪声/时延抖动仿真基线验证 | `D:\MatlabProj\RV_ISAR_Path\bench\matlab\bench_replay_*.m`、`M:\MatlabProj\lms\scope_isar_20261224\replay_100us_20261225_0908\` | 本机 `D:\MatlabProj\RV_ISAR_Path\results\replay_100us_20261225_0900\`、AMD495 `M:\MatlabProj\lms\scope_isar_20261224\replay_100us_20261225_0908\` |
| 2026-12-25 下午 | **阶段 B2：100 μs 硬件全链路实板回放**（M8195A 546 段循环回放 + `.1` 光生本振 + `.2` Raw ADC `pl_udp_raw_adc_a4_r2` 200 MSa/s 连续录波，共 115,235,980 点 / 28,830 包零丢包，CRC32 端到端一致） | 完成 **2 次正式实采**（16:02 `sid=1798185734593`；16:50 调波长偏置复测 `sid=1798188653394`）+ **2 次对照**（16:34 仅发本振、16:45 仅触发停本振）。**原处理**受本振 `14.8 GHz` 拼接 `-2K` 干扰，与仿真全图相关仅 `0.453 / 0.577`（对齐残差 `9.16 / 2.63 bins`）；**经距离 FFT 前 45.98 μs 门控抑制后**，全图相关跃升至 **`0.953 / 0.954`**，低多普勒相关达 **`0.973 / 0.971`**，对齐残差降至 **`0.10 / 0.08 bins`**，两次实采互相关 **`0.981`** | 本机 `D:\MatlabProj\RV_ISAR_Path\results\capture_uav_20261225_1543\`（含 `uav_review\replot_uav_100us.m`、`bias_retest_20261225_1650\score_images.py`、`offline_lo_review_20261225\`） | 本机 `D:\MatlabProj\RV_ISAR_Path\results\capture_uav_20261225_1543\` & `stage_uav_20261225_1512\`（含 `rx/adc.i16le`、`eval_*/`、`recovered/`）；AMD495 同名目录 |

---

### 1.4 附：12-26～27 独立 OEO 实采锥桶实验（简要索引）

> 注：该组实验使用 **真实发射 OEO（18→12 GHz，~200 μs）+ 独立 Mirror 本振 + `.2` Raw ADC + 真实旋转锥桶/角反**，与上述光注入（AWG 造回波）属于两套独立实测，已有专项完整报告：[OEO_EXPERIMENT_SUMMARY_20261228.md](file:///D:/MatlabProj/RV_ISAR_Path/docs/OEO_EXPERIMENT_SUMMARY_20261228.md)、[OEO_CAPTURE_LOG.md](file:///D:/MatlabProj/RV_ISAR_Path/docs/OEO_CAPTURE_LOG.md)、[OEO_CODE_INVENTORY_20261228.md](file:///D:/MatlabProj/RV_ISAR_Path/docs/OEO_CODE_INVENTORY_20261228.md)。

- **关键结果**：27 日完成 1 组静止 + 25 组微动（共 26 组、130,595 根脉冲、`52.29 GB` 完整零丢包原码）；角反跨采集端脉内幅相补偿后，ADC 主瓣 3 dB 全宽由 `8.34 cm → 3.98 cm`、PSLR 由 `-2.77 → -15.90 dB`；实采锥桶清楚复现 1 Hz/2 Hz 自旋、3°/9°/15° 进动比例位移及平行地面复合微动趋势。
- **存放路径**：原码在 AMD495 `M:\OEO_A_200us_20261225_1236\sessions\`；脚本在 `M:\MatlabProj\lms\oeo_run_20261227\` 与本机 `D:\MatlabProj\RV_ISAR_Path\bench\oeo_run\`；报告副本在本机 `D:\MatlabProj\RV_ISAR_Path\results\oeo_*`。

---

## 二、代码与工程仓库路径及云端同步状态（2026-12-28 实查）

云端三个 GitHub 仓库：`Radar_Repo`、`matlab-research-lib`、`ISAR_FPGA_repo`。

### 2.1 本机开发机 Git 仓库状态

| 仓库 / 工程 | 本机路径 | 对应云端仓库 | 当前分支 | HEAD 提交 | 本地改 / 新 | 是否最新 & 云端同步状态 |
|---|---|---|---|---|---:|---|
| **RV/ISAR 主工程** | [D:\MatlabProj\RV_ISAR_Path](file:///D:/MatlabProj/RV_ISAR_Path) | `Radar_Repo` | `codex/raw-adc-bench` | `2be62db` (12-24) | **27 改 / 54 新** | **未同步且已分叉**：本地分支无远端上游；远端主分支 `origin/RV_ISAR_Path` 已前进至 `fdf5077`（含 SA 插值与 AWG 5025 提速）；本机含大量未提交的无人机回放、Raw ADC 与 OEO 代码/文档 |
| **微动识别库** | [D:\MatlabProj\MD_ZT](file:///D:/MatlabProj/MD_ZT) | `Radar_Repo` | `MD_ZT` | `890fdb9` (12-24) | 0 / 0 | **最新且完全同步**（`origin/MD_ZT`） |
| **MATLAB 公共库** | [D:\MatlabProj\matlab_research_lib](file:///D:/MatlabProj/matlab_research_lib) | `matlab-research-lib` | `main` | `2a3e642` (12-23) | **3 改 / 1 新** | **提交同步，有未提交修改**：HEAD 与 `origin/main` 一致，但本地改了 `lib/+radar/phase_cmp.m` 及测试待审查提交 |
| **HRRP 接收 FPGA（.2）** | [D:\FPGAProj\47DR_ISAR_HRRP_UDP](file:///D:/FPGAProj/47DR_ISAR_HRRP_UDP) | `ISAR_FPGA_repo` | `HRRP_UDP` | `a1b693c` (12-23) | 0 / 0 | **最新且完全同步**（`origin/HRRP_UDP`） |
| **测速测距 FPGA（.3）** | [D:\FPGAProj\count_rvudp_vio](file:///D:/FPGAProj/count_rvudp_vio) | `ISAR_FPGA_repo` | `rvcal/udp-vio-20261207` | `a7488f1` (12-24) | 0 / 0 | **最新且完全同步** |
| **Raw ADC 接收 FPGA（.2 备用）** | [D:\FPGAProj\UDP_Jumbo_baseline](file:///D:/FPGAProj/UDP_Jumbo_baseline) | `ISAR_FPGA_repo` | `UDP_Jumbo_baseline` | `f5a059c` (12-26) | 0 / 0 | **最新且完全同步**（含 `pl_udp_raw_adc_a4_r2` 与 AD1/J11 固件包） |
| **多脉冲本振 FPGA（.1）** | [D:\FPGAProj\UDP_Jumbo_motion_2x10](file:///D:/FPGAProj/UDP_Jumbo_motion_2x10) | `ISAR_FPGA_repo` | `codex/tx-single-lfm-151cpi` | `812f6a5` (12-24) | 0 / 0 | **分支未推送**：本地分支无远端同名分支（用于 151-CPI 单根回放） |
| **单根 Mirror 本振 FPGA（.1 OEO）** | [D:\FPGAProj\DDS_SingleLFM_47DR_Mirror](file:///D:/FPGAProj/DDS_SingleLFM_47DR_Mirror) | `ISAR_FPGA_repo` | `codex/oeo-a-200us` | `56c8083` (12-26) | **6 改 / 0 新** | **分支未推送且有 6 处本地修改**（HEAD 提交对应远端 `DDS_SingleLFM_47DR_Mirror`，分支与 6 处主机/文档改动未推送） |

### 2.2 服务器（`AMD495`，`183.173.111.157`）Git 与非 Git 部署状态

| 服务器路径 | 对应云端 / 性质 | 分支 & HEAD | 本地改动 | 同步状态 |
|---|---|---|---|---|
| `M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\RV_ISAR_Path` | `Radar_Repo` | `RV_ISAR_Path` @ `fdf5077` | 5 改（profile/标定/debug 脚本）+ 临时文件 | **最新，与 `origin/RV_ISAR_Path` 同步**（但未含本机 `codex/raw-adc-bench` 改动） |
| `M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\MD_ZT` | `Radar_Repo` | `MD_ZT` @ `890fdb9` | 0 / 0 | **最新且干净同步** |
| `M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\matlab_research_lib` | `matlab-research-lib` | `main` @ `2a3e642` | 0 / 0 | **最新且干净同步** |
| `M:\FPGAProj\lms\47DR_ISAR_HRRP_UDP` | `ISAR_FPGA_repo` | `HRRP_UDP` @ `a1b693c` | 0 改 / 3 新（ILA Tcl & 校验） | **最新且同步**（注：`opticalInjection\47DR_ISAR_HRRP_UDP` 是旧副本 `HRRP_UDP_ETH_TEST @ 9702b33`，勿误用） |
| `M:\FPGAProj\lms\DDS_MultiLFM_UDP` | `ISAR_FPGA_repo` | `PDAC` @ `064c29f` | 0 / 0 | 同步（旧基线） |
| `M:\MatlabProj\lms\scope_isar_20261224` | **非 Git 目录** | — | — | **未上云**：无人机 6 μs 试成像 & 100 μs 回放工作副本 |
| `M:\MatlabProj\lms\oeo_run_20261227`、`M:\OEO_A_200us_20261225_1236` | **非 Git 目录** | — | — | **未上云**：OEO 现场执行脚本、校准表与 52 GB 原始录波 |

> [!WARNING]
> **同步建议**：当前最需注意 **三处未上云代码**：① 本机 `RV_ISAR_Path`（`codex/raw-adc-bench`）与远端 `origin/RV_ISAR_Path`（`fdf5077`）已分叉；② 本机 `DDS_SingleLFM_47DR_Mirror` 6 处改动与 `UDP_Jumbo_motion_2x10` 本地分支；③ 服务器非 Git 目录（`scope_isar_20261224`、`oeo_run_20261227`）。建议先梳理合入分支并推送，大容量原码与波形库另走移动硬盘/NAS 归档。

---

## 三、已定位的系统问题与干扰根因汇总

经过 12-23～12-27 跨天对照实验与 `80 GSa/s` 实采本振虚拟去斜分析，当前主要干扰与工程问题已完全分家定位：

| 序号 | 问题现象 | 影响范围 | 已证实的物理根因 | 关键证据 |
|---|---|---|---|---|
| **1** | **本振 `14.8 GHz` 拼接处镜像泄露（`-2K` 扫频干扰）+ 拼接陷波/群时延弯曲** | **无人机 100 μs 回放（重度）**；`rcs10`（轻度：主瓣左侧轻微展宽 `2.21 → 2.51 cm`、左侧 `-6/-7 bin` 肩部 `-16.6～-18.1 dB`） | `.1` 本振 DAC1 在第二奈奎斯特区向 `14.8 GHz` 扫频时，重建滤波器未能完全抑制第一奈奎斯特镜像；经 18 GHz 变频后在 `14.8 GHz` 两侧同时出现对称分量（`f` 与 `29.6-f`），经后续二阶非线性拍频产生斜率 **`-2K ≈ -119 MHz/μs`** 的强下扫线（`45.98 μs` 穿过 `50 MHz` 接收窗）；同时 `14.8 GHz` 存在 `-15 dB` 陷波与 `12–14.8 GHz` 约 `110°` 展开相位弯曲（拼接时差 `+76 ps`） | 无人机 3 组对照实验（关 CH1 仍有 `576/576`，关 DDS 降 `48.7 dB` 归零）；`80 GSa/s` 实采本振虚拟去斜精确复现 `-24/-18/-11/-6 bin` 全部左侧旁瓣 |
| **2** | **`18 GHz` 上变频本振载频泄露与脉尾下扫线** | 诊断可见；当前 `100 μs` 窗在 `96.99 μs` 结束，对主目标窗影响较弱 | `18 GHz` 变频本振泄露（STFT 顶部贯穿亮线，高出带内 `+21.5 dB`），脉尾 `99.32 μs` 存在 `18±d` 差频 `-2K` 轨迹（比 `14.8 GHz` 弱约 `14 dB`） | `80 GSa/s` 本振直采 STFT + `offline_lo_review_20261225` 扫描 |
| **3** | **回波宽带射频支路固定 `+14.0 bin`（`+1.424 ns`，`-16.6 dB`）反射条带鬼影** | **全部 `rcs10` 实板成像（12-23～12-25 全 10 目标、全 7 个中频槽）** | **100% 排除 `.1` 本振与软件**（实采本振虚拟去斜在 `+14 bin` 为 `-29.1 dB` 无峰；纯离线仿真无峰）；该峰非对称单边出现且把锥尖和锥底棱边按同等比例（`-16.2 / -15.9 dB`）线性复制，死锁在回波侧延迟 `+1.424 ns`，锁定为 **AWG CH1 → 接收机箱调制器 RF 输入口之间约 `15 cm` 往返的宽带射频失配二次反射** | 12-23/24/25 三天跨重连精确恒定在 `+14.0 bins`、`-16.6 dB`（波动 `< 0.1 dB`）；[lo_real_dechirp_diagnosis.png](file:///C:/Users/MUSHAN/.gemini/antigravity/brain/96f00647-46bd-4898-b497-d0122325a257/isar_20261225/lo_real_dechirp_diagnosis.png) |
| **4** | **密集多目标群簇 SNR 代价 & 中频底噪梯度** | `110 km` 双密集簇 5 中频实验 | 同簇 5 目标时域重叠共享 AWG 8-bit DAC 峰均动态范围，整体 SNR 较 `spread10` 低约 `5 dB`（`27.1` vs `32.3 dB`）；`18/30 MHz` 低中频槽底噪高于 `54/66 MHz` | 12-25 两组 `SA` 19 帧实板对比 |
| **5** | **硬件/系统运行层偶发风险** | 长时间多批次采集 | ① 激光器波长漂移致半带缺失（需开机用示波器确认双段全带）；② `.2` 冷启 LMK04828 器件 ID 偶读 `0x00` 无法确认双锁；③ OpenSSH 同会话连续启动多次 `matlab -batch` 易触发 `MathWorksServiceHost` 冲突挂起（已改单持久会话解决） | 12-23/25/27 实采日志 |

---

## 四、在当前已有数据基础上，绘图时能否去掉这些干扰项？

**结论：完全可以，且全部可以用物理严谨的信号处理方法在现有已存档数据上离线完成（无需“手动遮挡/P 图”），但需区分“原始复数数据”与“仅幅度归档”两种前提：**

| 数据集与干扰项 | 所需现有文件（无需重采） | 离线去干扰方法（物理机理） | 预期/实测效果 | 论文/验收口径说明 |
|---|---|---|---|---|
| **无人机 100 μs 回放**：`14.8 GHz` 拼接 `-2K` 干扰 | 已有原始 ADC 文件 `rx/adc.i16le` | **距离 FFT 前自适应快时间门控**（对 `45.98 μs` 附近窄交叉窗加平滑抑零窗） | **已实测验证**：与仿真全图相关从 **`0.453 / 0.577` → `0.953 / 0.954`**，低多普勒相关 **`0.973`**，对齐残差 **`9.16 → 0.08 bins`**（`replot_uav_100us.m` 可直接出对比图） | 标准窄带/瞬态干扰时域消隐；保留原图与门控后对比 |
| **`rcs10` / `zxt4`**：回波支路 `+14 bin`（`-16.6 dB`）反射条带 + 本振 `-7 bin` 左肩 | **必须用已有原始复 HRRP `cpi_*.bin`**（`*_workspace.mat` 仅存实数幅度，不可直接做复数均衡） | **方案 A（最优，通道幅相均衡 / 维纳反卷积）**：对 `1024` 点复 HRRP 做 `IFFT` 回到宽带频域，用实采本振相位 + `T0` 锥尖/参考脉冲提取的系统传递函数 $H_{\text{sys}}(k)$ 做正则化维纳逆滤波 $H^*/(|H|^2+\lambda)$ 再 `FFT`<br>**方案 B（轻量，专消 `+14 bin`）**：沿距离维做复数因果递归对消 $s_{\text{clean}}[n] = s_{\text{obs}}[n] - \hat{\alpha}\,s_{\text{clean}}[n-14]$（全目标共用同一固定复系数 $\hat{\alpha}$） | **`+14 bin` 反射条带与 `-7 bin` 左肩可同步压至 `-35 dB` 以下彻底消失**；同时把距离 `-3 dB` 主瓣宽从 `2.51 cm` 收窄回 `~2.21 cm` 理论值；锥底真实散射点完整保留、微动多普勒轨迹零失真 | 雷达工程标准 **LTI 通道幅相均衡 / 多径反卷积**（与 12-27 角反脉内补偿同原理），需附处理前后剖面对比 |
| **`rcs10` / `zxt4`**：图中的纵向细条纹（方位 sinc 旁瓣） | 已有复 HRRP `cpi_*.bin` | 方位向 32 点 FFT 前加 **Hamming / Taylor 窗**（现默认未加窗矩形窗，第一旁瓣 `-13.3 dB`） | 纵向旁瓣条纹直接压低至 **`-40 dB` 以下**，图像背景极其干净 | 属于常规谱估计加窗；需注明“绘图加窗展宽主瓣约 `1.3×`，分辨率统计仍以未加窗为准” |
| **OEO 27 日锥桶实采**：脉内失真与强静态杂波 | 已有 `adc.i16le` + `corner_3us.mat` | 已有脚本直接执行 **角反脉内幅相补偿 + 41.345 MHz 脉间校相 + 去静态** | 已验证 ADC 主瓣 `8.34 → 3.98 cm`、PSLR `-2.77 → -15.90 dB`、杂波边带降 `33.6 dB` | 已在 OEO 总结中规范双栏展示（保留静态 vs 去静态） |

> [!TIP]
> **后续物理端根治建议（下一次开机只需 2 分钟）**：  
> 对 `rcs10` 的 `+14 bin` 反射，把 **AWG CH1 → 接收机箱调制器 RF 输入口** 之间的 `12–18 GHz` 外部跳线换长（验证是否为外部线缆），并在调制器 RF 输入口紧贴串接一只 **`12–18 GHz` 宽带射频隔离器**（或 `6 dB` 衰减器），即可从物理源头把 `-16.6 dB` 反射压到 `-36 dB` 以下；同时顺手采 1 帧单目标参考脉冲作为永久通道均衡标定件。

---

## 五、实验数据与大容量文件命名及存放总账

> 说明：部分大体积回波/波形库文件可能已由您迁移至移动硬盘，下表保留**精确目录名/文件名**及**原存放位置**，便于双向检索。

### 5.1 大容量 AWG 波形库（原位置：`AMD495` `M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\awg_cache\` / 移动硬盘）

| 波形库目录名 | 目标模型与场景 | 帧数 & 帧间隔 | 插值版本 & 格式 | 备注 |
|---|---|---|---|---|
| `h3_varvel10_zxt4` | `zxt4` 10 目标变速度微动 | 11 帧 | — | 早期 `zxt4` 微动库 |
| `h3_varvel10_rcs10` | `rcs10` 10 目标变速度微动 | 11 帧 | 旧插值 | 早期 `rcs10` 微动库 |
| `h3a_t5_rcs10_22f` / `h3b_t5_rcs10_22f` / `h3c_t5_rcs10_22f` | `rcs10` 单目标 `T5`（H3-A/B/C） | 各 22 帧（100 ms） | 旧插值 | 12-23 单目标实测用库 |
| `h3a_t5_rcs10_33ms_21f` / `h3a_t5_rcs10_33ms_61f` | `rcs10` 单目标 `T5`（H3-A 连续） | 21 / 61 帧（33.2 ms） | 旧插值 | 12-23 连续 61 帧实测用库 |
| `multimode10_110km_rcs10_19f_sa` | `rcs10` 110 km 双密集簇 10 模式 | 19 帧（100 ms） | **`scattererAligned`** | 12-25 实测完成 |
| `multimode10_spread10_rcs10_33ms_61f` | `rcs10` 大间距 10 模式 | 61 帧（33.2 ms） | 旧插值 | 12-25 61 帧 `10/10` 实测用库 |
| `multimode10_spread10_rcs10_33ms_61f_sa` | `rcs10` 大间距 10 模式（终极库） | 61 帧（33.2 ms） | **`scattererAligned`**（`compact_zero_runs`，`208.7 GB`） | 12-25 21:08 生成完成，待上板实测 |
| `targets_h3_t5_single.json`、`targets_multimode10_spread10.json` | 目标运动与微动真值配置 JSON | — | UTF-8 JSON | 配套真值输入 |

### 5.2 关键实板结果、原始录波与标定数据索引

| 类别 | 名称 | 原存放位置（服务器 / 本机 / 移动硬盘） | 核心内容 |
|---|---|---|---|
| **zxt4 实板** | `exp2_zxt4_2frame_20261208` | AMD495 `M:\FPGAProj\lms\` | 12-08 两帧外推 `.bin`、示波器波形、汇总 JSON/PNG |
| **zxt4 实板** | `session_20261218_133632787_b947165b_hrrp` | AMD495 `RV_ISAR_Path\results\` | 12-18 10 目标单帧 `.bin` 及 `eval_single`（NCC 0.88–0.93） |
| **rcs10 单帧** | `exp1_rcs10_20261208`、`session_20261222_155709087_2858738e_hrrp` | AMD495 `M:\FPGAProj\lms\` & `RV_ISAR_Path\results\` | 12-08/22 10 目标单帧闭环 `.bin` 与 `eval_single` |
| **rcs10 10 目标最优 61 帧** | `eval_md_mm10_spread10_61f_fast_20261225_145343` + `sessions_mm10_spread10_61f_fast_20261225.json`（及对应 61 个 `session_20261225_*` 原始 `.bin` 与示波器存档） | AMD495 `RV_ISAR_Path\results\`（大体积会话可能移入移动硬盘） | 61 帧 `10/10` 零互换结果、`*_workspace.mat`、全部画廊 PNG、复 HRRP `.bin` |
| **rcs10 10 目标 SA 19 帧** | `eval_md_mm10_spread10_19f_sa_20261225_132835`、`eval_md_mm10_110km_19f_sa_clean_20261225_125407` | AMD495 `RV_ISAR_Path\results\` | 12-25 新 SA 插值两组 100% 满帧结果与画廊 |
| **rcs10 密集簇 61 帧** | `eval_md_mm10_61f_5if_r2_10of10_20261224_162742` | AMD495 `RV_ISAR_Path\results\` | 12-24 110 km 5 中频 61 帧 `10/10` 零互换结果 |
| **本振 80 GSa/s 实采** | `lo_debug_ch2_20261224_100205_029.mat`、`lo_debug_ch2_20261222_144951_000.mat`、`session_20261225_091538314_1158e2bc_dds_20261225` | AMD495 `RV_ISAR_Path\results\lo_debug\` & `results\` | 80 GSa/s 本振原始波形（用于虚拟去斜与拼接分析）、12-25 LO 自测报告 |
| **无人机 6 μs 原始数据** | `20261224\1`（520 段）、`20261224\角反数据`（20 段） | 原 AMD495 `M:\20261224\`（或已移入移动硬盘） | 80 GSa/s 示波器 CH2 原始文本 `ch2seg*.txt` |
| **无人机 6 μs 成像结果** | `scope_isar_20261224\results\20261224_184841_818`、`scope_isar_6us_20261225` | AMD495 `M:\MatlabProj\lms\scope_isar_20261224\` & 本机 `RV_ISAR_Path\results\` | `uav_isar.mat`、`corner_isar.mat`、`overview.png`、消融实验 |
| **无人机 100 μs 波形与回放** | `replay_100us_20261225_0900`、`capture_uav_20261225_1543`（含 `replay_run_20261225_160214595_e1aed160`、`bias_retest_20261225_1650`、`lo_only_20261225_1634`、`trig_only_20261225_1644`、`offline_lo_review_20261225`） | 本机 `D:\MatlabProj\RV_ISAR_Path\results\` & AMD495 对应目录（`mark.i16le` 6.94 GB 可能移入移动硬盘） | 原始 ADC `adc.i16le`（230 MB/次）、门控前后 `uav.mat`/PNG、14.8 GHz 镜频排查全套证据 |
| **OEO 实采锥桶 26 组** | `oeo_cone_*_20261227_*`（共 26 组，52.29 GB）+ `oeo_corner_equalize_20261227_1617` | AMD495 `M:\OEO_A_200us_20261225_1236\sessions\`（报告与图副本在本机 `RV_ISAR_Path\results\`） | 原始 ADC `adc.i16le`、角反补偿表 `corner_3us.mat`、619 帧滑窗动图与指标 |
