# RV_ISAR_Path

本分支（`RV_ISAR_Path`）为从原 `RadarProject` 清洗并升级而来的**测距测速（RV）+ 模块化 ISAR 成像基础链路**，作为 `Radar_Repo` 中共享的 RV/ISAR 唯一代码源（Single Source of Truth）：

- 已将**仿真参数、目标个数、目标运动参数、目标散射体模型、波形参数与各类开关**全部抽离到独立的 `config/rv_isar_default_config.m`，在 `fullpath` 外部通过 `simCfg.switches.runMode` 即可灵活控制只跑 `"rv"`、只跑 `"isar"` 或 `"both"`；
- 软件仿真与 M8195A/UXR 半实物测试共用 RV/ISAR 后端、评估和绘图函数。底层算子来自 [`matlab-research-lib`](https://github.com/ragiko0104/matlab-research-lib)。
- 已同步合入向后兼容的模块化 `isarpath_*` 算子层，供 `MD_ZT` 分支直接复用。

## 依赖配置（`matlab_research_lib`）

`startup_project.m` 按以下优先级自动定位 `matlab_research_lib/lib`：
1. `local_config.m` 或当前工作区变量 `MATLAB_RESEARCH_LIB_ROOT`
2. 环境变量 `MATLAB_RESEARCH_LIB_ROOT`
3. 工程内 `external/matlab_research_lib/lib`
4. 同级目录 `../matlab_research_lib/lib`
5. 默认本机路径 `D:\MatlabProj\matlab_research_lib\lib`

如需自定义路径，复制 `local_config_template.m` 为 `local_config.m` 并修改 `MATLAB_RESEARCH_LIB_ROOT` 即可。

## 目录结构

```text
RV_ISAR_Path/
├── startup_project.m                              # 路径初始化与公共库定位
├── local_config_template.m                        # 本机路径覆盖模板
├── main.m                                         # 外部参数配置与运行总入口
├── config/
│   ├── hil_default_config.m                       # HIL 时钟、波形、仪器连接、时延与本振模式
│   └── rv_isar_default_config.m                   # 独立参数/目标/散射体/波形/开关配置模板
├── code/
│   ├── hil_run_awg_tx.m                           # M8195A 分块发射
│   ├── hil_run_dso_rx.m                           # UXR 单通道分块采集
│   ├── hil_run_process_assess.m                   # 实采处理、评估和绘图
│   ├── multiuav_iasr_fullpath.m                   # 纯执行调度脚本（读取外部 simCfg）
│   ├── multiuav_rvpath.m                          # 六段 LFM 测距测速链路（固定 fastTimeExact，全 lib 驱动）
│   └── multiuav_isarpath.m                        # 模块化宽带去斜 ISAR 成像与质量评估链路（全 lib 驱动）
├── functions/
│   ├── hil/                                      # 波形规划与生成、SCPI 驱动、实采预处理和两个后端入口
│   ├── assess/、plot/                             # 软件和 HIL 共用的评估及绘图函数
│   ├── isarpath_*.m                               # 共享 ISARpath 模块化算子
│   ├── isar_physical_fractional_shift.m           # 物理原点分数循环移位
│   ├── isar_apply_micro_motion.m                  # 微动姿态接入（封装 scatterermodel.createConicalMicroMotion）
│   ├── isar_rigid_micro_motion_state.m            # 刚体微动矢量化状态解算
│   ├── isar_cross_range_geometry.m                # 局部 LOS 有效转动率与横向定标
│   └── run_uav_existing_pipeline.m                # 透传至 uavmodel.scenarios.runExistingRadarPipeline
├── docs/
│   └── fullpath_rv_gate_formula.md                # 六段 LFM SNR/SINR 一致性门限推导与配置说明
└── tests/
    ├── test_hil_waveform_streams.m                # 分块、重采样、同步位及 RF 参考
    ├── test_hil_instrument_drivers_mock.m         # 两台仪器的 SCPI、字节定标与异常处理
    ├── test_hil_end_to_end_loopback.m             # 实际上传字节至距速、图像和三步脚本
    ├── test_rv_isar_scene_and_run.m
    ├── test_rvpath_modular.m
    ├── test_isarpath_modular.m
    ├── test_plot_and_assess_modules.m
    ├── test_rvcal_fpga_alignment.m                # CFAR/Top-K 阈值与零基时延回归测试
    ├── test_legacy_four_scatterer_unification.m   # 四点模型几何与 LOS 投影一致性测试
    └── test_rv_isar_fullpath_smoke.m              # 外部 simCfg 三种 runMode("rv"/"isar"/"both") 回归测试
```

## 快速开始

### 方式 1：直接编辑并运行 `main.m`
在 `main.m` 中修改 `simCfg.switches.runMode`（`"rv"` / `"isar"` / `"both"`）、目标参数、散射体模型或波形参数后直接运行 `main`。

### 方式 2：在任意外部脚本中构造 `simCfg` 并调用 `fullpath`

```matlab
startup_project
simCfg = rv_isar_default_config();

% 选择仅跑 RV_path、仅跑 ISAR_path，或两者串联
simCfg.switches.runMode = "both";          % "rv" | "isar" | "both"

% 配置目标个数、运动参数与散射体模型
simCfg.targets.targetIndices = [1 2];      % 或直接指定 simCfg.targets.R0 / v_Mach / a_g
simCfg.scatterer.modelTypes  = "legacyDisk";

% 配置波形与成像选项（仅 ISAR 支持 stopAndGo）
simCfg.isar.Na       = 32;
simCfg.isar.echoMode = "fastTimeExact";

run("code/multiuav_iasr_fullpath.m")
```

### ISAR 特显点相位补偿

```matlab
simCfg.isar.postprocess.phaseCompensationMode = "VARIANCE_UNIT";
simCfg.isar.postprocess.phaseMinPowerDb = -6;
```

`phaseMinPowerDb` 是每个目标内相对最强距离格的慢时间平均功率下限，取有限非正 dB 值。
默认 −6 dB 约为最强功率的 25.1%，−12 dB 放宽筛选，0 dB 只保留并列最强格。
候选格每个脉冲的幅度均须非零。仅在前一格也合格时对两格归一化方差取平均，首格使用自身得分。
`phaseThreshold` 仍为方差诊断门限，超限时仍补偿。没有合格格时保留原信号并记录 `NONE_INVALID_REFERENCE`。

在 `isarRes.post.phaseReferenceDiagnostics{k}` 查看 `referenceBin`（从 1 起）、`referencePowerDb`、
`candidateCount`、`minNormVar` 和 `varianceThresholdExceeded`。离线 HRRP-UDP 和拍频调试脚本也可设置
工作区变量 `phaseMinPowerDb`。本功能需使用同步更新的 `matlab_research_lib`。

## M8195A / UXR 半实物测试

| `hilCfg.tx.waveformType` | M8195A CH1 内容 | UXR CH1 应采集的信号 |
|---|---|---|
| `rv_rf` | 六段 LFM 实射频回波 | 接收机下变频后的实基带 |
| `isar_rf` | 宽带 LFM 实射频回波 | 台架本振去斜后的单路总拍频 |
| `rv_bb_200m` | 200 MSa/s 软件复基带的实部，经 320 倍插值 | 基带，可直接连线回环 |
| `isar_if_200m` | 200 MSa/s 软件总拍频的实部，经 320 倍插值 | 拍频，可直接连线回环 |

32 GB 主机按 `hil_plan_waveforms` 的计划逐块生成 64 GSa/s 样本。RF 流按需合成，200 MSa/s 流用带边界护卫点的原生重采样。默认源块为 16,384,000 点，SCPI 子块为 512,000 点，整段对齐 256 点。CH1 为有符号 8-bit DAC，启用 Marker 时每个样本打包为 16 位，低字节为模拟量。默认 CH3 标记帧头，CH4 标记 PRI。全程无需落盘大波形。计划中的 `estimatedPeakRamMB` 估计流式工作数组，MATLAB、本地场景和可选黄金参考另占内存。

### 三步实采

在仓库根目录的 MATLAB 工作区运行下例。实机使用 Instrument Control Toolbox 的 VISA 接口，重采样与默认解析化使用 Signal Processing Toolbox。将 CH3 帧同步接至 UXR 外触发，CH1 接入上表对应的信号。

```matlab
startup_project
hilCfg = hil_default_config();
hilCfg.tx.waveformType = "rv_bb_200m";
hilCfg.simCfg.targets.targetIndices = [1 2];
hilCfg.awg.ipAddress = "169.254.213.173";   % 按台架修改，非空 visaAddress 优先
hilCfg.awg.markerMode = "ch3_ch4";          % "ch3" 或 "none" 也可用
hilCfg.dso.ipAddress = "169.254.0.10";
hilCfg.dso.channel = 1;
hilCfg.dso.sampleRateHz = 1e9;              % 或 200e6
hilCfg.dso.triggerSource = "EXT";           % 驱动映射为 AUX
hilCfg.rx.hardwareDelaySec = 0;             % 填入实测固定延迟，正值表示信号滞后
hil_run_awg_tx                             % scene、txStreamPlan、awgUploadInfo
enableSaveCapture = false;
hil_run_dso_rx                             % dsoCapture
doAssess = true; doPlot = true; enableSave = false; figVisible = 'on';
hil_run_process_assess                     % result、hilTables、hilFigures
```

两个仪器的 `useMock` 独立，默认均为 `false`。无硬件时可直接运行下面的 HIL 回归。手动使用 DSO Mock 时提供 `mockWaveform.voltageV` 和对应采样时标，两台 Mock 的模拟量由闭环测试连接。上传小段的字节可从 `awgUploadInfo.mockSnapshot.segmentBytes` 查看。对于 200 MSa/s 源，设置 `keepGoldenRef = true` 会保留软件结果 `goldenRef`。

处理入口默认评估并在命令行显示表格。设置 `figVisible = 'off'` 可在绘图或保存后自动关闭本次图窗。设置 `enableSave = true` 将表和图写入 `saveDir`（默认 `results/hil`）。采集另有 `enableSaveCapture` 和 `captureSavePath`。回放时将 `captureMatPath` 指向含 `capture` 或 `dsoCapture` 的 MAT 文件，并复用当次场景、波形和本振配置。非空文件路径优先，可设为 `""` 恢复处理工作区数据。

### 时间零点与 ISAR 本振

- 默认把采集首点视为触发零点。有预触发或非零水平位置时，设置 `useTimeOrigin = true` 使用 UXR 波形头的首点时刻。帧头在采集网格中的位置为 `(hardwareDelaySec - timeOriginSec) * 200e6`，支持小数样本。记录窗越过采集边界的点数见 `hilPreprocess.paddedSamples`。整个 PRI 的记录窗缺失时报告脉冲编号。
- `multi_lo` 按逐目标时延和带符号频偏从同一总拍频开窗。`shared_lo` 优先取 `rx.sharedLoStartSec`，其次用 `rx.sharedBeatOffsetHz` 和首目标先验反算，最后回退到首目标场景本振。每个有效偏置必须满足 `abs(beatOffsetHz) < 100e6`。有重叠时域窗的目标还需在正频折叠后的截取带内可分辨。
- `isar_if_200m` 的共享本振回环可用 `hilCfg.simCfg.targets.R0 = [10050;10080]`、`hilCfg.rx.loMode = "shared_lo"` 和 `hilCfg.rx.sharedBeatOffsetHz = 20e6`。默认斜率下两目标相差 12 MHz。改变场景后重新运行发射入口。对于 `isar_rf`，硬件去斜本振须与接收配置一致。可在 `result.isar.hilLoInfo` 查看两列逐目标生效值。

## 运行回归测试

共 10 个测试文件。原有 7 个脚本按完整文件执行，3 个 HIL 文件使用 MATLAB 单元测试框架。仅验收 HIL 时运行下方最后两行即可。

```matlab
run("tests/test_rvcal_fpga_alignment.m")
run("tests/test_legacy_four_scatterer_unification.m")
run("tests/test_rv_isar_fullpath_smoke.m")
run("tests/test_rv_isar_scene_and_run.m")
run("tests/test_rvpath_modular.m")
run("tests/test_isarpath_modular.m")
run("tests/test_plot_and_assess_modules.m")
r = runtests(["tests/test_hil_waveform_streams.m", "tests/test_hil_instrument_drivers_mock.m", "tests/test_hil_end_to_end_loopback.m"]);
disp(table(r)); assertSuccess(r);
```
