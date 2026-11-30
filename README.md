# Sat_BP · AMD 495 小窗 BP PRIOR 回放

本分支用 AMD 集显回放 12 s 合成 ADC 数据，采集期间分批完成十个目标的前端处理和 BP PRIOR 反投影，最后将十幅复图读回 CPU。C# 主程序通过 OpenCL 执行计算。输入预生成和成像质量评分可在其他机器上完成。

| 目录 | 内容 |
| --- | --- |
| `body_only_rd_12s` | 三种无翼板点模型，常规舱体 8 点，固定机械臂舱体 12 点，紧凑舱体 8 点 |
| `amd495_front_bp` | 生成基础场景描述的 MATLAB 入口 `make_scene.m` |
| `amd495_smallwindow` | 小窗输入准备、OpenCL 前端和 BP 核、C# 回放与计时、Python 峰值和半功率宽度评分 |

固定场景含 8 个常规舱体、1 个带臂舱体、1 个紧凑舱体，共 84 个散射点。每幅图 601 × 601 像素，方位间隔 6 mm，距离间隔 4 mm。每 100 ms 刷新准确的仿真距离和速度。BP PRIOR 使用 H10/D2、K=0。一个 CPI 包含 1200 个脉冲，分 120 批处理。

## 用已有输入回放

在 Windows x64 工作站上安装支持双精度计算的 AMD OpenCL 图形驱动。构建脚本使用 .NET Framework 4.x 自带的 x64 C# 编译器。把小窗版本的 `scene.bin` 和 `true10_shared_adc.bin` 放进 `amd495_smallwindow`。配套的 `phantom_points.csv` 用于事后评分。ADC 为单路 int16 文件，大小应恰好为 4,800,000,000 字节。

从分支根目录打开 PowerShell，运行

```powershell
Set-Location .\amd495_smallwindow
.\build495.ps1
.\Port495.exe . bp one_cpi
```

`bp` 模式每 1 ms 发布一个输入块。工作站回放无需 MATLAB。输出保存在 `one_cpi`，已有运行记录时程序会退出，重新运行前请另存原结果。使用安装了 NumPy、SciPy 和 pandas 的 Python 进行评分

```powershell
python summarize.py
python report.py
```

主时延指标从末个 ADC 块实际发布起算，到十幅复图全部读回 CPU 为止。每次运行产生一个 POST-CPI 样本。评分在原图坐标上做一对一散射点关联，检查两个方向的 −3 dB 全宽。

## 从头生成合成输入

准备机需要已有的 RadarProject 仿真代码、配套的 matlab_research_lib、MATLAB、Parallel Computing Toolbox，以及可运行原回波生成器的 NVIDIA GPU。环境变量 `RADARPROJECT_ROOT` 和 `MATLAB_RESEARCH_LIB_ROOT` 分别指向两个仓库的根目录。前者应包含 `code/satellite_true_10target_FDM/true10_setup.m`，后者应包含 `lib`。

在本分支根目录启动 MATLAB，运行

```matlab
branchRoot = pwd;
addpath(fullfile(branchRoot, 'amd495_front_bp'));
addpath(fullfile(branchRoot, 'amd495_smallwindow'));
make_scene
prepare_phantoms
```

第一步生成基础描述，第二步输出小窗回放的三个输入文件，均位于 `amd495_smallwindow`。向 495 复制时，请使用这个目录里的 `scene.bin`。Git 分支只分发源码和运行说明。
