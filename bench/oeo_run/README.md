# OEO 采集与成像入口

本目录存放程序。每次采集在独立的空工作目录运行，设置快照、原码、诊断和图像随会话归档。台账见 [OEO_CAPTURE_LOG](../../docs/OEO_CAPTURE_LOG.md)，判据见 [12 月 27 日预案](../../docs/OEO_EXPERIMENT_20261227.md)。离线包内另附 PLAN.md 和原 B 表 kit。示例分步执行，含有 live 的调用会操作设备。不要运行整页。

## 服务器优先处理

12 月 27 日默认在 AMD495 完成采集、射频测量、标记核验、ADC 与 CH1 频谱对照、成像和 GIF 制作。等接收端写完文件并退出后再进行重计算。原码和大 MAT 留在服务器，回传参数、检查日志、曲线以及需要查看的预览和动图。本节命令只读已采数据，现场步骤仍按下面各节操作。脚本已在 AMD495 用两套存档跑通。

```powershell
$site = 'M:\OEO_A_200us_20261225_1236'
$ops = "M:\MatlabProj\lms\oeo_run_20261227"
$py = 'M:\Software\Anaconda3\python.exe'
# 以下两个参数组仅复算 12 月 26 日两组历史数据，实际实验要重定时、重选参考和 ROI
& "$ops\process_server.ps1" -Kind adc -Source "$site\sessions\oeo_spin1_tip_20261226_2000\s261226200055\rx" -Output .\adc_replay -Origin 13.8225 -RefMHz 39.065 -LowMHz 39.11 -HighMHz 39.38 -ZeroMHz 39.291 -RoiLowMHz 39.17 -RoiHighMHz 39.30 -Label 'Raw ADC 1 Hz'
& "$ops\process_server.ps1" -Kind segments -Source "$site\sessions\oeo_scope_segment32_20261226_2136\series2" -Output .\ch1_replay -Origin 332 -RefMHz 40.44625 -LowMHz 39.11 -HighMHz 39.32 -ZeroMHz 39.291 -RoiLowMHz 39.16 -RoiHighMHz 39.22 -Label 'CH1 1 Hz + 0.5 Hz'
```

ADC 需要原会话中的 rx.out、board.log 与 rx 子目录，自动执行 marker_audit.py，检查板端和主机记录。输出 markers/audit.json、markers/markers.csv。异常标记只允许在时序核对成功时继续离线分析，仍保留硬件异常。逐组标记的 157 个 CPI 对应 158 个边界，单沿定长模式仅要求一个边界。可单独运行 `& $py -B "$ops\marker_audit.py" "s$sid/rx" marker_check`。本振每批另运行 `& $py -B "$ops\lo_spurs.py" spur_check p1 p2 p3 p4 p5 --t18 $t18`，用批次实测 18 GHz 时刻，每条取首个完整脉冲检查 18 和 14.8 GHz 附近的镜频。全十根相位和形状分析仍用 rf_batch.py。

## 入口与环境

AMD495 的现场配置以最近实测为准。M8195A 为 192.168.1.3，DSOZ592A 为 192.168.1.4，旧 profile 中两者地址相反。仪器按型号和序列号核验。只用 OEO_Mirror_A 的单根模式客户端。放大器设置、RF 接线、端口电平、偏置及量程由现场确认。仅 marker_schedule 的显式实机模式会重建 AWG 序列。组时基要在 OEO 校准前确定，采集程序不冷启动或烧板。按实验表核对参考锁定及供电。

PowerShell 使用下面的变量，切到本次新目录后再执行单项命令。禁止用 Python -O 跳过检查。

```powershell
$site = 'M:\OEO_A_200us_20261225_1236'
$ops = "M:\MatlabProj\lms\oeo_run_20261227"
$py = 'M:\Software\Anaconda3\python.exe'
```

AMD495 上的 MATLAB 工作目录与 PowerShell 保持一致。下面只设置当前会话的路径，不发指令。

```matlab
site = "M:\OEO_A_200us_20261225_1236";
ops = "M:\MatlabProj\lms\oeo_run_20261227";
tx = fullfile(ops,"runtime");
addpath(ops,fullfile(ops,"kit"),tx,fullfile(tx,"reference"), ...
    "M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\matlab_research_lib\lib")
assert(startsWith(string(which('multilfm.Client')),tx))
assert(ismethod('multilfm.Client','configureSingle') && ismethod('multilfm.Client','singleStatus'))
plan = lo_plan(100);
```

本机离线回放时，ops 指向本目录，kit 用 results/mirror_single_lfm_handoff_20261226，tx 用 D:\FPGAProj\DDS_SingleLFM_47DR_Mirror\DDS_MultiLFM_UDP\MATLAB 和其 reference 子目录，公共库用 D:\MatlabProj\matlab_research_lib\lib。绘图使用 Windows 微软雅黑与 Consolas。新目录运行 `test_lo_offline("mock01")` 可复测 LUT 量化方向、时序与档位保护。合成候选在测试结束后删除。

## 0　先选取触发方式

**定长模式**适合消除对中间标签的依赖。序列表每 192 个组循环一次，保留 1 µs 标记和 CH3 每组一个沿，只有第一组同时给 CH4 一个沿。CH3 间隔 32.03328 ms，CH4 在使能时的间隔 6.15038976 s。每轮先待板端 ARMED，再使能 CH4，板端检测到正在采样或录波结束后关闭 CH4。完整窗口内只能有一个有效 C14 沿。实际线缆电平、过阈、AWG 时基、表项回读与首沿可靠性仍须现场验证。切勿在旧的逐组 CH4 表下直接改用模式 0，后续沿会记为拒绝。

- 离线检查使用 MATLAB `marker_schedule(true,false)` 和 `marker_schedule(false,false)`。第二个参数默认 false。
- 明确允许重建序列并检查接线、时钟和电平后，先让收发板均未布防，AWG 停机且输出关闭。仅此时可用 `marker_schedule(true,true)` 写入定长表，或 `marker_schedule(false,true)` 写逐组标记表。两者都会替换在用的序列和段数据，程序完成后只运行 CH3。更改序列需要重新核对 OEO 时延，勿在校准完成后随意切换。
- 新表实机首测先核对 CH3、CH4 的波形与组间距。以既有交接方式恢复已验证的本振配置并布防，确认连续接受组触发。set_lo_live 仅从已布防状态改参。本次只完成软件和模拟核对。
- 服务器源代码、AWG 驱动、Mirror 客户端、Tcl 工具位于 ops 目录。现场配置、接收发布件和 sessions 继续沿用 site。旧 offline 程序目录为历史备份，后续使用新路径。

## 1　CH2 射频十根

预设 CH2 DC50、80 GSa/s、1 ms、手动存储深度、LEFT、RTIM、无平均、外参考、AUX 负沿约 0.4 V、Normal，FUNC1/2 关闭。观察首条记录，先排除过载和断带。下列脚本中的记录名均为不带扩展名的前缀。

```powershell
& $py -B "$ops\scope_rf.py" --live survey
& $py -B -c "import sys;sys.path.insert(0,r'$ops');from rf_timing import estimate;estimate('survey')"
```

用打印的 AUX crossing 第一个数填写 $t18，单位 µs。先核对时窗能覆盖两根，特别注意跨 PRI。采集器暂调 100 M 点，返回以后检查状态一致。若实际返回不足两根或面板无法保持采样率，停止排查。每批换新目录，OEO 取 kind=oeo，本振取 kind=lo。

```powershell
$left = ($t18 - 20.0) * 1e-6
foreach ($id in 1..5) {
    & $py -B "$ops\scope_rf.py" --live "p$id" $left
    if ($LASTEXITCODE -ne 0) { throw "RF record p$id failed" }
}
& $py -B "$ops\rf_batch.py" oeo tx p1 p2 p3 p4 p5
```

射频输出 metrics.json、shape.csv、rf.mat。每对为同一连续记录内两根。只复算过去的单根记录时可加 --single，此时没有相邻相位判据。调查记录 survey 不计入十根。

## 2　本振基线、候选、复测与回退

输入 gain 使用同一条实测记录字符串，含具体开关编号、关闭数量、外衰减及取样面。现场固定档位后采基线。若选档前需要 100 µs 输出，先记下初始档位，再用新的快照记录最终定档。调用 set_lo_live 会短暂停止并重新装载本振，保留 CH3、要求 CH4 关闭，装载出错时尝试停止本振。只在接线和电平核对后执行。

```matlab
set_lo_live("b100.mat",100,"",gain,true)
% 在 before 子目录按第 1 节先测一批 lo，输出目录填 lo。
report = fit_amplified_lo("before/lo/rf.mat","candidate.mat",gain);
candidate = lo_plan(100,"candidate.mat",gain);
% 检查 report、补偿量和档位后再装载。
set_lo_live("c100.mat",100,"candidate.mat",gain,true)
% 在 after 子目录独立再采一批 lo。若不合格才执行以下回退。
% set_lo_live("back100.mat",100,"",gain,true)
```

记录最终选用的 model 与 gain。model 为空字符串时使用原 B 表。用最终通过复测的 LO 记录和实测 OEO 起点计算 D，D1、D2 为实际设定值，F1、F2 为现场对应同一峰的 MHz 数值。额外通路差可填 --extra-ns。

```powershell
& $py -B "$ops\delay.py" coarse tx/metrics.json after/lo/metrics.json 100 --metres 5 --target 40
& $py -B "$ops\delay.py" refine $D1 $F1 $D2 $F2 --target 40
```

MATLAB 每改一档用 `set_lo_live("d01.mat",D,model,gain,true)` 并更换文件名。先原位、微调、回原位，最后存正式延时快照。记录实际峰位和静止参考，不沿用昨天的延时。

## 3　CH1 与 ADC

CH1 预设 RUN、DC50、200 MSa/s 手动、自动点数、LEFT 0、1 ms、RTIM、外参考、AUX 下降、Normal、无平均、FUNC2 关。先降采样率再开 FUNC1 FFT。调整时基前程序关闭 FFT，结束检查面板恢复情况。独立连续一组使用 `& $py -B "$ops\scope_group.py" --live`，得到 current.json 和 current.i16le。

联动短测在同一空目录开三个会话，D 与快照一致，job 相同，sid 为未用过的日期时间整数。确保 CH4 与 C14 的接线电平、板卡版本及 JTAG 独占。按下列顺序运行，等待各自 READY。MATLAB 和 CH1 分别有 240 s 和 180 s 等待上限。

1. MATLAB 执行 `listen_adc(1,"../d01.mat",6,true)`，启动前核对实际相对路径。
2. PowerShell 执行 `& $py -B "$ops\scope_group.py" --live 1`。
3. 另一 PowerShell 执行 `& "$ops\capture_adc.ps1" -Live -Sid $sid -Job 1 -DelayUs $D -Frames 6 -SingleWindow`。

上述三步用于新单沿表。若保持原来的逐组标记表，MATLAB 第四个参数使用 false，并在 PowerShell 省略 -SingleWindow。两个入口的模式和长度必须一致。短测时，如果 VIO 尚未观察到采样进行中便结束，CH1 联动会提示失败，要核对两路记录，不能认定为同步。长录波可用同样的 CH1 联动。

ADC 就绪才开 CH4。程序结束后核实 CH3 保持开、CH4 已关、本振正常、接收日志和 check01.mat 齐全。CH1 等待标志文件后触发，不能保证对应同一脉冲序号。正式采集另起新目录，MATLAB 与 PowerShell 把 6 都改为 157 得到 1,005,844,992 点，约 5.029 s。若要求严格 5.000 s，两处均填 156，仅限 -SingleWindow，录满 10 亿点后取 156 个完整 CPI。可省略第 2 步。默认 release_r2。换通道需先单独核对并加载新工程，仅当接口、VIO、时钟与旧版一致时，才可用 -ReleaseDir 指向配套 raw_rx.exe 和 pl_udp_raw_adc.ltx。

```powershell
& $py -B "$ops\echo.py" continuous current scope_check --origin $D
& $py -B "$ops\echo.py" adc "s$sid/rx" adc_check --origin $D
& $py -B "$ops\compare.py" scope_check adc_check $F1 $Fref
```

查看 health.json 及 spectra.csv。compare 比较每个给定中心 ±35 kHz 内局部峰和 5–95 MHz 中位谱底。缺少目标时局部极大值可能是噪声，须结合两档频移。检查会话号、触发、两条时窗和脉头/换路一致性。标记不全会报错，等待接收结束并留档，有完整原码时可以运行诊断。时序不可靠只输出标称时窗频谱，不生成成像输入。

## 4　CH1 后备与统一成像

先连续一组确认每脉冲只有一次脉尾负沿过阈值，CH1 满量程至少 0.2 V 且无削顶。示例沿用 12 月 26 日实测参数，须按当天实际阈值、位置和逻辑起点修订。先试 32 段，检查保存和时间连续，再采 2,016 段。回读期间保持面板不动。捕获后检查状态恢复。

```powershell
& $py -B "$ops\scope_segments.py" --live test32 32 200 -198.3 -0.165
& $py -B "$ops\echo.py" segments test32 test_check --origin 332
& $py -B "$ops\scope_segments.py" --live series 2016 200 -198.3 -0.165
```

以下按数据源二选一。ADC 与连续采集的 origin 为逻辑首延时 µs，分段的 origin 为段内零基采样点。ref 为已验证的独立校相峰 MHz。默认提取 38.4–41.1 MHz，可用 --band 调整为包含成像区的 ≤5 MHz 窗。示例中的 39 MHz 显示范围、零点、ROI 仅供复算历史数据，重新标定后必须一起更新。

```powershell
& $py -B "$ops\echo.py" adc "s$sid/rx" image --origin $D --ref $Fref
# 或
& $py -B "$ops\echo.py" segments series image --origin 332 --ref $Fref
```

在 MATLAB 执行 `form_echo("image",[39.11 39.32],39.291)`。再运行以下命令。

```powershell
& $py -B "$ops\render.py" image --roi 39.16 39.22 --label "CH1 复合运动"
```

输出 comparison.gif 与预览、两版相关系数和调制谱 CSV。至少 4 个完整 CPI 才绘动图。图中列出两幅图各自的 0 dB，勿从不同色标直接读衰减。历史分时幅度核对可运行 `chain_check.py <oeo_swap_rf_20261226_1840目录> <新输出目录>`，其中时间偏移只适用于该次记录。


## 5　同一录波对比四种距离窗

运行 process_server.ps1 生成后段基线目录 image，原始波形路径须可用。以下为 20:00 的历史参数，实测时使用同一批次的显示范围与零点，核对主波相对逻辑起点约 0.71 µs、换路约 105.42 µs。全段 39,264 点。CH1 分段必须包含完整脉宽。校相参考与时间轴全部复用 image。

```powershell
& $py -B "$ops\apertures.py" image gates
```

```matlab
for c = {'full','masked','taper','rear'}
    form_echo(fullfile('gates',c{1}),[39.11 39.38],39.291)
end
```

```powershell
& $py -B "$ops\compare_apertures.py" gates --label "Raw ADC 1 Hz" --roi 39.17 39.30
```

four.gif 的上排仅校相，下排另减全程复均值。各格按自身全程峰值归一化，线性幅值与重复相关看 four.json。当前下扫与原 Mirror 上扫辅助窗不兼容，保持镜频抵消关闭。
