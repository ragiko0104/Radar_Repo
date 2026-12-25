# RV、十本振、实时 ISAR 与微动识别台架手册

本手册使用同一组公共触发，把原始测速记录、为下一帧计算的本振与成像参数、成像板实际回传的复数距离像，以及离线微动结果逐帧对应。首次上台按第 4 节执行。各脚本的精确接口见第 3 节，完整会话样例与验证记录见第 5 节。

## 1. 实验架构与脚本索引

```mermaid
flowchart LR
    awg["M8195A"] -->|"CH1 复合回波"| rf["1 分 2 功分器"]
    rf --> image["匹配滤波机箱 · DDMZM 拍频 · HRRP_UDP"]
    rf --> bp["带通滤波器"] --> count["测速测距机箱 · DDMZM 下变频 · count"]
    awg -->|"CH3 → B12，0 → 0.8 V"| lo["信号产生机箱 · 十本振 · DDS_MultiLFM_UDP"]
    awg -->|"CH4 帧沿 0 → 1.0 V"| trig["1 分 2 功分器"]
    trig --> count
    trig --> image
    lo -->|"本振"| image
    lo -->|"合路射频测量点"| scope["UXR"]
    count <-->|"QSFP → SFP"| router["三层光路由 · MTU ≥ 9000"]
    image <-->|"QSFP → SFP"| router
    lo <-->|"QSFP → SFP"| router
    router <-->|"单根 SFP → SFP，以太网 5，MTU 9000"| host["AMD 服务器 · 192.168.10.100/24 · 统一控三板"]
    host -->|"千兆仪器 LAN"| awg
    host <-->|"千兆仪器 LAN"| scope
    host --> relay["relay 保存 RV 并准备下一帧参数"]
    host --> view["重组复数 HRRP、实时 ISAR 显示与离线微动识别"]
```

以下路径均相对于表中的仓库根目录。`RV` 为 `D:\MatlabRepo\RV_ISAR_Path`，`FPGA` 为 `D:\FPGAproj\47DR_ISAR_HRRP_UDP`，`MD` 为 `D:\MatlabRepo\MD_ZT`。

|阶段|仓库与相对路径|语言|用途|输入 → 输出|
|---|---|---|---|---|
|发射|RV · `code/hil_run_multiframe_batch_tx.m`|MATLAB 脚本|按物理历元规划、分批上传并单次播放|工作区计划、场景 → `epoch_schedule.json`、批表、上传记录|
|本振采集|RV · `functions/hil/hil_load_dso_waveform.m`|MATLAB 函数|统一文件与内存记录的时轴和电压|结构或 MAT/CSV/TXT/BIN → `capture`|
|本振判定|RV · `functions/hil/hil_eval_lo_delays.m`|MATLAB 函数|盲检合路 LFM，再做一对一时延核验|波形、先验 → 逐 PRI 报告、逐目标统计|
|本振实验|RV · `code/hil_run_lo_delay_eval.m`|MATLAB 脚本|组织在线采集、停机读面板或离线回放|UXR/文件 → 工作区记录、可选 MAT/CSV/PNG|
|测速板|FPGA · `repo/script/count_board_arm.tcl`|Vivado Tcl|设置采集点数、运行使能，回读网络计数|JTAG/VIO → 控制台状态|
|成像板|FPGA · `repo/script/hrrp_board_arm.tcl`|Vivado Tcl|配置网络、参数源、各槽偏置、延时、采集模式|BIT/LTX 或已配置器件 → VIO 状态|
|性能抓数|FPGA · `repo/script/hrrp_ila_export.tcl`|Vivado Tcl|在处理开始时触发、只采有效事件|性能 ILA → 新的 HEX CSV|
|性能解码|FPGA · `repo/script/hrrp_stage_timing.py`|Python|把本板时间戳和逐目标起止边沿转换为耗时|HEX CSV → 标准输出或新 CSV|
|中控|FPGA · `repo/script/rv_hrrp_host_relay.py`|Python|接收原始 RV，预测下一帧参数|count UDP、计划 → 四个日志文件、HRRP 参数包、十本振 `PUSH_BURST`|
|成像接收|FPGA · `repo/script/hrrp_realtime_isar_viewer.py`|Python|完整帧落盘，独立进程显示最新成像|HRRP UDP → BIN、JSONL、指标、可选 PNG|
|单帧复核|FPGA · `repo/script/read_hrrp.m`|MATLAB 函数|校验并解析板端应用帧|单个完整 BIN → `iq`、`meta`|
|多帧计算|MD · `functions/md_zt_eval_measured_session.m`|MATLAB 函数|重建物理时轴、关联航迹、估计加速度并识别微动|会话目录或内存帧 → `result`|
|实测入口|MD · `code/run_md_zt_measured_session.m`|MATLAB 脚本|显示汇总并按开关导出|目录、选项 → 工作区结果、可选 CSV/PNG|
|离线回归|MD · `tests/test_md_zt_measured_session.m`|MATLAB 无参测试函数|合成实测格式并校验整链、换槽及短会话|临时夹具 → 断言与终端 PASS|

## 2. 实验前准备

### 网络、时钟与板卡

|链路|台架接法与可检查项|
|---|---|
|机箱数据网|AMD 服务器统一控制三板。三台机箱各用 QSFP→SFP 接同一台三层光路由，路由经单根 SFP→SFP 接 AMD 光口 `以太网 5`（`192.168.10.100/24`，`MTU = 9000`）。三板与光口在同一二层广播域，可直接 ARP。板端及路由所经端口支持 MTU ≥ 9000。HRRP 单包最多 8000 B 应用数据，加协议头共 8044 B IP 包。|
|十本振 DDS_MultiLFM_UDP ↔ AMD relay|MAC `02:00:00:00:00:01`，`192.168.10.1:5000 ↔ 192.168.10.100:12000`，`board_id = 1`。`PDAC` 分支固件硬编码网络参数，无 VIO。AMD 的 MLF1 客户端绑定 12000，发送控制请求并接收应答。|
|匹配滤波 HRRP_UDP ↔ AMD|MAC `02:00:00:00:00:02`，`192.168.10.2:5000 ↔ 192.168.10.100:12001`，`board_id = 2`。VIO 在线配置，relay 向板端 5000 提交成像参数，viewer 在 AMD 的 12001 收帧。预留 JTAG SN `47DRHRRP0002`、串口段 `COM21～COM25`，待实板上电核实。|
|测速测距 count ↔ AMD relay|MAC `02:00:00:00:00:03`，`192.168.10.3:5000 ↔ 192.168.10.100:12002`，`board_id = 3`。新版 `myrftest_udp_vio_v1` 支持 VIO 在线配置，AMD 在 12002 接收原始 RV。|
|AMD 千兆仪器网|台架实测已确认 UXR `192.168.1.100`（16U/20U，20 GHz 带宽，可直采 12–18 GHz）与 M8195A `192.168.1.102`（OPT 002）均经千兆网连接 AMD。UXR 的 RF 输入接合路本振测量点，外触发使用已定义的同步参考。|
|AWG CH1 回波|CH1 经 1 分 2 功分器，一路直入匹配滤波机箱（DDMZM 拍频、`HRRP_UDP`），另一路经带通滤波器进入测速测距机箱（DDMZM 下变频、`count`）。|
|AWG CH3 本振触发|直连信号产生机箱 B12。AWG 端设 `0.8 Vpp / +0.4 V`，低/高为 0 / 0.8 V，已与 `DDS_MultiLFM_UDP/MATLAB/bench/m8195a_single_trigger.py` 实板脚本核对。上升沿时刻按下表与机箱模式配对。|
|AWG CH4 帧触发|CH4 经 1 分 2 功分器接 `count` 与 `HRRP_UDP`。两种本振模式均用 `frame_sync` 在帧起点触发两板。AWG 端设 `1.0 Vpp / +0.5 V`，低/高为 0 / 1.0 V。按实际终端负载核对功分后两路的电平、极性与到达时间。|

**CH3 与 SET_BURST 配对。** 下表以 CH4 帧沿为 `t = 0`，测速段 1.2 ms，RV→ISAR 间隙为零。本振配置及本帧时延表须在预定触发前就绪。

|实验与 CH3 Marker|本振机箱设置|B12 上升沿后的行为|
|---|---|---|
|稀疏多帧或双帧，`isar_frame_sync` 在 ISAR 起点 `t = 1.2 ms` 上升|`prepare_chassis18.m` 默认调用 `setBurstMode(true)`，即 3 字单次 `SET_BURST(true)`，线上为 `[11, version, 1]`，`quiet_words = 0`。|立即输出一组 32 × 1 ms 的 PRI，然后等待下一次触发和时延表。若设置了 RV→ISAR 间隙，此 Marker 随 ISAR 起点后移。|
|模式 A，`frame_sync` 在帧起点 `t = 0` 上升|须选 5 字循环 `SET_BURST(11, version, 1, 480000, 32)`。480000 个 400 MHz 时钟字对应 1.200 ms。|先静默 1.200 ms，再输出 32 × 1 ms。没有新触发也会按原表自主重复，直至 `STOP`。|

**PS 初始化先于采集。** 两块板分别核实板号、JTAG 线缆、PL 镜像、探针与 PS 软件。成像板用 `exports/dly_d2/myrftest_dual_trig_delay.bit`、同名 `.ltx` 和同目录 `47DR_ISAR_HRRP_UDP.xsa`。用该 XSA 的 Vitis standalone 平台/BSP 生成并在本板 A53 上运行初始化 ELF。`repo/sw/isar_pl_udp_init/pl_udp_startup.c` 经 SPI/GPIO 配置 LMK04828，等待双 PLL 锁定，再启动 RFDC ADC tile 0。UART 成功标志为 `PL_UDP_INIT_READY: LMK and RFDC initialized, no PS TCP`。再以 `ready=3` 核对 DDR。三个 Hardware Manager 脚本都没有加载 ELF 的步骤。

在 FPGA 仓库根目录，已有匹配 ELF 时可直接使用。需要重建时，下面的 XSCT 2020.2 命令要求目标工作区尚不存在，输出为 `vitis/bench_dly_d2/ISAR_PL_UDP_init/Debug/ISAR_PL_UDP_init.elf`。`exports/dly_d2` 本身未附这个 ELF。

```powershell
Set-Location D:\FPGAproj\47DR_ISAR_HRRP_UDP
xsct repo/script/build_pl_udp_init.tcl exports/dly_d2/47DR_ISAR_HRRP_UDP.xsa vitis/bench_dly_d2
```

**count 实机映射与启动记录。** JTAG SN 已改为 `47DRCOUNT001`，Vivado 器件匹配串为 `*/47DRCOUNT001A/xczu47dr*`，XSCT 线缆匹配串为 `*47DRCOUNT001A*`。固定串口段为 `COM11～COM15`。`COM11` 接 FPGA PS UART0（115200 baud），用来读初始化日志。`COM13` 接 DDMZM 偏置点控制板，发送 `W1` 启动、`S1` 停止偏置点控制。

count 已验证的交付件位于 `D:\FPGAproj\count_rvudp_vio\deliverables`，包括 `myrftest_udp_vio_v1.bit`、同名 `.ltx` 和 `.xsa`。配套脚本 `rvudp_vio/scripts/launch_count_ps_init.tcl`（相对 count 工程根目录）加载 `count_rvudp_vio_fsbl.elf` 和 `count_rvudp_vio_init.elf`。该组合已实板上电通过，LMK 双 PLL 锁相、RFdc MTS 成功，count 与 AMD 经光路由双向 ARP 已打通。运行 PS 初始化后再按 3.3 配置网络与采集。成像板的启动验证另见第 5 节。

### 三种时间与 AWG 容量

- **场景物理时间**由 `epochs` 给出。RV 测量在 `epochs[k] + rv_ref_offset_s`，目标帧的 ISAR 首样点在 `epochs[k+1] + isar_delay_s`。故外推间隔 `dt = epochs[k+1] − epochs[k] + isar_delay_s − rv_ref_offset_s`。
- **台架播放时间**由波形段决定。基准每帧测速 1.2 ms、32 个 1 ms 成像 PRI，无间隙共 33.2 ms。即使 `pairEpochsSec=[0,1.9]`，同段两个帧沿仍只相隔 33.2 ms。`rx_unix_ns` 是第三种时间，用于定位主机事件。
- **M8195A 容量**按 AWG 样点数规划。`:INST:DACM MARK` 将 CH1 码字与两个标记共用一个 `int16`，bit 8 为 CH3、bit 9 为 CH4（从 0 编号）。`ch3` 与 `ch3_ch4` 都传 2 B/sample。未指定容量时，脚本沿用历史会话预算，双标记 4 GSa、单标记或无标记 8 GSa。台架示例显式设 `maxBatchSamplesAwg=8e9`。按 64 GSa/s、零间隙计算，单帧 2.1248 GSa、两帧 4.2496 GSa，分别适用于 4 GSa 和 8 GSa 的预算。批表计入间隙及 256 点对齐。通用规划器保留双标记超过 4 GSa 的 `awgMemoryWarning`。实发可用段长由已装扩展内存和采样率分频决定，可按 MARK/DIV1 设置核对后填写本次预算。[Keysight M8195A 用户手册，第 1.5.5 节](https://www.keysight.com/de/de/assets/9018-04320/user-manuals/9018-04320.pdf#page=32)
- **启动时**，成像板从空参数队列开始，第 1 帧只保留有效 RV。单次模式下，本振机箱可锁存先于时延表到达的 B12 沿。阶段 B/C 用一张已知首帧表消耗首个 B12，或用已验证的门控屏蔽首个 B12，以免首沿留待配置 2 到达时立即播放。RV1 用于准备配置 2。第 2 帧使用这组参数，RV2 同时服务下一帧。成像板从 CH4 起延迟一个 RV 段及 RV→ISAR 间隙，随后采 32 ms。下一个 DDR 槽写入时可处理上一个槽。
- **选择场景时注意目标数。** `hil_default_config` 的 HIL 发射缺省是两个理想点。`hil_eval_lo_delays` 缺省采用 `rv_isar_default_config` 的十个距离。十本振支路可以独立核验。做十目标整链时显式配置 AWG 的十个目标及所需微动模型，核对实际启用的本振槽、板端偏置和评测先验。

## 3. 脚本与函数参考

### 3.1 AWG 分批与双帧发射

`hil_run_multiframe_batch_tx.m` 是读取调用方工作区的脚本。下表中“默认”仅在变量不存在时生效。各阶段使用新的 MATLAB 工作区，或显式设置所有要改变的变量。尤其勿继承上一轮的 `scheduleOnly`、`batchIndex` 或采集脚本的 `hilCfg`。

|工作区变量|默认值|含义与边界|
|---|---|---|
|`hilCfg`|`struct()`|传入局部覆盖结构。脚本设 `tx.waveformType="composite_rf"`，缺省 AWG 字段取本节的台架值。显式字段优先，包括完整 `hil_default_config()` 中的旧电平、地址及 CH4 类型。|
|`batchMode`|`"multi_batch"`|按容量划分整场。`"pair_first_and_n"` 将两个指定历元放在同一段，若不足两帧容量则报 `hil:PairCapacity`。|
|`allFrameEpochsSec`|`0:0.2:2.0` s|普通模式完整 RV 段起点序列，至少两项，有限、严格递增。|
|`framesPerBatch`|`2`|请求上限，正整数，普通模式可因容量缩小。双帧模式内部设为 2。|
|`maxBatchSamplesAwg`|`[]`|每批可用 AWG 点数，正整数。留空沿用历史预算（`ch3_ch4` 为 4e9，其余为 8e9）。计划与实发使用同一数值。|
|`batchIndex`|`1`|从 1 起的有效批号或标量文本 `"all"`。只选一批也写整场计划。|
|`targetEpochSec`|`1.9` s|双帧模式且未给非空 `pairEpochsSec` 时的第二历元。|
|`pairEpochsSec`|`[]`|双帧默认 `[0,targetEpochSec]`。显式给两个有限递增时刻。|
|`firstFrameId`|`0`|**完整计划**第一条 RV 的实际线缆帧号，整数 0…2³²−1，后续按模 2³²递增。软件单次测试/预检消耗的帧号也要计入。|
|`rvRefOffsetSec`|`0` s|RV 测量参考点相对本帧 RV 段起点的有符号偏移。要求每一相邻对的外推间隔非负。|
|`autoContinue`|`[]`|空值取 `cfg.awg.useMock`，也可给标量 0/1。实机默认每个被选批次之间等待回车，末批不等待。|
|`scheduleOnly`|`false`|`true` 生成/复核计划并返回，不连接 AWG。|
|`sessionDir`|`RV/results/measured_session`|本轮独立目录。与 relay、viewer 的 `--output` 共用。已有计划仅在 JSON 解码后完全相同时可复用。计划不记录完整目标场景，改变场景也应另用目录。|

常用嵌套参数为 `hilCfg.tx.rvIsarGapSec`、`interFrameGapSec`（均默认 0 s，分别在同帧两个段之间、同批相邻帧之间）。`fsAwgHz=64e9`、`fsBasebandHz=200e6`、`chunkSamples=16384000`，`normalizationMode="exactScan"`（另有 `"marginEstimate"`），`peakHeadroom=1.05`。通用 `tx` 还含 `rfInterpSampleRateHz=1e6, resampleHalfFilterLen=10, resamplePadSamplesIn=16, saveToDisk=false`。批脚本逐批写入 `tx.frameEpochsSec`。

台架批脚本默认 `ipAddress="192.168.1.102"`、`markerMode="ch3_ch4"`，CH3、CH4 均为 `frame_sync`，对应第 2 节的模式 A。下面两个实验示例使用本振单次模式，因此显式将 CH3 改为 `isar_frame_sync`。按 CH1/3/4 顺序设置 `amplitudeVpp=[0.5 0.8 1.0]` V、`offsetV=[0 0.4 0.5]` V。`markerPulseWidthSec=1e-6`、`visaAddress=""`（默认 `TCPIP0::<ip>::5025::SOCKET`，显式地址优先）、`timeoutSec=120`、`binblockChunkSamples=8388608`（双标记满块 16 MiB）、`useMock=false`。通用 `hil_default_config()` 保留 CH4 的 `pri_sync`、三个 0.5 Vpp 和零偏置。

|CH3、CH4 可独立选择的 Marker 类型|脉冲起点|
|---|---|
|`frame_sync`|每帧起点一次，即模式 A。|
|`isar_frame_sync`|每帧 ISAR 段起点一次。非复合波形取帧起点。|
|`isar_pri_sync`|复合帧仅标记 32 个 ISAR PRI，跳过 6 个 RV 子脉冲。旧计划无 `segmentKind` 时取全部脉冲起点。|
|`pri_sync`|脉冲表的每个起点，包括复合帧中的 RV 子脉冲。|

**双帧示例**（从新 MATLAB 工作区生成计划。相同窗口保留变量供阶段 B 发射）。以下示例假定本次首个 count 线缆帧号为 0。开机预检已用过触发时按实值改动。

```matlab
rvRoot = 'D:\MatlabRepo\RV_ISAR_Path';
run(fullfile(rvRoot,'startup_project.m'));
sessionDir = fullfile(rvRoot,'results','session_B01');
hilCfg = struct();
hilCfg.awg.ch3MarkerType = "isar_frame_sync";  % 配对 prepare_chassis18 的单次 burst
hilCfg.awg.ch4MarkerType = "frame_sync";       % count 与 HRRP 从 RV 段起点计时
maxBatchSamplesAwg = 8e9;
batchMode = "pair_first_and_n"; pairEpochsSec = [0 1.9];
batchIndex = "all"; firstFrameId = 0; rvRefOffsetSec = 0;
scheduleOnly = true; autoContinue = false;
run(fullfile(rvRoot,'code','hil_run_multiframe_batch_tx.m'));
disp(multiframeTxResult.batchTable)
```

**普通模式示例**（独立会话）。只上传某批时沿用完整历元表和 `firstFrameId`。若从中间某批开始独立采集，完整计划首号为 `mod(该批首个实际线缆号 − (firstFrame−1), 2^32)`。还需准备该批首个有效成像所需的上一帧配置，或将该帧记为启动帧。

```matlab
rvRoot = 'D:\MatlabRepo\RV_ISAR_Path';
run(fullfile(rvRoot,'startup_project.m'));
sessionDir = fullfile(rvRoot,'results','session_C01');
hilCfg = struct();
hilCfg.awg.ch3MarkerType = "isar_frame_sync";  % 换批等待期间，本振单次播放
hilCfg.awg.ch4MarkerType = "frame_sync";
maxBatchSamplesAwg = 8e9;
sim = rv_isar_default_config();
hilCfg.simCfg.targets = sim.targets;
hilCfg.simCfg.scatterer = sim.scatterer;
hilCfg.simCfg.isar.bodyRotationMode = "coneSpin";
batchMode = "multi_batch"; allFrameEpochsSec = 0:0.2:2.2;
framesPerBatch = 2; batchIndex = "all"; autoContinue = false;
firstFrameId = 0; rvRefOffsetSec = 0; scheduleOnly = true;
run(fullfile(rvRoot,'code','hil_run_multiframe_batch_tx.m'));
```

`multiframeTxResult` 含 `batchTable`（`batchIndex, firstFrame, lastFrame, numFrames, samplesAwg`，帧索引从 1 起）、`schedulePath`、`schedule`、`selectedBatches`、按批索引的 cell `uploads`。计划模式或未选中的批次为空。实际上传信息含 `totalSamples, totalBytesSent, numChunks, numBinblocks, dataFormat, markerMode, fsAwgHz, peakScale, elapsedSec, scpiLog`。Mock 另有 `mockSnapshot`。实发脚本自己完成选段、单次播放配置和软件起播，开始执行实发前应已开放两端接收。

|`epoch_schedule.json` 键|内容|
|---|---|
|`epochs`、`epochs_sec`|整场 RV 段起始物理历元数组，秒，两者数值相同。Python 读 `epochs`。|
|`isar_delay_s`、`isar_delay_sec`|本帧 RV 起点至 ISAR 首样点，等于 `rv_duration_sec + rv_isar_gap_sec`。|
|`rv_ref_offset_s`、`rv_ref_offset_sec`|同一个已标定的 RV 测量参考偏移，单位 s。Python 读 `_s` 字段。|
|`first_frame_id`、`batch_mode`|首个 RV 线缆帧号与模式字符串。|
|`rv_duration_sec`、`rv_isar_gap_sec`、`inter_frame_gap_sec`|RV 段长、同帧段间隙、同批帧间隙，均为 s。换批人工等待不在此表内。|
|`batches[]`|每批含 `batch_index, first_frame_index, last_frame_index`（均从 1 起）、`first_frame_id`（线缆号）、`samples_awg`（对齐后点数）、`epochs_sec`（本批数组，尾批单帧仍为数组）。|

### 3.2 UXR 十本振时延评测

**`capture = hil_load_dso_waveform(source, options)`**

|输入|默认或必需值|读取规则|
|---|---|---|
|`source`|必需，标量结构或存在的文件路径|结构至少含非空实电压向量 `voltageV`、正采样率 `sampleRateHz`，可保留额外元数据。|
|`options`|`struct()` 或 `[]`|标量结构。内存结构直接规范化。以下选项按文件类型使用。|
|`sampleRateHz`、`timeOriginSec`|单列文本/raw 必填采样率。首点默认 0 s|两列文本从时间列推导。AG 从所选波形头取采样间隔、原点。|
|`rawDataType`|`"single"`|无 AG 标识的小端 BIN。也支持 `"double"`、`"int16"`、`"int8"`。长度必须为完整采样点。|
|`waveformIndex`|`1`|AG 文件中所选波形编号，从 1 起。按头长跳转，取该波形首个支持的缓冲类型 1/2/3/6。|
|`yInc`、`yOrg`|1 V/码、0 V|raw 和 AG 整数采样按 `code*yInc+yOrg` 换算。文本电压、AG 浮点电压已按 V 解释。|

MAT 优先读标量 `capture`、再读 `dsoCapture`。否则按顺序找电压 `voltageV/voltage/y/data`，采样率 `sampleRateHz/fs/fsHz`，或时间列 `t/time/timeSec`。同时有采样率和时轴时须一致。CSV/TXT 允许文本前导行、逗号/分号/制表符/空格分隔的一列 V 或两列 s、V。时轴必须均匀、严格递增。输出 `voltageV` 为 N×1 single。`sampleRateHz, xinc, timeOriginSec` 为 double，第 k 点时刻为 `timeOriginSec+(k−1)*xinc`。`sourcePath, format` 为标量文本，格式可为 `struct/mat/csv/txt/keysight-bin/raw-bin` 或在线来源。AG 还返回 `waveformIndex, bufferType`。HRRP 的 CPI BIN 用 3.4 的 `read_hrrp` 读取。

**`report = hil_eval_lo_delays(capture, evalCfg)`** 接受上述记录，第二参数默认 `struct()`。逐 PRI 做下变频、抽取与相关，盲检后用先验估计公共偏置并一对一匹配。需 Signal Processing Toolbox 和公共库 `signal.Peak_fit`。`evalCfg` 的有效字段如下，未知字段会报错。

|字段|默认值|作用|
|---|---|---|
|`targetRangeM`|`[10050 20050 30050 40050 50050 65050 75050 85050 100050 120050]` m|来自 `rv_isar_default_config().targets.R0` 的非负斜距。按当次实际槽/先验传入。|
|`frequencyBiasHz`、`biasMode`|`[20e6 45e6]` Hz、`"isar"`|偏置向量按目标循环。`"none"` 取消频率偏置对应的时间项。|
|`fStartHz, fStopHz`|12e9、18e9 Hz|正且不相等，支持上/下扫。实 RF 采样率须严格大于两者最大值的两倍。|
|`pulseWidthSec, priSec, c`|100e−6 s、1e−3 s、3e8 m/s|脉宽 ≤ PRI。斜率 `K=(fStopHz−fStartHz)/pulseWidthSec`。|
|`hardwareDelaySec, useTimeOrigin`|0 s、`true`|已知有符号公共延迟加到期望时刻。`false` 从波形第一个点起算，忽略头内原点。|
|`numPulses, maxPulses`|`[]`、`Inf`|自动取 `max(1,floor((N/fs)/priSec))`（含浮点边界修正）。显式脉冲数为正整数，再受最大数限制。|
|`windowType`|`"hamming"`|压缩窗也可为 `"hann"` 或 `"rect"`。|
|`minSnrDb, dynamicRangeDb`|15、25 dB|候选幅度须同时达到噪声门限及相对最强峰的动态范围下限。|
|`minPeakSeparationSec`|50e−9 s|分离邻峰的最小时间。|
|`relToleranceSec, absToleranceSec`|5e−9 s、`Inf`|逐根去公共偏置后的误差门限、保留公共偏置的误差门限。若要验绝对同步，应显式设置绝对容差。|
|`consensusToleranceSec`|`[]` → `max(5*relToleranceSec,50e-9)`|估计公共偏置的共识门，默认 50 ns。|
|`matchGateSec`|`[]` → `max(20*relToleranceSec,200e-9)`|匹配门，默认 200 ns。进入门内仍须满足误差门限。|
|`maxAmpSpreadDb`|`Inf`|匹配目标相对本 PRI 最强匹配峰所允许的幅度落差。|
|`allowExtraPeaks, enablePlot`|`false, false`|允许多余峰参与通过判定、生成诊断图。开关独立。|

在 `"isar"` 模式，`expectedStartSec = 2R/c + hardwareDelaySec − frequencyBiasHz/K`。时刻相对本 PRI 的起点。`absErrorSec = measuredStartSec − expectedStartSec`（带符号），`relErrorSec = absErrorSec − commonOffsetSec`。两种等效单程距离误差均为相应时间误差乘 `c/2`。若用 relay 的数据复核，`R` 应来自那一帧 `targets_q5` 的第一列除以 32。只有相对于同一个 PRI 零点的已知公共偏移才计入 `hardwareDelaySec`。

|读数|判定与动作|
|---|---|
|`PASS`|单根通过已启用的门限。只有每个 PRI 的全部期望目标通过、且没有被禁止的额外峰，`report.verdict` 才为 `"PASS"`。|
|`FAIL_REL / FAIL_ABS / FAIL_SNR / FAIL_AMP`|分别检查去公共偏置后的误差、绝对误差、SNR、相对幅度。多条件同时超限时左列所列顺序从高到低覆盖。|
|`MISSING`|期望目标无配对峰，测量项为 NaN。查该槽启用、采集窗和偏置。|
|`EXTRA`|未配对的实测峰单列于 `extraPeaksTable`。`allowExtraPeaks=true` 时仍会记录，允许该 PRI 在其他条件满足时通过。|

报告顶层为 `passed, verdict, config, waveformInfo, expectedTable, perPulse, targetSummaryTable, summaryReason, figureHandle`。`waveformInfo` 记录 `sampleRateHz, numSamples, durationSec, timeOriginSec, analysisOriginSec, sourcePath, format, decimationFactor, fsBbHz, numPulses`。`expectedTable` 列为 `targetIndex, targetRangeM, frequencyBiasHz, expectedStartSec`（评测 ID 从 1 起）。每个 `perPulse` 记录 `pulseIndex, commonOffsetSec, matchedCount, missingCount, extraCount, maxAbsRelErrorSec, noiseFloorV, passed, compressedTimeSec, compressedEnvelopeV` 及下列两张表。

- `targetTable` 在先验列后增加 `measuredStartSec, absErrorSec, relErrorSec, equivRangeErrorM, absEquivRangeErrorM, peakAmpV, relAmpDb, snrDb, status`。`extraPeaksTable` 为 `measuredStartSec, peakAmpV, snrDb, status`。
- `targetSummaryTable` 含 `targetIndex, targetRangeM, expectedStartSec, meanAbsErrorSec, meanMeasuredStartSec, meanRelErrorSec, stdRelErrorSec, peakToPeakJitterSec, maxAbsRelErrorSec, maxAbsErrorSec, meanPeakAmpV, meanSnrDb, matchedPulseCount, passedPulseCount`。`meanAbsErrorSec` 仍带符号。抖动取匹配 PRI 间相对误差的样本标准差与峰峰值。

**`hil_run_lo_delay_eval.m` 的工作区接口**

|变量|默认|含义|
|---|---|---|
|`sourceMode`|`"dso_live"`|配置仪器、置触发参考于左端和位置 0，单次采集。`"dso_panel"` 停止并读取面板当前记录，保留已有采样时基。`"file"` 走文件加载器。|
|`inputFilePath, loadOptions`|`"", struct()`|文件模式必给可读文件路径。加载选项同前。|
|`evalCfg`|`struct()`|评测选项同前。脚本仅在未设置 `enablePlot` 时取 `logical(enableSaveReport)`。|
|`hilCfg`|`[]`|在线且为空时脚本构造 40 GSa/s 的完整配置。自设时传 `hil_default_config(...)` 的完整结构，通用默认是 1 GSa/s，须覆盖。|
|`mockWaveform`|`[]`|在线且 `hilCfg.dso.useMock=true` 时传给模拟器。可给 `voltageV` 和 `xinc, xorg, xref, yinc, yorg, yref` 标定值。|
|`captureDurationSec`|`[]`|在线非空则覆盖 `hilCfg.dso.captureDurationSec`。仍空用 1.2 ms。32 PRI 示例为 32.5 ms。面板读回按实际记录长度。|
|`enableSaveCapture, enableSaveReport`|`false, false`|分别保存原波形、报告。脚本输出变量固定为 `loDelayCapture, loDelayReport`。|

在线仪器参数均在 `hilCfg.dso`。台架设 `ipAddress="192.168.1.100"`（通用配置默认 `169.254.0.10`）、`visaAddress=""`（显式 VISA 地址优先）、`interface="inst0"`（也支持 `"hislip0"`）、`channel=1`（1–4）、`triggerSource="EXT"`（可选 `AUX/CHAN2/IMMEDIATE`）、`triggerLevelV=0.2`、`triggerSlope="POS"`（边沿还可用 `NEG/POSITIVE/NEGATIVE/EITH/EITHER`）、`readChunkSamples=4e6`、`timeoutSec=60`、`waveformFormat="WORD"`（可选 `"BYTE"`）、`useMock=false`。配置函数允许 `200e6,1e9,40e9,50e9,64e9,80e9,128e9` Hz，实际采样率由回读 preamble 决定。12–18 GHz 直采时 **36 GSa/s 本身亦不合格**。

```matlab
rvRoot = 'D:\MatlabRepo\RV_ISAR_Path';
run(fullfile(rvRoot,'startup_project.m'));
hilCfg = hil_default_config(struct('dso',struct('ipAddress',"192.168.1.100",'sampleRateHz',40e9,'channel',1)));
sourceMode = "dso_live"; captureDurationSec = 1.2e-3;
evalCfg = struct(); enableSaveCapture = true; enableSaveReport = true;
run(fullfile(rvRoot,'code','hil_run_lo_delay_eval.m'));
disp(loDelayReport.targetSummaryTable)
```

面板已完成采集时，在同一窗口执行以下命令。读当前记录会发 `:STOP`。

```matlab
sourceMode = "dso_panel";
run(fullfile(rvRoot,'code','hil_run_lo_delay_eval.m'));
```

离线回放时，可在文件选择框选取脚本打印的结果目录中的 `capture.mat`。以下命令也可用于其他受支持的文件。

```matlab
[fn,folder] = uigetfile({'*.mat;*.csv;*.txt;*.bin','示波器记录'});
assert(~isequal(fn,0),'请选择实采记录');
inputFilePath = fullfile(folder,fn);
loadOptions = struct('sampleRateHz',40e9,'rawDataType',"single");
capture = hil_load_dso_waveform(inputFilePath,loadOptions);
report = hil_eval_lo_delays(capture,struct('maxPulses',1));
disp(report.perPulse(1).targetTable)
sourceMode = "file"; evalCfg = struct();
enableSaveCapture = false; enableSaveReport = false;
run(fullfile(rvRoot,'code','hil_run_lo_delay_eval.m'));
```

`sampleRateHz` 和 `rawDataType` 在示例中是假定的无头数据格式，读无头记录时填实际参数。任一保存开关开启后，脚本将本次结果放入 **`RV/results/lo_delay_yyyyMMdd_HHmmss_SSS/`**（重名时换临时目录名），并打印路径。`capture.mat` 的变量名是 `capture`。保存报告写 `report.mat`（变量 `report`，图柄清空）、`summary.csv`、`targets.csv`（附 `pulseIndex, commonOffsetSec`）、`extra_peaks.csv`（附 `pulseIndex`），有图时另写 `diagnostics.png`。这里没有 `sessionDir` 或 `saveDir` 选项。

### 3.3 FPGA 控制与 ILA 抓数

以下为 Vivado 2020.2 PowerShell 命令。先在 Hardware Manager 识别两个 JTAG 目标路径及线缆序列号。三个脚本均打开 Hardware Manager，必要时连默认 hw_server，在所有 target 中以不区分大小写的 glob 匹配器件名或完整 `target/device`，**恰好一个匹配才继续**。可将下列变量设在控制板卡的同一个终端，其他抓数终端也要初始化相应变量。

```powershell
Set-Location D:\FPGAproj\47DR_ISAR_HRRP_UDP
$imageDev = Read-Host '按 Hardware Manager 实际枚举输入成像板的唯一匹配串（预留 SN 47DRHRRP0002）'
vivado -mode batch -source repo/script/count_board_arm.tcl -tclargs -device "*/47DRCOUNT001A/xczu47dr*" -status_only
vivado -mode batch -source repo/script/hrrp_board_arm.tcl -tclargs -device $imageDev -status_only
```

**`count_board_arm.tcl`**

|`-tclargs` 参数|默认|行为|
|---|---|---|
|`-device PATTERN`|`*xczu47dr*`|选测速板。三板台架使用下例的固定匹配串。脚本优先关联 `myrftest_udp_vio_v1.ltx`。|
|`-local_mac, -local_ip, -peer_ip, -local_port, -peer_port, -board_id`|各空|分别写板端 MAC/IP、AMD IP、板端端口、AMD 端口及板号。提供网络参数时，脚本先暂停采集，等网络空闲后经 VIO APPLY，待链路、配置和 ARP 就绪再恢复采集。|
|`-samples N`|240000|仅接收 `0/200000/240000`。前两者写 0，对应默认 200000 点（1 ms）。后者写 240000 点（1.2 ms），均按 200 MHz。|
|`-run_enable 0/1`|1|写处理使能。|
|`-soft_trig`|关|无值开关，按 0→1→0 发一次软件触发。仅在独立测试时使用，联调由公共沿触发。|
|`-status_only`|关|无值开关，只读状态，跳过点数、使能和软件触发的写入。|

```powershell
vivado -mode batch -source repo/script/count_board_arm.tcl -tclargs -device "*/47DRCOUNT001A/xczu47dr*" -local_mac 02:00:00:00:00:03 -local_ip 192.168.10.3 -peer_ip 192.168.10.100 -local_port 5000 -peer_port 12002 -board_id 3 -samples 240000 -run_enable 1
```

网络配置完成后，脚本刷新 `vio_trigger_inst`、`vio_band_and_proc_inst` 的输出，写长度、使能，再按需发软件触发。用 `-status_only` 核对 `u_udp_vio` 的 MAC、IP、端口、板号与第 2 节一致，并检查 `ARP_peer_ready=1`。`udp_link_up=1, udp_configured=1, udp_cfg_fault=0` 表示链路/配置正常。记录操作前后 `rv_submitted_frames`、`core_tx_packets`。检查 `rv_dropped_full, rv_dropped_link, rv_dropped_latency, rv_dropped_oversize`（满、断链、等待时延字超时、超长）、`core_input_errors, core_aborted, tx_cdc_drops, rx_cdc_drops` 的增量。`tx_cdc_peak_used` 是峰值占用，`arp_requests` 是 ARP 请求计数。

**`hrrp_board_arm.tcl`**

|`-tclargs` 参数|默认|行为|
|---|---|---|
|`-device PATTERN`|`*xczu47dr*`|选成像板。|
|`-program BIT LTX`|空|必须给两个存在的文件，编程后继续配置。与 `-status_only` 互斥。不指定则仅关联 `exports/dly_d2/myrftest_dual_trig_delay.ltx`。|
|`-delay_us N`|1200|整数 0…10000 µs。0 直通，与实际 RV 段及段间隙匹配。|
|`-host_params 0/1`|1|1 选主机参数（写 `0xd6`），0 选 VIO（写 `0x56`），等待实际模式切换。|
|`-mode NAME`|`continuous`|`stop/oneshot/continuous` 分别写控制值 0/1/3。|
|`-bias_khz LIST`|空 → `20000,45000` 交替 8 次|单个无空格的逗号串，必须恰好 16 个整数，各 1…100000 kHz。顺序对应槽 0…15。|
|`-local_mac MAC`|空|设置板端 48 位非零单播 MAC，写入 `u_udp_vio/probe_out1`。`02:00:00:00:00:02`、`02-00-00-00-00-02` 和 `0x020000000002` 等价。|
|`-local_ip A, -peer_ip A`|各空|点分 IPv4，依次为板 IP、PC IP，对应 `u_udp_vio/probe_out2/3`。|
|`-local_port N, -peer_port N`|各空|板端口、PC 端口，各 1…65535，输出口 4/5。|
|`-board_id N`|空|0…65535，输出口 6。以上网络字段只写显式提供的项。台架配置值见第 2 节。|
|`-clear_sticky 0/1`|1|采集前打清黏滞标志脉冲。取证前先读状态。此操作不清待用参数 FIFO。|
|`-status_only`|关|无值，只打印快照。|

```powershell
vivado -mode batch -source repo/script/hrrp_board_arm.tcl -tclargs -device $imageDev -local_mac 02:00:00:00:00:02 -local_ip 192.168.10.2 -peer_ip 192.168.10.100 -peer_port 12001 -board_id 2 -local_port 5000 -host_params 1 -delay_us 1200 -mode continuous
vivado -mode batch -source repo/script/hrrp_board_arm.tcl -tclargs -device $imageDev -status_only
```

实际写入顺序为停止采集 → 等 DDR 就绪 → 有网络改动时等两槽空、延迟器与网络空闲、CDC 空，再写网络寄存器、脉冲 APPLY 并等链路/配置/ARP 就绪或故障 → 切换参数源并确认 → 写 16 个偏置 → 写触发延迟 → 可选清 sticky → 最后写采集模式并打印。状态轮询每 50 ms、每次等待上限 15 s。已有 APPLY 拒绝锁存时脚本会提示无法分辨同类再次拒绝，须核对实际 IP 与收发。运行中调整地址前先完成上一帧的归档。

|回读字段|现场解释|
|---|---|
|`u_udp_vio MAC=…`|`-status_only` 回读板端 MAC、本地与对端 IP、端口及板号。本台架应显示 `MAC=02:00:00:00:00:02`。AMD 端可用 `Get-NetNeighbor -IPAddress 192.168.10.2` 核对 ARP 映射。|
|`DDR, ready, slots`|原始十六进制状态、低 2 位就绪值（期望 3）、位 8:7 两个 DDR 槽占用掩码（空闲为 0）。|
|`UDP, link, configured, ARP_peer_ready, ARP_requests`|原始网络状态、链路/已配置/对端 ARP 三个位及请求次数，发包前确认三个就绪位。|
|`queue, host_mode, reject_sticky`|队列占用 0…4、实际参数源、拒收位掩码。`reject_sticky` 的位 0…3 依次指格式/目标数、数值越界、队满、源 IP/板号错误。冷启动首帧前确认 `host_mode=1, queue=0`。|
|`CDC_used, delay_us, enabled, clamped, retrig, active`|CDC 当前占用、设定延迟、启用、钳位、倒计时重复触发黏滞、倒计时进行中。1.2 ms 设置应回读 `delay_us=1200, enabled=1, clamped=0`。稳定待触发时 `active=0`。|

**`hrrp_ila_export.tcl` 与 `hrrp_stage_timing.py`**

|入口与参数|默认|含义|
|---|---|---|
|Tcl 第一个位置参数 `PATH.csv`|必需|必须为新的 `.csv` 路径，自动建父目录，拒绝覆盖。|
|`-device PATTERN`|`*xczu47dr*`|使用 dly_d2 LTX 中的 `u_ila_isar_perf`。|
|`-timeout_sec S`|120|有限正秒数，调用 Vivado 等待时换算为分钟。超时/采样深度未满不能作为完整抓数。|
|`-immediate`|关|无值，立即触发。默认 `perf_events_q[14]=1`（处理开始）触发，触发位置 0。两者均只采 `perf_event_valid=1`。|
|Python 位置参数 `capture`|必需|包含六个探针的 HEX CSV。|
|Python `--out PATH`|省略则写 stdout|给路径时独占创建 UTF-8 BOM CSV，已存在报错。通用 `-h/--help` 显示帮助。|

在 FPGA 根目录用单独终端启动抓数，等待 ILA 武装后再产生足够的有效 CPI。`-immediate` 也需要有效事件填满缓冲。两条命令在同一会话目录中保存原始事件和解码结果。

```powershell
Set-Location D:\FPGAproj\47DR_ISAR_HRRP_UDP
$imageDev = Read-Host '按 Hardware Manager 实际枚举输入成像板的唯一匹配串（预留 SN 47DRHRRP0002）'
$sess = 'D:\MatlabRepo\RV_ISAR_Path\results\session_D01'
vivado -mode batch -source repo/script/hrrp_ila_export.tcl -tclargs "$sess\ila\perf.csv" -device $imageDev -timeout_sec 120
if ($LASTEXITCODE -eq 0) { python repo/script/hrrp_stage_timing.py "$sess\ila\perf.csv" --out "$sess\ila\timing.csv" }
```

导出时脚本将探针显示设为 HEX。解码器接受 `probe0/1/2/3/5/6` 或 `perf_event_valid, perf_events_q, perf_event_timestamp, perf_cpi_q, perf_timestamps, perf_timestamp_valid`。按 CPI 聚合，逐目标解析 G2 选窗输出、G3 补偿、G4 距离 FFT、G5 裁切、G6 RCMC、HRRP 读出各自起止，重复边沿报错。输出列为 `cpi,target,measurement,cycles,ms_at_200MHz,status`。200 MHz 下 `ms=cycles/200000`，跨 64 位计数回卷按模相减。帧级行的 `target` 为空。包括触发→DDR 就绪、DDR 就绪→处理开始、处理开始→首个 G2 样点/末 IQ/MAC 完成、末 IQ→MAC 完成、触发→MAC 完成。另列补零周期及与 G3 入队重叠的周期。配对时间戳缺失标 `incomplete`，耗时留空。补零计数行依完成/丢弃事件标 `ok/partial/dropped`。也可从仓库的离线样例复现解码结果。

```powershell
Set-Location D:\FPGAproj\47DR_ISAR_HRRP_UDP
python repo/script/hrrp_stage_timing.py reports/stream_validation/ila_test_capture.csv
```

### 3.4 上位机 relay、实时 viewer 与 MATLAB 单帧读取

**`rv_hrrp_host_relay.py`** 在 AMD 光口的 UDP 12002 收 count，每个新 RV 帧先记原始观测，再用预测的下一帧参数更新本振和成像板。relay 的本振客户端独占同一光口的 UDP 12000，viewer 在 12001 收 HRRP。用 `prepare_chassis18.m` 准备机箱后，先释放 MATLAB 客户端占用的 12000，再启动 relay。

|relay 参数|脚本默认值或台架指定值|含义|
|---|---|---|
|`--rv-bind, --rv-port`|默认 `0.0.0.0`、12000|本地 RV 接收端点。台架显式设为 `192.168.10.100:12002`。|
|`--rv-peer, --rv-board`|默认 `192.168.10.1`、1|允许的 count 源 IP 和应用板号。台架显式设为 `192.168.10.3`、3。|
|`--hrrp-host, --hrrp-port, --hrrp-board`|默认 `192.168.10.1`、5000、1|成像参数目的端点与板号。台架显式设为 `192.168.10.2:5000`、2。|
|`--dt-sec S`|无|非负固定外推秒数，含从 RV 测量到下一 ISAR 首样点的全部间隔。每个观察均预测，包括最后一条。|
|`--epoch-schedule PATH`|无|与 `--dt-sec` **必选其一且互斥**。见 3.1，按线缆号查表，支持跳号/uint32 回卷。末历元或计划外无后继。|
|`--order input/range`|`input`|保留输入顺序，或按未裁剪的预测距离升序，再截取前 N 个。两种顺序都会影响本帧本振与描述符槽。|
|`--max-targets N`|16|1…16。最多接收 32 条 count 观测，转发前裁到 N。|
|`--lo-host, --lo-port, --lo-board`|台架 `192.168.10.1`、5000、1|MLF1 请求的目的 IP、端口、板号。|
|`--lo-bind, --lo-local-port`|台架 `192.168.10.100`、12000|本振客户端绑定此端点收发，板端向该端口回送 48 B 应答。|
|`--lo-mode, --lo-sync-status`|台架 `burst`、开启同步|发送 `PUSH_BURST`。用 `STATUS` 读取活动配置版本和上次已完成的变更序号，据此选择下一未用序号。|
|`--lo-version, --lo-first-sequence`|默认 1、1|手动指定已提交的配置版本与首个未用的非零变更序号。三板示例使用 `--lo-sync-status`。|
|`--lo-ack-timeout-ms, --lo-retries`|默认 0 ms、3 次重发|台架把应答超时设为 200 ms。超时重发相同请求，沿用同一变更序号，板端可重放最近的变更应答。|
|`--lo-offset-us U`|0.0 µs|叠加到各槽起点的公共偏移。按机箱触发原点、已配置的帧/PRI 窗和实测链路延迟填写。|
|`--lo-bias-mode isar/none`|`isar`|`isar` 使用偏置时间项，`none` 只用距离往返时间及公共偏移。|
|`--bias-khz LIST`|`20000,45000`|非空、逗号分隔的有限数值，按输出槽循环，单位 kHz。需与 Tcl 16 槽和 MATLAB 的 Hz 设置对应。|
|`--dry-run`|关|仍须接收 RV，照常写四个文件，仅模拟准备，不发 HRRP 或本振 UDP。|
|`--max-frames N`|0|计数唯一且向前的有效 RV 帧，0 为不限，可 Ctrl+C 结束。|
|`--output DIR`|必需|可与已生成的 schedule 共存。四个 relay 日志中任一已存在就拒绝启动。不可用重启 relay 追加下一批。|

**AMD 单光口启动示例。** 先用 3.1 写好 `session_B01/epoch_schedule.json`。在 AMD 的两个 PowerShell 窗口分别启动 viewer 和 relay。relay 启动时通过 `STATUS` 确认本振板 `armed=1, rf_ready=1, rf_fault=0` 并同步版本和序列号。看到 `READY HRRP` 与 `READY RV` 后再发射。

```powershell
Set-Location D:\FPGAproj\47DR_ISAR_HRRP_UDP
$sess = 'D:\MatlabRepo\RV_ISAR_Path\results\session_B01'
python repo/script/hrrp_realtime_isar_viewer.py --bind 192.168.10.100 --port 12001 --peer 192.168.10.2 --board 2 --source-port 5000 --output "$sess" --max-frames 1 --save-png
```

```powershell
Set-Location D:\FPGAproj\47DR_ISAR_HRRP_UDP
$sess = 'D:\MatlabRepo\RV_ISAR_Path\results\session_B01'
python repo/script/rv_hrrp_host_relay.py --rv-bind 192.168.10.100 --rv-port 12002 --rv-peer 192.168.10.3 --rv-board 3 --hrrp-host 192.168.10.2 --hrrp-port 5000 --hrrp-board 2 --lo-host 192.168.10.1 --lo-port 5000 --lo-board 1 --lo-bind 192.168.10.100 --lo-local-port 12000 --lo-mode burst --lo-sync-status --lo-ack-timeout-ms 200 --epoch-schedule "$sess\epoch_schedule.json" --output "$sess" --max-frames 2
```

若只测试固定间隔的 RV 接收和文件写入，可在新会话将命令的 `--epoch-schedule "$sess\epoch_schedule.json"` 换为 `--dt-sec 0.0344 --dry-run`。此数值假定场景中相邻 RV 段起点相隔 33.2 ms、ISAR 延迟 1.2 ms 且 RV 参考偏移为 0。固定间隔模式对末条 RV 也写预测行；上台的压缩双帧示例使用计划文件。

三板联调时，relay 写 `lo_delays_us.csv`，先提交成像参数，再发送本振请求。本机提交成功分别记为 `hrrp_sent=true` 和 `lo_sent=true`，本振板接受请求还须有 `lo_result=0`。连续两帧的帧沿仅相隔约 33.2 ms，短于 200 ms 的应答超时。即使重试成功，仍按板端实际就绪时刻判定该帧是否赶上截止期。

**帧与本振契约。** RV 外头为 16 B 网络序 `!BBHIIHH`（版本 1、flags 3、板号、线缆帧号、sequence、载荷字节数、reserved 0）。载荷小端，每目标两个有符号 int32 距速原码，末尾两个 uint32 为目标数与板端处理周期。解码每个原码除以 32。相对上一已收帧，按模 2³²计算的正向增量应小于 2³¹。旧帧、重复帧跳过。缺失的 RV 不补发。对于有后继的 RV，按 `R+v·dt` 外推，正距离率表示远离，输出 Q5 距离按最近值半数进位裁至 0…4320000，速度原码裁至 −217600…217600。成像参数包同外头，目标帧号 `(RV帧号+1) mod 2^32`，沿用 RV sequence。载荷每目标小端 `uint32 R, int32 V`，末字为小端 uint64 目标数。板端按 FIFO 到达顺序使用，重复发送可能多占一组。

**十本振线上格式（PDAC 审计）。** relay 用下一帧起始量化距离计算各槽时延 `start_us = lo_offset_us + (2R/c − bias_Hz/K) × 10^6`，`none` 时取 `bias_Hz=0`。扫频为 12→18 GHz，脉宽 100 µs，`c=3e8`。以各 PRI 起点为零，用 `round(start_us × 400)` 将时延量化为 2.5 ns 的整数倍。本振按 `--order` 指定的顺序取前十个预测目标，不足十个时为其余槽安排合法的停放时延，并在清单中记录槽号。把同一行按槽序静态复制 32 次，得到 32×10 延迟字。主机只做跨帧预测，本帧逐 PRI 的频域窗口外推由 HRRP_UDP 在板上完成。

MLF1 `PUSH_BURST` 的应用载荷为 **323 个大端 uint32，共 1292 B**。前三字依次为 Opcode 12、配置版本、CRC-32/ISO-HDLC。CRC 覆盖其后 320 个大端延迟字的字节，按每行十槽、共 32 行排列。UDP 数据报另有 16 B 应用外头。应答共 48 B（16 B 外头 + 32 B 应答字），按请求序号、操作码和结果码核对。成功应答确认板端接受请求，实际开始播放的序号可从 `BURST_STATUS` 核对。协议依据为 `PDAC:DDS_MultiLFM_UDP/FPGA/docs/MULTILFM_UDP.md`。

|relay 文件|逐条写入的内容与使用方法|
|---|---|
|`rv_frames.csv`|有表头，每帧每个原始目标写一行。列顺序为 `rx_unix_ns,frame_id,sequence,proc_latency_cycles,proc_latency_us,target_index,range_m,vel_mps,r_q5,v_q5`。`target_index` 从 0 起。`proc_latency_us=cycles/200`。`rx_unix_ns` 为主机接收时刻，保留整数精度。|
|`rv_frames.jsonl`|每个有效 RV 一行 JSON，含 `board_id,frame_id,sequence,target_count,proc_latency_cycles,proc_latency_us,rx_unix_ns,targets`。每个目标含 `range_m,vel_mps,r_q5,v_q5`。|
|`frame_manifest.jsonl`|每个有效 RV 一行，基础键 `rx_unix_ns,rv_frame_id,rv_sequence,hrrp_frame_id,sequence,dt_sec,hrrp_sent,lo_sent,status`。有后继时另有 `targets_q5`（槽序 [R,V] 原码）、`lo_delays_us`（有符号原始计算值）、`hrrp_board`。burst 模式记录 `lo_sequence,lo_version,lo_ticks_10,lo_parked_slots`，启用应答时核对 `lo_attempts,lo_result,lo_reply_version`。本振失败记 `status=lo_error`，此时成像参数可能已发送。`no_next_epoch` 时 `dt_sec=null` 且不写本振行。另有 `dry_run/sent/send_error`。|
|`lo_delays_us.csv`|**无表头，每条可预测的 RV 一行，恰好 16 列**，按输出槽写绝对起点 µs（未量化的十进制值）。空字段表示闲置或按旧单行格式不可编码。实际发送的十槽量化行见清单的 `lo_ticks_10`。当 `status=no_next_epoch` 时没有对应行，不能用物理文件行号当帧号。|

**`hrrp_realtime_isar_viewer.py`** 依赖本仓同目录的 `hrrp_udp_receive.py`、NumPy。GUI 或 PNG 另需 Matplotlib。接收进程请求 16 MiB socket 缓冲，在 `READY HRRP` 行打印实际值。先独占创建完整 BIN，关闭后追加索引，再把文件定位信息交给单独显示进程。显示进程积压时只保留最新帧。

|viewer 参数|默认|含义|
|---|---|---|
|`--bind, --port`|`0.0.0.0`、12000|PC 接收地址与本地端口。|
|`--peer, --source-port`|`192.168.10.1`、不限制|允许的源 IP/主机名及可选的实际板端源端口。|
|`--board`|1|接收外头的板号。|
|`--output DIR`|必需|BIN 和可选同名 PNG 所在目录，`hrrp_frames.jsonl` 以追加模式打开。|
|`--max-frames N`|0|完整保存的 CPI 数，0 为不限，Ctrl+C 可退出。丢包时可能一直等待指定数量。|
|`--idle-reset S`|5.0 s|两个选定对端来包间隔达到该值，在后一个包到达时重置重组状态。0 禁用。|
|`--no-gui, --save-png`|均关|关闭实时窗口、保存被显示进程取到的帧图，两开关可组合。无 GUI 时为所有目标计算指标。一张图最多 10 个目标。|

需要无图窗运行并留图时，在 viewer 窗口使用下面一条命令。同一个本地端口只运行一个接收器。

```powershell
Set-Location D:\FPGAproj\47DR_ISAR_HRRP_UDP
python repo/script/hrrp_realtime_isar_viewer.py --bind 192.168.10.100 --port 12001 --peer 192.168.10.2 --board 2 --source-port 5000 --output D:\MatlabRepo\RV_ISAR_Path\results\session_B01 --no-gui --save-png --max-frames 1
```

`hrrp_frames.jsonl` 每个完整 CPI 一行，含 `cpi,frame,rx_unix_ns,targets,r_q5,v_q5,bin_file`。`cpi` 来自内头，`frame` 是成像板 UDP 外头号，`rx_unix_ns` 是重组完成后取的主机时间。两种板端计数与 relay 预期生效帧号须对照触发记录。`bin_file` 格式为 `cpi_{cpi:08x}_frame_{frame:08x}_{rx_unix_ns}.bin`。退出统计 `saved, discarded, duplicates, display_replaced`。显示替换只影响图与显示指标。网络丢帧会影响 BIN。实时图在已对齐 HRRP 上做方差选参考的单位相位补偿，慢时间 8 倍补零和 FFT（32→256），图示 −60…0 dB，纵轴为 cycles/pulse。终端输出 `peak_power, snr_db, entropy`（峰功率、相对其余像素平均功率的峰值 SNR、自然对数熵）。PNG 数可少于 BIN 数。

**`[iq, meta] = read_hrrp(file)`**。`file` 是必填的单个完整 HRRP 应用帧路径，不带 UDP 外头。文件小端，偏移 0 为 `HRRP`，4/5 为 uint8 版本 1、目标数 N（1…16），6 为 uint16 头长，8/12 为 uint32 CPI 和载荷字节数。每个 12 B 描述符依次为槽号、距离、速度原码，槽号递增 0…N−1。头部补零至 `8*ceil((16+12*N)/8)` 字节。载荷 `32*1024*8*N` 字节，目标→脉冲→距离→I/Q，I 和 Q 各为小端 int32。头、补零、目标顺序、长度及尾随字节均有校验。

输出 `iq` 为 `32×1024×N` complex double，保留有符号 IQ 码值（N=1 时 MATLAB 可显示二维）。`meta.cpi, meta.targetId, meta.rangeQ27_5, meta.velocityQ27_5` 保存原值。Python 解码顺序为 `[target,pulse,range]`。以下示例使用仓库测试台的 BIN 检查 MATLAB 入口。

```matlab
fpgaRoot = 'D:\FPGAproj\47DR_ISAR_HRRP_UDP';
addpath(fullfile(fpgaRoot,'repo','script'));
[iq,meta] = read_hrrp(fullfile(fpgaRoot,'reports','hrrp_rtl','hrrp.bin'));
disp(table(meta.targetId(:),meta.rangeQ27_5(:)/32,meta.velocityQ27_5(:)/32, ...
    'VariableNames',{'slot','rangeM','velocityMps'}))
imagesc(0:1023,0:31,abs(iq(:,:,1))); axis xy
```

### 3.5 多帧加速度拟合与微动识别

**`result = md_zt_eval_measured_session(sessionDirOrData, options)`**

|输入|契约|
|---|---|
|`sessionDirOrData` 为目录|根目录至少有一个 `cpi_*.bin`，直接读取并校验内头，按 `cpi` 数值升序排列，重复 CPI 报错。目录扫描不递归，`hrrp_frames.jsonl` 不参与自动定时。|
|`sessionDirOrData` 为标量结构|`hrrpFrames` 为非空结构数组或 cell。每帧有 `iq`（32×1024×N 有限数，N=1…16）、`cpi`（uint32 范围）、`rangeM, velocityMps`（各 N 项）、`epochSec`（ISAR 首脉冲时刻 s，可由选项覆盖）、可选 `targetId`（默认 0:N−1，同帧唯一）。|
|可选 `rvMeasurements`|结构或表，字段 `epochSec, rangeM, velocityMps`。可按历元给标量时刻及多目标向量，按观测给等长向量，或在结构内给 K 个时刻与 K×N 距速矩阵。两个距速数组须同形且有限。|
|`options`|可省、`[]` 或标量结构，空字段按默认，见下表。|

|函数选项|默认|含义与单位|
|---|---|---|
|`targetIds`|全部已建航迹|唯一、非负的航迹编号向量。选首次出现的零基航迹 ID。|
|`associationGateM`|500 m|跨帧及 RV 关联允许的最大距离残差。|
|`frequencyBiasHz`|[20e6,45e6] Hz|按**当帧描述符**零基槽号循环。与现场实际配对，尤其注意换槽。|
|`frameEpochsSec`|`[]`|按 CPI 数值升序，逐个给 ISAR 首脉冲物理时刻，必须有限且互异。|
|`hrrpFrameIds`|目录模式默认用 CPI 值|按相同顺序给在 RV 计划中的生效线缆帧号（唯一、0…2³²−1）。用于独立计数、漏帧、回卷。|
|`isarDelaySec, rvRefOffsetSec`|`board.rv.Na*board.rv.Ta`（默认 1.2 ms）、0 s|无计划时用于分别定位 ISAR 和 RV。存在计划时读取文件中的 `isar_delay_s, rv_ref_offset_s`，优先于这两个选项。|
|`rcmcShifts`|`[]` → 每脉冲 0 bin|板内**已施加**的位移。可给全场通用 32 元向量、32×K、32×K×槽，或 K 项 cell（每项 32×当帧 N）。K 轴按 CPI 升序。BIN 不含位移，缺记录时按零建相位参考。|
|`gateHalfWidthBins`|`ca_chain` 的 3 bin|最大能量距离单元左右各取的 bin 数，非负整数，遇边界截断。|
|`slowTimeZeroPaddingFactor`|8|方位 FFT 补零倍数，正整数。默认每幅 256×1024，保存到 `isarImages` 的是归一化幅度像。|
|`idCfg`|`struct()`|传给 `isar_tip_motion_cfg` 的识别参数覆盖。`lambdaM` 缺省用当前波形波长，`prfHz=1/Ta`、`dwellSec=Na*Ta` 由本函数写入。|
|`enablePlot, figureVisible`|`false, 'on'`|绘制轨迹、加速度/识别两幅图。可用 `'off'` 隐藏。|
|`includeVarianceImage`|`false`|额外返回同帧 `VARIANCE_UNIT` 对照图。识别取 `MODEL_CA` 的门内峰。|

识别器基础设置可直接以 `disp(isar_tip_motion_cfg())` 查看。当前默认 `tipLeverM=0.75, dwellSubSamples=8, sampleStepSec=0.1, minFrequencyHz=0.30, maxFrequencyHz=4.90, minAngleDeg=0, maxAngleDeg=25, peakFftPoints=512, parsimonyF=10, spinFitRmsMaxHz=10, swingDecisionDeg=0.20`。可选 `swingPromotionF` 缺省随 `parsimonyF`。等间隔有效峰值会更新采样步长，并在奈奎斯特频率高于搜索下界时收紧搜索上限。

**目录时间来源按以下顺序取值。** 所有已存在的 plan、manifest、CSV 都会被解析并检查，优先级只决定时间来源。显式时间也不能掩盖格式损坏的现有日志。

1. `options.frameEpochsSec` 指定各 CPI 的 ISAR 首脉冲时间。若未指定 `hrrpFrameIds`、显式历元数和已记线缆号数相同、且 CPI 并非全在日志号中，代码允许按记录顺序配对。见 `timing.pairedByIndex`。其余情况默认按 CPI 配号。
2. `epoch_schedule.json` 的 `epochs` 是 RV 段起点。`first_frame_id` 缺省 0，按 uint32 回卷编号。加 `isar_delay_s` 得 ISAR 时刻，加 `rv_ref_offset_s` 得 RV 测量时刻。
3. `frame_manifest.jsonl` 从首条 RV 的相对起点 0 开始。每条 `RV(k) → HRRP(k+1)` 用 `dt_sec−isarDelaySec+rvRefOffsetSec` 恢复 RV 段起点差，可沿已知边正反补齐。`dt_sec=null` 不提供时差。该读取器只用帧号与 `dt_sec`，操作员须另核对 `status` 和实际锁存情况，排除误配帧。存在有效帧覆盖缺口时须补显式映射/时刻。
4. 只有 `rv_frames.csv` 时，按每个帧号首次出现的 `rx_unix_ns` 相对首行换算起点，再加 ISAR 延迟，并发 `MD_ZT:HostClock` 警告。压缩播放、人工换批时用计划或显式时间。只有 BIN 时必须提供 `frameEpochsSec`。内存输入则用显式时间或各帧的 `epochSec`。

`rv_frames.csv` 的十列均必需，代码还校验 SI 距速与 Q5/32 一致。无法映射时刻的 RV 行会被排除。检查 `result.sessionInfo.timing.numMappedCountRows/numCountRows`、`hrrpFrameIds, pairedByIndex` 和 `epochSource`。两个独立计数器碰巧数值相等也不能证明帧对应正确。冷启动第一幅图常对应**计划的第二个历元**。逐帧对照本轮触发、manifest 的 `targets_q5`、BIN 描述符和两端就绪记录，再显式给出映射。遇丢帧时不要按目录行数平移。

**跨帧关联与成像。** 描述符按物理历元排序，用最近一次已见的 R、v 匀速预测当前距离。在距离门内先最大化一对一配对数，再最小化总距离差。未关联的槽开新航迹，同号已用时分配新的 ID。RV 在自己的测量时刻做同类关联，优先锚定同帧、否则选择最近已见的 HRRP 历元。加速度拟合优先取关联的原始 count 测量，缺测帧用锁存距速补齐。至少三个不同测量时刻用距离二次拟合（`range_quadratic`）。两个时刻用速度斜率（`velocity_slope`）。仅一个时刻用零加速度（`single_epoch_cv`）。拟合观测历元数与有效成像帧数可以不同。

`MD_ZT` 从 BIN 描述符与 `frequencyBiasHz` 重建本振先验。它不读取 `lo_delays_us.csv`，也没有传入 relay 的 `--lo-offset-us` 或机箱版本的选项。若现场设置额外偏移，应先确认它仅折算触发零点，或已经过独立标定，与 `2R/c − bias/K` 的物理起点一致。存在真实残余偏移时，以 UXR 记录为准，暂缓解释模型相位和识别结果。

每帧取实际锁存的 R、v、本帧槽的频率偏置和拟合加速度构造 `MODEL_CA` 相位参考。板内已经进行了选窗、色散补偿、距离 FFT、裁切和 G6 RCMC。主机直接对回传的 HRRP 补慢时间相位并做方位 FFT。`rcmcShifts` 只参与相位参考，不对 IQ 再做一次距离搬移。每帧在最强能量距离单元附近的门内累加功率、估计一个多普勒峰。若噪声或其他散射点主导此门，需要检查 `gateCenterBins` 与图像后解释识别结果。

|`summaryTable` 列|解读|
|---|---|
|`targetIndex, numFrames`|稳定航迹 ID、有有限峰值的帧数。|
|`fittedAccelMps2, velSlopeAccelMps2`|实际成像用加速度、独立速度斜率校验值，单位 m/s²。后者不足两时刻为 NaN。|
|`rangeFitRmsM`|可辨距离二次拟合的残差 RMS（m）。降级拟合为 NaN。|
|`selectedMode`|H0 锥尖无可辨周期运动、H1 纯进动、H2 纯摆动、H3 进动叠加摆动。轴对称纯自旋可能表现为静止锥尖。|
|`fpHz, alphaDeg, swingAmpDeg, fwHz`|依次为进动频率、进动半角、摆幅、摆频。|
|`status`|每航迹至少 9 个有限峰才进入识别并置 `"OK"`。`<9` 时为 `"INSUFFICIENT_FRAMES"`，`selectedMode=""`，四个模式参数 NaN，`identification=[]`。图像、轨迹和已有加速度估计仍返回。|

`result.perTarget` 含 `targetIndex, tFrames, cpi, targetId`（当帧真实槽）、`rangeM, velocityMps, tracksHz, gateCenterBins, isarImages, varianceIsarImages, identification, aHat, accelerationSource, status, fitRecord`。`fitRecord` 列为 `epochSec, rangeM, velocityMps, isCount`。`sessionInfo` 含 `directory, epochSource, hrrpFrames, processingSettings, waveform, dopplerHz`，目录模式另有 `timing`。`figureHandles` 存图柄。函数自身不写盘。

**`run_md_zt_measured_session.m`** 读取 `sessionDir`（缺省 **`MD/results/measured_session`**，不同于 AWG 默认目录）及 `evalOptions`（缺省 `struct()`）。透传以上函数选项，脚本将未给出的 `enablePlot` 设为 true，额外支持 `enableSave=false`、`saveDir=sessionDir`（保存时生效）。输出 `measuredSessionResult` 并打印汇总。启用保存后导出 `measured_md_zt_summary.csv` 和 160 dpi 的 `measured_md_zt_tracks.png, measured_md_zt_summary.png`。保存且要求不显示时会创建隐藏图、导出后关闭，返回空图柄。重复导出相同文件名可能覆盖旧结果。

下面以阶段 B 的**两次 RV、一次有效 CPI、无漏帧**为前提，演示函数及脚本。只有在核对惟一 BIN 的描述符及触发归属后应用这段映射。`first_frame_id` 无须等于成像板第一幅图的 CPI。

```matlab
mdRoot = 'D:\MatlabRepo\MD_ZT';
run(fullfile(mdRoot,'startup_project.m'));
sessionDir = 'D:\MatlabRepo\RV_ISAR_Path\results\session_B01';
plan = jsondecode(fileread(fullfile(sessionDir,'epoch_schedule.json')));
assert(numel(plan.epochs)==2 && numel(dir(fullfile(sessionDir,'cpi_*.bin')))==1);
evalOptions = struct('hrrpFrameIds',mod(double(plan.first_frame_id)+1,2^32));
check = md_zt_eval_measured_session(sessionDir,evalOptions);
disp(check.perTarget(1).fitRecord)
evalOptions.enablePlot = false; evalOptions.enableSave = true;
run(fullfile(mdRoot,'code','run_md_zt_measured_session.m'));
disp(measuredSessionResult.summaryTable)
```

**`test_md_zt_measured_session()`** 是 `MD/tests/test_md_zt_measured_session.m` 的无参、无返回值函数。运行后在临时根目录写 `cpi_*.bin, rv_frames.csv, frame_manifest.jsonl`。另建 `pair/`（双 CPI 及 AWG 计划）、`bins/`（仅 BIN）、`ch3/` 和 `ch3_ch4/`（容量计划），结束清理临时目录。特意反序命名 BIN、交替交换目标槽，并用负速度校准轨检查字节序与 IQ 维度。11 个物理历元的合成轨应识别为 H1，已知加速度 1.5625 m/s²。短会话验证两幅图、速度斜率、`INSUFFICIENT_FRAMES`。夹具为首个 CPI **预置了锁存参数**，所以测试中的两帧有两幅图，与空队列启动的阶段 B 不同。成功打印 `PASS test_md_zt_measured_session`，失败抛断言。

```matlab
mdRoot = 'D:\MatlabRepo\MD_ZT';
run(fullfile(mdRoot,'startup_project.m'));
addpath(fullfile(mdRoot,'tests'));
test_md_zt_measured_session()
```

## 4. 分阶段上台 SOP

### A　先验单支路，再连闭环

1. 按第 2 节核对两块采集板的 BIT/LTX/XSA/ELF 与时钟锁定情况。若 VIO 板上电地址与十本振固定地址重合，先单独配置该板再并网。在 AMD 的 `以太网 5` 核对 MTU 9000 及三板各自的 IP/MAC 映射。在**公共触发未开放**时，用 3.3 的两条 `-status_only` 命令分别读取 count、HRRP_UDP 的 VIO，用 MLF1 `STATUS` 读取本振板状态并记初值。软触发测试请单独进行，随后重新确认下一次 count 的线缆号。
2. 在本振机箱预置已知十槽起点、频带、100 µs 脉宽与 1 ms PRI。将机箱合路射频送 UXR，将用来定义起点的同步参考送外触发。预检单个 PRI 时以该 PRI 的开始为测量零点。完整联调若以公共帧沿触发，须在机箱/仪器时基上明确并核实 RV→ISAR 偏移。3.2 的评测器按每个 PRI 分组，不能把整段 1.2 ms 前导误当第一 PRI。
3. 用 3.2 在线示例抓 1.2 ms，并复核报告的 `sampleRateHz, timeOriginSec, numPulses`。逐 PRI 期望十个启用目标时检查 `matchedCount=10, missingCount=0, extraCount=0` 和 `verdict="PASS"`。若要验 32 个 PRI，再设 `captureDurationSec=32.5e-3`，确认 UXR 记录深度和主机内存（40 GSa/s 时 13 亿点，仅 single 电压约 5.2 GB）。用保存的 `capture.mat` 经 `file` 模式复核。
4. **通过条件**为能把已知槽映射到十个实测峰，公共偏置与绝对时延符合当次标定，且两板状态符合第 3.3 节。`absToleranceSec=Inf` 时，`PASS` 只覆盖已启用的门限。若已知目标并非默认十个距离，把实际 `targetRangeM, frequencyBiasHz` 传给评测器。

### B　两次连续触发，一次有效成像

1. 运行 3.1 双帧的 `scheduleOnly=true` 示例。以计划 `[0,1.9]` s、`rvRefOffsetSec=0`、零间隙为例，预期 `dt_sec=1.9012`，实际帧沿间隔 33.2 ms。核实 `batchTable` 为一批两帧、样本总数 4,249,600,000。默认两目标场景可用于链路检查，结合 `lo_parked_slots` 区分目标与停放槽。十目标验收时，生成计划前按 3.1 普通模式示例设置场景。
2. 在 AMD 准备本振配置，按第 2 节选单次模式与首帧表或首沿门控。确认 CH3 为 `isar_frame_sync`，CH4 为 `frame_sync`。释放准备程序的 12000 端口，启动 3.4 的 viewer 和 relay，确认 `READY`。执行 3.3 的 count 和成像板配置命令，回读 count 的 240000 点设置和成像板的 `host_mode=1, queue=0, delay_us=1200`。`clear_sticky` 只清黏滞标志，成像参数 FIFO 需单独核对。
3. 回到**生成该计划的 MATLAB 窗口**，用原工作区启动单次发射。

```matlab
scheduleOnly = false;
run(fullfile(rvRoot,'code','hil_run_multiframe_batch_tx.m'));
```

4. 第一次 count 回传 RV1 后，AMD relay 预测第二帧 ISAR 起点，向成像板提交参数，再向本振板发送同帧 `PUSH_BURST` 并核对应答。第二个 CH4 帧沿触发 RV2 及成像采集延迟。1.2 ms 后，CH3 上升沿触发本振单次播放，成像板应同步开始采 32 个 PRI。核对本振实际播放序号、采集起点与首幅有效图，viewer 应保存一份完整 BIN 并给出实时图或 PNG。
5. **核对两帧的产物。** `rv_frames.jsonl` 应有两条。manifest 第 1 条的 `targets_q5` 对应唯一 BIN 的描述符，末条 `no_next_epoch`。`lo_delays_us.csv` 一行。`hrrp_frames.jsonl` 一条。比较槽序、量化距速、机箱实际使用的版本/时延，确认 `discarded`、板端异常计数无新增。运行 3.5 阶段 B 读回示例。`numFrames` 至多 1，短会话不能给出有效的 H0–H3 判决。若缺包，有限帧数的 viewer 会等候，保留日志后 Ctrl+C 结束。

### C　按物理时间积累 2 s 或 5 s，逐航迹拟合

1. 新会话重新核实 `firstFrameId`，采用 3.1 普通模式示例。需要**从首幅至末幅相隔 2 s、且至少 11 幅有效图**时，设 `allFrameEpochsSec=0:0.2:2.2`（12 次触发，理想无丢失时为 11 幅，成像物理跨度 2 s）。5 s 取 `0:0.2:5.2`（27 次触发，26 幅）。若只规划 `0:0.2:2.0`，则 11 次触发、最多 10 幅有效图。真实每航迹的有限峰数仍以 `numFrames` 为准。
2. 将 3.4 两个终端的 `$sess` 同步改为 `session_C01`，把 `--max-frames` 分别改成 relay 的触发数、viewer 的预期成像数，或均取 0、最后人工结束。各终端只启动一次。确认 `--epoch-schedule` 指向本轮 `epoch_schedule.json`，按 AMD relay 的配置版本及变更序号核对本振实际播放帧。使用与阶段 B 相同的单次模式与 CH3/CH4 配对。保持板端帧计数、参数队列、接收进程跨批连续。完成一批并核对两端已准备好后，再按回车让 `batchIndex="all", autoContinue=false` 继续。分批上传产生的墙钟间隔不进入外推或拟合。
3. 在 C 的 MATLAB 窗口把 `scheduleOnly=false` 后再次执行发射脚本。每批检查 count 帧号、两端锁存、BIN 数、丢弃和错误计数。发现漏触发、配置迟到、FIFO 错位或板端计数器重启时，标记受影响帧并重新建立触发对应关系。不要把下一条迟到参数当作后继帧的正确配置。
4. **无缺帧、CPI 不回卷且已确认两端时序**时，可用以下命令按清单和实际 BIN 描述符再做逐帧校验，形成 `hrrpFrameIds`。若未满足前提或断言失败，用触发与两端状态恢复真实映射，剔除无效采集或另开干净会话。不要为凑齐行数填造历元。

```matlab
rvRoot = 'D:\MatlabRepo\RV_ISAR_Path'; mdRoot = 'D:\MatlabRepo\MD_ZT';
run(fullfile(mdRoot,'startup_project.m'));
addpath('D:\FPGAproj\47DR_ISAR_HRRP_UDP\repo\script');
sessionDir = fullfile(rvRoot,'results','session_C01');
lines = strip(readlines(fullfile(sessionDir,'frame_manifest.jsonl')));
rows = cellfun(@jsondecode,cellstr(lines(lines~="")),'UniformOutput',false);
used = rows(cellfun(@(r) strcmp(r.status,'sent') && r.hrrp_sent && r.lo_sent && r.lo_result==0,rows));
bins = dir(fullfile(sessionDir,'cpi_*.bin'));
plan = jsondecode(fileread(fullfile(sessionDir,'epoch_schedule.json')));
assert(numel(bins)==numel(used) && numel(used)==numel(plan.epochs)-1);
metas = cell(size(bins));
for k = 1:numel(bins)
    [~,metas{k}] = read_hrrp(fullfile(bins(k).folder,bins(k).name));
end
[~,ix] = sort(cellfun(@(m) m.cpi,metas)); metas = metas(ix);
for k = 1:numel(used)
    m = metas{k}; r = used{k};
    expectedWire = mod(double(plan.first_frame_id)+k,2^32);
    assert(r.hrrp_frame_id==expectedWire && isequal(reshape(r.targets_q5,[],2), ...
        [m.rangeQ27_5(:),m.velocityQ27_5(:)]),'清单与回传描述符不一致');
end
evalOptions = struct('hrrpFrameIds',cellfun(@(r) r.hrrp_frame_id,used), ...
    'enableSave',true,'enablePlot',false);
run(fullfile(mdRoot,'code','run_md_zt_measured_session.m'));
disp(measuredSessionResult.summaryTable)
```

5. **检查识别所用的时轴与观测。** `sessionInfo.epochSource` 应为计划或显式物理时间，检查 `fitRecord.isCount`、拟合残差及速度斜率，逐帧审查换槽后航迹连续性。每航迹 ≥9 个有效峰才报告 H0–H3。若实验目的是 11 帧以上，再单独检查 `numFrames>=11`。已知模拟场景可将预设运动与选中模型、轨迹及频率作对照。`status="OK"` 表示识别器已运行。

### D　抓取 ILA 并逐帧验两条截止条件

1. 使用独立新会话，复用 B/C 的正确触发与录制配置。要验连续吞吐，选**同一播放段内相邻的两次有效成像**。例如空队列启动后以 `multi_batch`、`ch3_ch4`、`maxBatchSamplesAwg=8e9`、`framesPerBatch=3` 规划起始三帧，先确认零间隙时批表的 6.3744 GSa 在 8 GSa 内，再运行。前导一次 RV 后有相邻两幅可比。若 ILA 深度仍未填满，继续提供有效 CPI。跨人工换批间隔的样本只能说明该间隔下的表现。
2. 在开放触发前，以 3.3 的 `hrrp_ila_export.tcl` 武装 `u_ila_isar_perf`，另一个终端/仪器记录公共触发、本振与成像板参数到达/就绪、实际使用版本及开始采集。性能 ILA 位于成像板 200 MHz 时钟域，触发至 DDR 的板内时间要查其触发观测点。外部公共沿与板内延迟后事件须在同一参考下对应。
3. 用 `hrrp_stage_timing.py` 解码，检查目标数、CPI、有效位、阶段边沿和完整性。检查末个 HRRP 的有效输出握手。`processing start to last IQ`、`last IQ to MAC complete`、PC 完整收包各自记录。解码 CSV 的 `ok` 表示该测量端点齐全。它不自动比较不同 CPI 的截止事件。

|`Master_Plan` 截止条件|实测判据与证据|
|---|---|
|**配置截止**|按主计划，以第 N 个 CH4 公共帧沿为配置截止，两端均需备好配置 N。用同一时基记录两个就绪时刻，并按各自的实际锁存沿复核建立时间、版本、槽序和首样点。单次模式的 CH3 沿在 ISAR 起点，模式 A 的 CH3 沿在帧起点。`proc_latency_us` 仅反映测速板计时。迟到或错版即标该成像帧无效。|
|**处理截止**|`处理完成(N) ≤ DDR写完(N+1)`。处理完成取 N 的**末个有效 HRRP 输出握手**。在同一连续抓取中用 N 的末 IQ 时间戳（`perf_timestamps` 槽 5，确认对应末个有效握手）与下一真实帧的 DDR ready 时间戳（槽 3）比较，各自的 `perf_timestamp_valid` 位必须有效。裕量为下一帧 DDR ready 减本帧末 IQ，按 200 MHz 换算，有符号裕量 ≥0 才满足。固定 1/1.2 ms 测速段、无空闲时预算分别 33/33.2 ms，DDR 就绪至调度开始的等待也占预算。有间隙则用实际相邻写完事件。|

逐帧报告最小裕量、丢弃、缺帧和持续积压。对两端就绪缺少观测、只抓到一个 CPI、下一帧写完时间无效或跨硬件复位的记录，结论记为“证据不足”。应另外核对 DDR 槽最后一次原始读、释放、下次写入的顺序，以及 MAC 完成和主机完整收包的交付情况。在 FPGA 仓库可用下列命令查看主计划原文。

```powershell
Set-Location D:\FPGAproj\47DR_ISAR_HRRP_UDP
git show origin/Master_Plan:docs/HRRP_UDP_MASTER_PLAN.md
```

## 5. 会话布局、故障与验证边界

### 文件落点

以下为一次完整实验的归档布局。各入口实际写入位置可能不同，尤其要单独关联 UXR 结果。`session_XX` 是示意名，`cpi_*` 行各代表多个文件。独立模块只产生自己负责的产物。

```text
RV/results/
├── session_XX/
│   ├── epoch_schedule.json                  AWG 整场计划
│   ├── rv_frames.csv                        relay 原始 RV，逐目标
│   ├── rv_frames.jsonl                      relay 原始 RV，逐帧
│   ├── frame_manifest.jsonl                 RV → 下一次成像/本振配置
│   ├── lo_delays_us.csv                     16 槽，无表头
│   ├── cpi_00000000_frame_00000000_….bin    viewer 完整应用帧，实际编号以采集为准
│   ├── cpi_00000000_frame_00000000_….png    可选，只覆盖显示进程取到的帧
│   ├── hrrp_frames.jsonl                    每个已保存 BIN 一条索引
│   ├── measured_md_zt_summary.csv           MD 入口 enableSave=true
│   ├── measured_md_zt_tracks.png
│   ├── measured_md_zt_summary.png
│   ├── ila/                                 第 3.3 节命令指定此目录
│   │   ├── perf.csv                         HEX 原始 ILA
│   │   └── timing.csv                       stage_timing --out
│   └── uxr/                                 可选，人工归档对应支路原始目录的副本
└── lo_delay_yyyyMMdd_HHmmss_SSS/             UXR 脚本默认实际落点
    ├── capture.mat                          enableSaveCapture
    ├── report.mat                           以下四项由 enableSaveReport 写出
    ├── summary.csv
    ├── targets.csv
    ├── extra_peaks.csv
    └── diagnostics.png                      保存报告且已绘图时
```

`count_board_arm.tcl` 与 `hrrp_board_arm.tcl` 只向终端输出状态。rv/HRRP 终端统计、机箱 READY/版本、外触发波形、仪器设置都需在实验记录中与本次会话对应。Vivado 自身日志随运行目录生成。AWG `uploads`、计算函数的 `result` 和脚本的 `measuredSessionResult` 默认在工作区。viewer 的实时指标打印到终端。`MD_ZT` 读取会话根的 BIN 和定时文件，归档时保持它们同层。

### 故障速查

|现象|先查什么|处理与复核|
|---|---|---|
|count 有包，成像板无包或本振收不到应答|VIO 网络参数、源 IP/板号过滤或 AMD 本地端口占用|在 AMD 用 `Get-NetNeighbor -InterfaceAlias '以太网 5'` 对照第 2 节三板 IP/MAC。绑定地址均为 `192.168.10.100`。relay 在 12002 收 count（板 3）、用 12000 收发本振 MLF1（板 1），viewer 在 12001 收 HRRP（板 2）。检查 MATLAB 本振客户端是否仍占用 12000，核对成像板的 `ARP_peer_ready, host_mode, queue, reject_sticky`。|
|零星包但没有完整 BIN|MTU、光路由端口与服务器光口巨帧、源端口过滤、缺片、接收缓冲|确认全程 MTU ≥9000，核对 `rcvbuf`、`discarded/duplicates`、板端丢弃，比较完整 BIN 长度与头声明。`display_replaced` 增长时先看 `saved` 是否完整。|
|首幅像错目标，或总是错一帧|首个 B12 被锁存后提前启动配置 2、存在过期 FIFO 组、软件预检推进了 count 帧号|核对 `first_frame_id`、成像板队列与本振首帧表/门控。对照 `BURST_STATUS` 的实际播放序号、manifest 生效帧与 BIN 描述符。无效帧单列，恢复同步后用新会话。|
|本振早出 1.2 ms，或换批时仍反复输出|CH3 Marker 与机箱单次/循环模式配错|以 CH4 为零点同时观测 CH3 和本振。稀疏/双帧按第 2 节选单次模式，CH3 应在 ISAR 起点上升。模式 A 复核 480000 字静默期及 32 行设置，结束时发 `STOP`。|
|`no_next_epoch` 提早出现|线缆帧号不在计划，或中途重启计数|核对计划首号和模 2³²差。末帧该状态正常。部分批次采集仍按整场编号，勿将批次号填作首帧号。|
|10 个先验只配上两个峰、通道相对偏置错|HIL 两个点的默认场景、槽序或 Hz/kHz/µs 混用|按实际机箱启用槽和 `targets_q5` 给 `targetRangeM, frequencyBiasHz`。对照 relay 循环短表、Tcl 展开的 16 项、UXR 时间零点。|
|UXR 报 `hil:LoNyquist`、`MISSING` 或大量 `EXTRA`|采样率 ≤36 GSa/s、错读去斜低频记录、触发参考、PRI 窗或文件单位不正确|取 12–18 GHz 实 RF，查 preamble 的实测 `sampleRateHz`、记录首点与完整脉宽。缺绝对同步先看 `commonOffsetSec`。量化误差、幅度或匹配门限按既定实验要求核验。|
|绝对时延偏移相似，但相对误差合格|默认绝对容差无穷、线缆延迟或本振帧原点不同|以已知延迟/同步通路量定 `hardwareDelaySec`，留存未校正公共偏置，再用规定的 `absToleranceSec` 复核。解释 `--lo-offset-us` 时同时记录机箱的 PRI 零点。|
|外推距离随帧间隔系统漂移|`rv_ref_offset_s` 默认 0，或把 UDP 到达/处理时延当作 RV 测量时刻|用已知运动、同源触发的记录标定 RV 对应段起点/中点/其他时刻，独立记录结果就绪。将有符号秒值写入 `rvRefOffsetSec` 后生成新计划，按第 2 节公式核对。|
|CFAR 顺序跳变，航迹交换或分裂|同一 `target_index` 可能在不同帧对应不同物体，或门内轨迹交叉|对照 `targetId, rangeM, velocityMps, tFrames` 与 `fitRecord`，检查关联距离残差及 `associationGateM`。显示按距排序仍是帧内顺序，板端偏置始终跟随当帧槽。近距离交叉而证据不足时保留关联不确定性。|
|`INSUFFICIENT_FRAMES`、拟合残差 NaN|分别数有效峰和不同测量时刻|不足 9 个峰保留图、轨迹和可辨加速度，跳过识别。不足 3 个测量时刻检查 `accelerationSource`。先排查丢帧/错映射，再补采物理历元。|
|拟合离谱或出现 `MD_ZT:HostClock / MD_ZT:Epoch`|误用主机时钟、不同板的独立编号、缺时刻或重复 CPI|恢复 `epoch_schedule.json` 和正确的 `hrrpFrameIds`。必要时按 CPI 升序给 `frameEpochsSec`。比较 `numMappedCountRows` 与 `numCountRows`。|
|上传失败、只播第一批、第二批收不到|双标记沿用了 4 GSa 兼容预算、`batchIndex` 默认 1、`scheduleOnly` 遗留、会话里有旧日志|核对计划与实发的 `maxBatchSamplesAwg`、`batchTable.samplesAwg` 和实机可用段长。整场选 `"all"`。在同一个 relay 生命周期内换批。新参数用新目录。|
|抓数不出 CSV 或阶段 `incomplete`|触发点/器件错误、探针不是配对 LTX、有效事件未填满或抓取窗口截断|复核 `u_ila_isar_perf`、采集深度、HEX 和有效位。增加可观测的处理事件，保留完整相邻 CPI。`-immediate` 仅改变触发方式。|

### 离线已测与实机待测

|项目|已核实的证据及来源|仍需在本台架取得的证据|
|---|---|---|
|本振评测|已有运行记录显示 `tests/test_hil_lo_delay_eval.m` 中的以下 6 项通过，分别为 `nominal_full_size, single_delay_fault, missing_target, extra_chirp, three_pulse_jitter, mock_capture`。覆盖 40 GSa/s 合成十根射频、时延超差/缺峰/额外峰、抖动及模拟读数。加载器文件格式和导出字段已核对源码。|实际采集的 UXR preamble、采样时基、实际十路幅时一致性、整帧公共偏置和重复性。|
|AWG 与 MD|既有 MATLAB 记录核对了双帧 4.2496 GSa、十目标三帧 6.3744 GSa 规划，并以 `read_hrrp` 读通仓库测试台 BIN。已有 `test_md_zt_measured_session` 运行记录打印 PASS。其断言覆盖双帧计划、4/8 GSa 分批与回卷、11 帧换槽、负速度、Q5、独立浮点峰位、H1 及短会话降级。|真实 M8195A 段容量、单次播放、公共沿及换批。板端描述符与线缆事件映射、已施加位移、实测航迹和识别质量。|
|测速测距 count|**新版本实机已通过。** `myrftest_udp_vio_v1` 配套 FSBL、初始化 ELF 与 XSCT 启动脚本已上电验证。第 2 节 JTAG 和 COM 映射已实测固定。LMK 双 PLL 锁相、RFdc MTS 成功，count 与 AMD 经光路由双向 ARP 已通。|在三板同时在线时，核对 CH4 触发、12002 上的 RV 帧号与收发计数。|
|十本振 DDS_MultiLFM_UDP|`PDAC` 协议与客户端源码确认单次/循环行为，CH3 电平已与实板脚本核对。已用 relay 离线组包核对 1292 B 载荷、32 行静态复制与 CRC，并解析了合成的 48 B 成功应答。|在本台架用 AMD relay 核对 STATUS、48 B 应答与实际播放序号，测量 CH3 到首个 PRI 的时延及整帧输出。|
|匹配滤波 HRRP_UDP 与 ILA|已有 `reports/audit_dly_d2/PASS.json` 离线布线终审及 `tb/reports/trigger_delay_gate/sim_v1/PASS.json` 延迟仿真（1.2 ms 对应 240000 拍）。`reports/stream_validation/ila_test_capture.csv` 的 CPI 7、8 已用于验证解码入口与字段。|**待实板上电。** 核实预留 JTAG/串口，验证 PS、LMK、RFdc、DDR、VIO 配置及 ARP，再抓取实机 ILA 和完整 HRRP。|
|AMD 中控、viewer 与三板联调|既有 `offline_param_check/test_experiment_host_pipeline.py` 离线记录 10/10 通过，含 localhost UDP 转发与无 GUI 收包，其中 `WireTests`、`ImageTests` 共 7/7 通过。|**三板闭环待联调。** 核对单光口三路端口并发、巨帧丢包、缓冲与实时显示。逐帧比对本振应答及实际播放、成像板参数锁存和回传 BIN，测量十目标下 `Master_Plan` 两条截止条件的最小裕量。|

仪器地址、千兆链路、UXR 带宽、AWG 选件及 count 上电结果均采用台架已确认的记录。双端配置就绪、三板闭环和连续 33/33.2 ms 截止期仍待实机验收。
