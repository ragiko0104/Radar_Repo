# 三机箱实验脚本速查

在服务器的 RV_ISAR_Path 仓库根目录使用 Windows PowerShell 5.1。接线、上电和模式对应关系见[完整指南](../docs/THREE_CHASSIS_END_TO_END_EXPERIMENT_GUIDE.md)。先运行下面的预演，核对路径、板卡和参数后再去掉 `-DryRun`。

```powershell
.\bench\exp.ps1 help
.\bench\exp.ps1 help run-preset
.\bench\exp.ps1 run-preset -Preset single_zxt4 -Mode A -Tag p01 -WithUxr -DryRun
```

- **`-DryRun`** 只打印命令和 JSON，不写文件、不收包、不等待确认。**`dryrun` 子命令**会实际接收 RV，默认 3 帧，不向 .1 或 .2 转发。
- 默认配置为 [amd495_default.psd1](profiles/amd495_default.psd1)。替换路径时传 `-Profile`。非 DDS 封装先运行 RV 的 `startup_project.m`，`eval-md` 再运行 MD_ZT 的同名脚本。各工程的 `local_config.m` 优先。
- `init` 和 `run-preset` 每次都新建会话并打印 `SESSION=...`。默认根目录为 RV 工程的 `results`。可指定 `-SessionRoot`。后续单条命令默认读取该根目录的 `.current_session`，多窗口操作请用 `-Session` 固定绝对路径。切换模式要新建会话。

| 模式 | .2 导出 | DDS / 中继 | 评估窗与 RCMC 半径 |
|---|---|---|---|
| A（默认） | fixg5_d2 | setMotionCycle / step2x10 | 固定窗，默认 250 bin，arm 可写 0–1024 |
| B | dly_d3 | setBurstCycle / burst | 移窗，默认 80 bin，arm 不写半径 |

## 操作前核对

1. .1 只用 SD 卡 BOOT.BIN。确认 .2 的 COM23 已手动调偏。脚本只允许在 COM13 控制 .3 偏压。`-ColdBoot` 才会在预设内烧录 .3、.2。`-Yes` 跳过确认，仍须事先完成手工步骤。
2. 配置 DDS 前暂停 AWG B12 触发。CH1 固定 0.5 Vpp / 0 V，CH3、CH4 均为 `frame_sync`，分别固定 0.8 Vpp / +0.4 V、1.0 Vpp / +0.5 V。请勿改写电平。
3. 检查 12000–12002 端口与旧进程。禁止向 `session_live_fixg5` 或已有采集日志的目录复采。查看未使能状态可在新会话执行 `.\bench\exp.ps1 arm -StatusOnly`，原始 VIO 日志在 `logs`。

## P0-1 · UXR

```powershell
.\bench\exp.ps1 run-preset -Preset single_zxt4 -Mode A -Tag p01 -MaxCpiFrames 20 -WithIla -WithUxr -DryRun
```

预设依次新建会话、预检、等待人工确认、配置板卡与 DDS、上传单帧、收 3 帧 RV 验包，然后先启接收器再启中继。采满 20 个完整 CPI 后，中继继续运行到 ILA 和 UXR 完成。检查 `uxr` 下 CH1 的 32 个拍频脉冲和 CH3 的 RV 记录，核对 `complete`、`minSnrDb` 和 `peakHz`。停止采集后自动评估最后一个完整帧。只做采集可加 `-NoEval`。

## P0-2 · 拍频居中

```powershell
.\bench\exp.ps1 run-preset -Preset single_zxt4 -Tag lo095 -LoOffsetUs -0.095 -RangeOffsetM -90 -WithUxr -DryRun
.\bench\exp.ps1 run-preset -Preset single_zxt4 -Tag lo070 -LoOffsetUs -0.070 -RangeOffsetM -90 -WithUxr -DryRun
```

每轮只改一个变量。比较各会话 `eval_single` 中同一目标的 `shiftRgBins`、`ncc` 和 UXR 峰频，按偏移是否减小决定下一步方向。可用 `eval-single -BinIndex 1 -Waveform zxt4 -NoPlots` 重新评估第一帧。若复用已确认的连续波形，传 `-SkipAwg` 并在 DDS 配置后恢复触发。

## P0-3 · RCS 与多历元

```powershell
.\bench\exp.ps1 run-preset -Preset single_rcs10 -Mode A -Tag rcs -DryRun
.\bench\exp.ps1 run-preset -Preset multiframe -TargetModel rcs10 -Epochs "0:0.2:2.0" -Tag md11 -DryRun
```

多帧默认 `zxt4`、11 个历元、每批 1 帧。为 `dryrun` 提供 3 次 RV 触发后暂停，避免额外脉冲。脚本按最后一个 `rv_frame_id` 加 1 并按 uint32 回卷，确认后生成 `epoch_schedule.json`。预演以 0 占位。正式采集每批核对 RV 与转发清单，末条应为 `no_next_epoch`。RV 第 k 帧用于下一帧，预设在停止前等待至少 N−1 个完整 CPI。`-SkipAwg` 仍生成计划，由外部逐批提供触发。`-WaitTimeoutSec` 默认 180 秒，分别适用于采满和每批回读，不含 MATLAB 上传耗时。超时或校验失败会清理已启动的采集服务。

手工分批时，先在已初始化和配置好的会话中核对实际首帧号。下面的 42 仅作示例。完整帧需要 2,124,800,000 点（64 GSa/s × 33.2 ms）。单独的 `awg` 默认上限 2e9 点，规划器会拒绝超限。确认本机段容量后显式给出上限，预设按一帧所需点数传参。

```powershell
$plan = @{ Waveform='multiframe'; TargetModel='zxt4'; Epochs='0:0.2:2.0'; FirstFrameId=42; FramesPerBatch=1; MaxBatchSamples=2124800000L }
.\bench\exp.ps1 awg @plan -ScheduleOnly -DryRun
.\bench\exp.ps1 capture start -UseSchedule -DryRun
.\bench\exp.ps1 awg @plan -BatchIndex 1 -DryRun
.\bench\exp.ps1 capture status
```

保持同一计划，确认每批 RV 帧号后再上传下一批，直至第 11 批。不同计划会被拒绝。采完用 `capture stop`，再评估。`eval-md` 默认从计划和清单取时刻，另传 `-Epochs` 表示按 CPI 升序给出的 **ISAR 首脉冲秒数**，可同时传等长的 `-HrrpFrameIds`。查看 `eval_md` 下每次独立的 CSV 和 JSON，`numFrames` 为该目标有效历元数，达到 9 才满足识别门槛。

```powershell
.\bench\exp.ps1 eval-md -TargetIds "0..9" -TipGateBounds "-0.85,-0.36" -TipGateOffset 0 -NoPlots -DryRun
```

## 后台运维

```powershell
.\bench\exp.ps1 awg -Waveform zxt4 -Background -DryRun
.\bench\exp.ps1 capture status
.\bench\exp.ps1 capture logs -Service awg -Tail 30
.\bench\exp.ps1 capture logs -Service awg -Stream stderr -Tail 30
.\bench\exp.ps1 capture stop -Service awg -DryRun
```

SSH 下后台 AWG 通过本机 CIM 脱离登录会话，需具备创建本机进程的权限。`logs` 下保留配置、摘要和双流日志。峰值扫描期间可能暂时没有输出。检查 `AWG_TX_DONE` 或 `AWG_SCHEDULE_DONE` 及对应摘要，进程退出本身不能证明成功。`capture stop` 默认处理本会话所有托管进程，可指定 `receiver`、`relay` 或 `awg`。停止上传进程不会关闭仪器已经在播放的输出。
