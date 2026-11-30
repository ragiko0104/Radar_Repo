from pathlib import Path
import json
import pandas as pd
p=Path(__file__).resolve().parent
v=json.loads((p/'timing_summary.json').read_text())
q=pd.read_csv(p/'image_checks.csv')
text=['# AMD 495 小窗 BP PRIOR 单 CPI 时延实测','',
f"一轮 12 s 采集，十幅复图的 POST-CPI 为 **{v['post_ms']:.2f} ms**，从生产者时钟原点到十图均在 CPU 可用为 **{v['adc_origin_to_images_ms']/1000:.4f} s**。末样本与 CPU 回读完成时刻使用同一 QPC。",'',
'## 单次运行的关键路径','',
'| 实测区间 | 用时 |','|---|---:|',
f"| 输入开始计时至最后一个 ADC 块实际发布 | {v['duration_to_last_ADC_ms']/1000:.6f} s |",
f"| 末样本实际发布至最后一批 HRRP 就绪 | {v['front_tail_ms']:.3f} ms |",
f"| 最后一批 HRRP 就绪至全部 BP 块完成 | {v['last_front_done_to_last_bp_done_ms']:.3f} ms |",
f"| 十幅复图回读 CPU | {v['d2h_ms']:.3f} ms |",
f"| 完成标记等剩余时间 | {v['tail_coordination_ms']:.4f} ms |",
f"| **末样本实际发布至十幅复图在 CPU 可用** | **{v['post_ms']:.3f} ms** |",'',
f"整个 CPI 共计前端 {v['total_front_ms']/1000:.3f} s、BP {v['total_bp_including_fit_ms']/1000:.3f} s，其中包含先验拟合 {v['total_prior_fit_ms']:.2f} ms。前端、BP 和回读合计占用 {v['total_active_ms']/1000:.3f} s。前端和 BP 任务在采集中随批次处理。",'',
'## 输入与完整性','',
f"输入是三种无翼板刚体的合成等幅点回波，8 个常规舱体、1 个带固定机械臂舱体和 1 个紧凑舱体，合计 84 点。沿用上轮的十条独立模拟运动轨迹与通道、固定姿态和 1°/s 自转。每 100 ms 刷新准确 R/V，BP PRIOR 使用 H10/D2、K=0。外部输入不提供加速度。",'',
f"物理仿真预生成一个 4.8 GB 的单路 int16 ADC 模板，输入生成、传输及载入在计时前完成。495 上用独立发布线程每毫秒实际写入 200,000 个样本，200 MS/s。实测 {v['rate_MB_s']:.3f} MB/s，记录 {v['adc_chunks']} 个数据块、{v['frontend_batches']} 个前端批次、{v['bp_blocks']} 个十脉冲 BP 块、{v['overwritten_chunks']} 次覆盖。每批读取前后核验环缓冲序号。末样本发布时尚有 {v['front_pending_at_last_sample']} 个前端批次与 {v['bp_pending_at_last_sample']} 个 BP 块待完成。独立发布相对理论节拍的迟到 P95 为 {v['adc_lateness_p95_ms']:.3f} ms，最大 {v['adc_lateness_max_ms']:.3f} ms。",'',
f"设备报告 {v['device']}，后端使用 OpenCL。每幅图为 601 × 601 复数 FP32 输出，方位 ±1.8 m、距离 ±1.2 m，间隔 6 × 4 mm。GPU 完成前端和像素反投影。初始化和首批预热在生产者启动前完成。10 幅完整输出共 {v['output_bytes']:,} 字节，校验和落盘在计时后完成。",'',
'## 输出核查','',
f"在原坐标按上一轮 8 cm 关联半径和二维 −3 dB 全宽严格小于 5 cm 的门限复查，关联 {v['matched']}/{v['points']} 点，双向峰宽通过 {v['quality_pass_points']}/{v['points']} 点；整图通过 {v['quality_pass_images']}/10。",'',
'| 目标 | 无翼板模型 | 关联 | 双向宽度通过 | 最差方位 / 距离全宽 (cm) |','|---:|---|---:|---:|---:|']
names={'regular':'常规舱体','service':'固定机械臂舱体','compact':'紧凑舱体'}
for r in q.itertuples():
    text.append(f'| {r.target} | {names[r.shape]} | {r.matched}/{r.points} | {r.both_widths_pass}/{r.points} | {r.max_az_width_cm:.2f} / {r.max_range_width_cm:.2f} |')
text+=['','本次采集一个 CPI，随即排空，只有一个 POST-CPI 样本。多 CPI 持续吞吐、下一 CPI 的前端争用和 POST-CPI P95 尚未测量。','',
'[逐 CPI 原始计时](one_cpi/cpi.csv) · [批次 QPC](one_cpi/batches.csv) · [ADC 发布 QPC](one_cpi/adc.csv) · [运行状态](one_cpi/status.txt) · [汇总 JSON](timing_summary.json) · [十图核查](image_checks.csv) · [十幅复图](one_cpi/image_1.bin)']
(p/'495小窗单CPI实测.md').write_text('\n'.join(text)+'\n',encoding='utf-8')
