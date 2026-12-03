# MD_ZT · 锥体微动测量与识别

MD_ZT 从雷达回波提取锥尖和尾部散射点的慢时间轨迹，用于微动模式识别、自旋估计和多帧拟合加速度（CA）成像。项目从 `RadarProject` 的 `codex/cone-micro-motion-analysis-20261021` 分支迁入。统一入口支持七种任务，计算结果可分别交给评估与绘图脚本。

## 快速开始

在 MATLAB 中将当前目录设为本仓库根目录。以下示例只跑纯自旋模式的 64 脉冲烟测，工作区会得到 `result` 和 `scene`。

```matlab
startup_project
mdCfg = md_zt_default_config("dt_md", ...
    struct('dtMd', struct('MotionModes', "spin", 'RunProfile', "smoke")));
main
disp(result.summary)
```

也可以在函数中直接调用计算核。以下示例运行 0.2 s 的理想点场景，再从同一份结果读取宽度表和剖面图。

```matlab
startup_project
opts = struct('ca', struct('idealOnly', true, 'durationSec', 0.2), ...
    'waveform', struct('nativeWorkers', 1));
[result, scene] = md_zt_run("resolution_2d", opts);

enableSave = false;
run('code/assess_md_zt_results.m')
disp(assessTable)
figVisible = 'off';
run('code/plot_md_zt_results.m')
close(plotFigs)
```

后处理脚本按 `result.task` 选择模块，评估端还返回 `assessDetail`、`assessSavedPath`，绘图端返回 `plotSavedPaths`。需要导出时，设置 `enableSave = true` 和 `saveDir` 后运行对应脚本，默认格式为 CSV 和 PNG。未预置 `mdCfg` 时，`main` 运行单工况、11 帧的 `ca_chain` 示例。

## 目录与依赖

| 层次 | 位置 | 职责 |
|---|---|---|
| 配置与入口 | `config/md_zt_default_config.m`、`config/golden_10targets_config.json`、`main.m` | 任务预设、局部递归覆盖、波形派生量、黄金十目标记录与工作区入口 |
| 纯计算 | `functions/md_zt_build_scene.m`、`md_zt_run.m`、`md_ca_*`、`md_track_*`、`md_identify_*`、`dt_md_run.m` | 构建或复用场景，计算成像、轨迹和识别结果。统一入口返回数据，图窗和导出由调用方管理 |
| 评估与绘图 | `code/assess_md_zt_results.m`、`code/plot_md_zt_results.m`、`functions/assess/`、`functions/plot/` | 按任务汇总指标、生成图窗，按需调用共享的 `save_output_artifact` 导出 |
| 兼容入口与工具 | `experiments/`、`code/DT_MD_simulation.m` | 保留原有实验调用、检查点、结果变量和输出格式 |
| 验证与参考 | `tests/`、`docs/` | 无参回归、轨迹样本、历史技术文档和参考 CSV |

`startup_project.m` 通过 `ensure_md_zt_paths` 加载本仓目录及两项依赖。

- `matlab_research_lib/lib` 提供 `radar`、`signal`、`scatterermodel`、`plotting` 等公共算子。依次查找本地配置、环境变量 `MATLAB_RESEARCH_LIB_ROOT`、`external/matlab_research_lib`、同级仓库及 `D:\MatlabProj\matlab_research_lib`。
- `RV_ISAR_Path` 提供共享 RV/ISAR 主链路、`isarpath_*`、微动算子与文件导出函数。依次查找本地配置、环境变量 `RV_ISAR_PATH_ROOT`、同级仓库及 `D:\MatlabRepo\RV_ISAR_Path`。自定义路径可复制 `local_config_template.m` 为 `local_config.m` 后填写。

## 核心入口

下表中的任务名可直接传给 `md_zt_default_config` 或 `md_zt_run`。旧版实验函数位于 `experiments/`。

| 任务 | 计算核 | 兼容入口与主要用途 |
|---|---|---|
| `ca_chain` | `md_ca_run_chain` | `isar_chain_identify_ch1`，多帧测距拟合加速度与锥尖识别 |
| `ten_targets` | `md_ca_run_ten_targets` | `isar_multi_frame_10targets_v2`，黄金十目标成像与逐帧本振核查 |
| `resolution_2d` | `md_ca_measure_2d_resolution` | `measure_tip_2d_resolution`，距离和多普勒半功率宽度 |
| `tip_retest` | `md_track_extract_tip` | `run_isar_tip_slowtime_tracks`、`run_isar_tip_motion_retest`，锥尖轨迹提取及分组复测 |
| `tip_identify` | `md_identify_tip_mode_batch` | `identify_isar_tip_micro_motion`、`identify_isar_tip_noise_study`，H0–H3 盲识别及噪声试验 |
| `spin_identify` | `md_identify_spin_batch` | `identify_isar_spin_from_tail_points`，合成或实测四轨联合自旋识别 |
| `dt_md` | `dt_md_run` | `code/DT_MD_simulation.m`，产生旧版 `DT_MD_results` 和 `DT_MD_summary` |

同目录还保留 `run_isar_multi_point_tracks`（调用 `md_track_extract_multi_point` 提取四点轨迹）、`isar_tip_colour_overlay`（锥尖叠加图）和 `isar_grid_setup`（场景设置）。`ca_chain` 和 `ten_targets` 提供评估表，绘图脚本对这两个任务返回空句柄。

## 回归测试

在仓库根目录执行以下命令，逐项调用 `tests/test_*.m` 的无参入口。任一断言失败会在对应测试处停止。

```matlab
startup_project
files = dir(fullfile(project_root, 'tests', 'test_*.m'));
assert(numel(files) == 19)
for k = 1:numel(files)
    [~, name] = fileparts(files(k).name);
    feval(name);
    fprintf('PASS %02d/%02d %s\n', k, numel(files), name);
end
```

| 测试函数 | 验证内容 |
|---|---|
| `test_ideal_point_bench_ca` | 理想点台架的 CA 成像、逐帧审计与宽度 |
| `test_isar_ca_run_contract` | 输出目录唯一性、记录标签与读写契约 |
| `test_isar_chain_prior_isolation` | 处理先验与评分真值隔离 |
| `test_isar_cone_point_input_validation` | 单散射点输入形状校验 |
| `test_isar_cone_point_kinematics` | 锥体散射点运动学 |
| `test_isar_fractional_alignment` | 分数单元对齐与移位 |
| `test_isar_golden_lo_offsets` | 黄金十目标编号、本振偏置与起始时刻 |
| `test_isar_long_micro_motion` | 长时微动、脉内误差与距离徙动重放 |
| `test_isar_micro_motion` | 微动状态、质心平动与物理尺度 |
| `test_isar_spin_from_tail_points` | 四轨联合自旋判决 |
| `test_isar_tip_motion_mode_identification` | 锥尖模式选择与识别评分 |
| `test_isar_tip_to_coherent_ratio` | 锥尖与相干总场能量比 |
| `test_isarpath_full_chain` | 共享成像主链路 |
| `test_isarpath_native_frontend` | 原生回波前端与缓存等价性 |
| `test_isarpath_prior_phase_dense` | 全 CPI 稠密采样相位参考 |
| `test_isarpath_script_integration` | 上游实际脚本与分步调用等价性 |
| `test_md_zt_config_and_scene` | 七预设、派生量、场景复用、黄金目标与伪造先验拒绝 |
| `test_md_zt_modular_run` | 四项轻量任务的纯计算分发、脚本工作区与数值兼容 |
| `test_md_zt_plot_and_assess` | 七种任务的后处理分发、隐藏图窗及 CSV/PNG 回读 |

运行环境、验收记录与上游兼容备忘见 [handoff.md](handoff.md)。
