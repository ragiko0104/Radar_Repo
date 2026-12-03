# AGENTS.md

本文件为项目共享开发规范，适用于在本仓库工作的 AI 编程助手（Codex / Antigravity 等）。

## 1. 代码风格与函数格式规范

- **文件与函数命名**
  - 函数名与 `.m` 文件名严格一致，使用 `snake_case`（如 `isar_cone_point_kinematics.m`、`isar_identify_tip_mode.m`）。
  - 一个 `.m` 函数文件只包含一个主函数；仅本文件使用的辅助逻辑可放在文件末尾作为局部函数（local function）。
  - 变量名与结构体字段优先使用 `camelCase`（如 `simCfg`、`pulseTime`），物理量尽量带明确单位或坐标系后缀（如 `Sec`、`M`、`Deg`、`Radps`、`_I`）。
- **函数注释头（支持 `help` 检索）**
  - 函数定义行后紧跟标准 H1 行：`%FUNCTION_NAME 一句话功能说明。`
  - 随后分段写清：**功能说明**、**输入参数**（维度、类型、单位、可选参数默认值）、**输出参数**（维度、类型、单位）。示例：
    ```matlab
    function [out1, out2] = example_func(in1, cfg)
    %EXAMPLE_FUNC 一句话说明函数用途。
    %
    % 功能说明：
    %   简述算法流程或模式分支。
    %
    % 输入参数：
    %   in1 - Na×Nr complex double，输入矩阵说明
    %   cfg - 1×1 struct，参数配置结构体
    %
    % 输出参数：
    %   out1 - Na×Nr complex double，输出矩阵说明
    %   out2 - Na×1 double，辅助输出 (单位)
    ```
- **实现与健壮性**
  - 可选参数使用 `nargin` 判空并赋默认值；对关键输入维度、类型或物理合法性做显式 `assert` / `error` 校验，避免静默错误。
  - 优先使用 MATLAB 矢量化运算，减少不必要的深层循环与逻辑重复。
  - **可复用函数严禁副作用**：函数内不得调用 `clear all`、`close all`、`clc`、`cd` 或修改全局路径（`startup_project` / `ensure_md_zt_paths` 等初始化函数及 `experiments/` 独立脚本除外）。
  - 文件编码统一使用 **UTF-8（无 BOM）**。

## 2. 优先复用公共库（禁止重复造轮子）

- **底层算子优先复用 `matlab_research_lib/lib`**
  - 新增或修改信号处理、雷达成像与建模代码前，**必须先检查 `matlab_research_lib/lib` 是否已有对应实现**，优先直接调用其包命名空间函数，禁止在当前仓库重写已有底层算子：
    - `+radar`：CFAR、距离徙动对齐（如 `radar.range_migration_alignment`）、本地参考去斜、LFM 回波合成（`radar.echo_generate_target_lfm`）、相位/多普勒补偿、质量评估等；
    - `+scatterermodel` / `+uavmodel`：散射体、微动模型（如 `scatterermodel.createConicalMicroMotion`）与 UAV 目标模型；
    - `+signal` / `+fpga` / `+tcp` / `+plotting` / `+utils`：对应领域的通用工具与算子。
- **工程层接口复用**
  - 共享的 RV + ISAR 主链路与 `isarpath_*`、`isar_apply_micro_motion` 等算子位于 `RV_ISAR_Path`，**不得将共享函数复制回 `MD_ZT` 仓库**。
