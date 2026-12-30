# OEO 与 AWG 的 1 ms 同步检查

**12 月 27 日现场入口**　[实验操作表](OEO_EXPERIMENT_20261227.md) · [采集、补偿及成像程序](../bench/oeo_run/README.md)。晚间配置为每 32 根一次组触发。本文初期逐脉冲触发、板卡隔离及仪器地址不适用于该配置。

现场实采请同步维护 [OEO 回波采集台账](OEO_CAPTURE_LOG.md)。本文记录初期射频同步流程。后续 CH1 拍频分段使用不同的触发源与接线，见 [2026-12-26 的 2,016 段实测](../results/oeo_scope_segment32_20261226_2136/README.md)。

先确认 OEO 脉冲相对 AUX 的位置能否保持，再检查相邻脉冲的射频相位。当前工具只面向 M8195A 和 DSOZ592A，直接采集 **CH2 上已安全衰减的 12–18 GHz 射频抽头**。检波包络只能用面板做初步定时观察，不能用本工具的射频相位结果。程序没有板卡控制、发射机控制或 Raw ADC 采集步骤。

## 第一轮接线

1. 保持信号产生机箱 10 MHz → M8195A REF IN → M8195A REF OUT 10 MHz → DSOZ592A 10 MHz IN → DSOZ592A 100 MHz OUT → OEO。分别核对各端口的电平和端接。确认机箱参考和将来实际产生本振的时基同源。
2. 设置 AWG 外参考 10 MHz，采样率 64 GSa/s，REF OUT 选择外部参考，RCD1、RCD2 均为 1。示波器在 Setup → Horizontal 启用 10 MHz 外参考，现场确认已锁定。核对 OEO 的 100 MHz 外参考状态，尤其确认产生 1 ms 周期的计数器也使用该参考。程序不切换时钟源。
3. 暂不接发射天线。通过合适的耦合器、衰减器和必要的隔直保护，从 OEO 输出取样到 CH2。先核算最坏情况下的瞬时峰值、平均功率和直流分量，核对示波器输入限制和衰减器额定功率。CH2 为 50 Ω 射频输入，打开足够带宽，先取较大量程，逐步调至有余量且不削顶。软件不改 CH2 垂直量程和衰减比。
4. AWG CH3− → 示波器后部 AUX。隔离 CH3+ 到 B12、CH4 到 C14 的板卡线路。CH3 的正负端会同时工作。源端沿用 0.8 Vpp、偏置 +0.4 V，按实际负载核对 AUX 阈值。若改接 CH3+，本工具默认的负沿时基也会改变，请保持指定接法。
5. 保存要保留的示波器和 AWG 状态。程序会将示波器置于 RTIM 单次采集、平均关闭、CH2 显示、AUX 下降沿 0.4 V 触发，并改变时基、存储深度、波形传输等设置。结束后不会恢复旧面板。marker 和 joint 还会中止原 AWG 播放、删除并重建段和序列，只使能 CH3。启动前确认通道隔离、输出条件和波形替换已获允许。

[Keysight M8195A 参考输出设置](https://www.keysight.com/cn/zh/assets/9018-04320/user-manuals/9018-04320.pdf#page=221) · [Infiniium Z 系列时基与 100 MHz OUT](https://www.keysight.com/cf/en/assets/9018-04051/user-manuals/9018-04051.pdf#page=37)。手册说明外部时基和参考输出功能，无法据此确定 OEO 分频器每次上电的起点和射频初相。

## 先离线验证

解压到独立目录。从有 MATLAB 和 Instrument Control Toolbox 的 Windows 工作站执行。现场地址为 AWG 192.168.1.4、DSO 192.168.1.3。建议放在昨天方案 A 根目录下与 app 同级，工具优先读取上级的 site.psd1。若无该文件，使用上述地址和 PATH 中的 MATLAB。现场 MATLAB 需要 JVM 时，使用原 profile 指定的 Vivado JRE 11。默认 8 对记录需约 0.9 GB 磁盘，建议预留 2 GB 以上。文件回放只读原码，在独立目录生成分析结果。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\bench\oeo_sync.ps1 -Mode mock
# 将下方路径替换为上条命令输出的 OEO_SCOPE_DIR
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\bench\oeo_sync.ps1 -Mode file -InputDir 'D:\...\sync_mock_...'
```

MATLAB 桌面也可直接从包根目录打开 `code/hil_oeo_live_debug.m`，使用 Ctrl+Enter 分节运行。建议从干净工作区开始，第 1 节保留已设置的 oeo 变量。未指定模式时整份脚本默认 mock，结束会恢复 mock 和未确认隔离状态。默认桌面模式显示更新图，命令行生成 PNG。不同记录的结果保存在独立目录。

```matlab
oeoMode = "mock";
oeoShots = 8;
oeoShow = true;
run('code/hil_oeo_live_debug.m')
oeoInputDir = oeoResult.sessionDir;
oeoMode = "file";
run('code/hil_oeo_live_debug.m')
```

## 接好线并获准后才执行实机步骤

**下面的模式会操作仪器。** 第一轮建议分开运行，便于先从前面板确认信号。不要同时运行原方案 A 的 oeo run。它产生 33 ms 组标记，板内安排 1 ms 静默和 32 个子帧。

1. 若已有稳定的 1 kHz AUX 触发，跳过 marker。否则在包根目录执行以下单条命令，CH3 开始持续输出，不会自动停止。每个周期由一个带脉冲的 10 µs 段和 99 次空白段构成，标记宽 1 µs。CH3− 是低脉冲。只在已确认隔离和更换波形后传入 -Isolated。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\bench\oeo_sync.ps1 -Mode marker -Isolated
```

2. 示波器选 AUX、下降沿、0.4 V、Normal/Triggered、平均关闭。先看约 100 µs/div 的全周期，再放大前沿，观察余辉 5–10 s。确认 CH2 约 200 µs 有效、其余时段接近噪声，记录相对 AUX 的位置。不要用 CH2 自触发。若要独立核验 AWG 的实际周期，可另外将已隔离并妥善端接的 CH3+ 接示波器空闲通道测相邻沿，测后恢复原接法。脚本不会采集 AUX 波形本身。
3. 保持 AWG 连续运行，执行 scope。若使用 MATLAB 调试，设置 `oeoMode="scope"; run('code/hil_oeo_live_debug.m')` 即可。该模式只连接示波器，结束后不改 AWG。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\bench\oeo_sync.ps1 -Mode scope -Shots 8 -SpanSec 5.2
```

4. marker 模式后无论采集成功与否，都要执行 stop 并核对面板。如果本来由其他系统提供触发，不要用本命令关停其他系统。不要用方案 A 的 oeo stop 来结束独立测试，它还会控制信号产生板卡。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\bench\oeo_sync.ps1 -Mode stop
```

也可在接线及量程均确认后单独选 `-Mode joint -Isolated`，自动启动 CH3、采集、结束时尝试停机。它会重新启动 AWG，不应用它接替正在运行的 marker。异常断电、进程被强制结束、VISA 断开等情况下，仍须人工确认输出已停。不要将本测试中的 AUX 零点直接带入重新启动后的方案 A。

## 测量方法和判读

- 全景为 40 GSa/s、1.02 ms，使用其中一个完整 PRI 搜索相对 AUX 的脉冲起点。允许脉冲从窗口末端延续至下一个 PRI。记录中的 1 ms 是搜索先验。
- 跟踪时固定起点，每次实时单发采 1.24 ms、4960 万点，连续覆盖两个完整脉冲。只按同一条记录内的半功率前沿差测实际 PRI。默认 8 对，共 16 根脉冲。跨记录存在读回间隔，-SpanSec 是首末请求间隔的下限，无法保证连续捕获 5000 脉冲。按现场已记录的旧固件问题避开 SEGM 和 TTAG。面板须有足够存储深度，40 GSa/s 下至少预留约 50 Mpts；预期时基不满足时程序报错。
- 以首轮定位为固定参考，每条脉冲在 +20 到 +180 µs 每隔 10 µs 取一个 1 µs 短窗。去除标称二次相位后估计局部频率，拟合斜率和首末频率，中心在 +100 µs。第二根的相位参考严格后移 1 ms，保留波形头中的亚样点偏移。不逐脉冲对齐或做相位归零。
- 首看 `shots.csv` 的 widthUs、deltaNs、contrastDb、clipRisk、slopeMHzUs、startGHz、endGHz 和 maxFitErrorMHz。有效性筛选会检查幅度、频段、斜率和局部匹配度。clipRisk 是近数字满幅提示，不能排除前端模拟压缩。rfValid 只做谱估计质量初筛，不代表同步验收。
- `pairs.csv` 的 priErrorNs 表示相邻间隔减 1 ms，deltaKHz 和 deltaPhaseDeg 表示同一固定时刻的频差与相位差。固定相位差可表现为稳定慢时间相位斜坡，需评估等效频偏。若相位差在各对间无规律地变化，先排查低信噪比、采样时基、OEO 起振和相位复位。仅频率锁定不能保证射频相干。
- `summary.json` 的 edgePpNs 为相对触发前沿的峰峰摆动，edgeDriftNsPerSec 根据主机请求时刻拟合趋势。centerPpKHz 为固定时刻射频中心频率的峰峰变化。仅在扫频斜率和起频一致且误差来自时移时，1 ns 等效 30 kHz。equivalentDelayPpNs 是该假设下的换算值。实际起频漂移和非线性也可改变此值。
- phaseResultant 为全部有效相位的单位相量均值模，pairPhaseResultant 为相邻相位差的单位相量均值模，均介于 0 和 1。接近 1 表示对应角度集中，仍须看有效样本数、相位差均值和全部散点。两者都不等于最终 Raw ADC 慢时间相干性的证明。
- `survey.mat`、`shot_*.mat` 保留触发参考、时间标定和 WORD 原码。回放请保留原会话目录末级名。另有 `sweep.csv`、`result.mat`、`overview.png`。若中途失败，先检查最后一份已保存的原码、接线和量程。
- 后续用固定衰减有线回环或静止目标检验真实去斜链路。核对采集机箱时基，观察固定门内拍频、相位增量和组边界。按方案 A 的实际 PRI 索引保留静默位，跨组相邻有效脉冲间隔为 2 ms；应单独评估线性相位趋势和残差。最终结论以真实数据为准。
