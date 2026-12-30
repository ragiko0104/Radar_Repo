"""Check a scheme A session and optionally measure the dominant beat per pulse."""
import argparse
import csv
import json
from datetime import datetime
from pathlib import Path
import math

from check_151 import check, rows, require


PULSE_US = 200
PRI_US = 1000
ADC_PER_US = 200
PULSE_SAMPLES = PULSE_US * ADC_PER_US
MARGIN = 20 * ADC_PER_US
WINDOW = PULSE_SAMPLES - 2*MARGIN
SUBWINDOW = WINDOW // 8


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def slots(events, start_us):
    """Retain the leading empty PRI. Use measured event positions, not N*33 ms."""
    # Two 400 MHz DDS ticks per ADC sample. Map an odd tick to the next
    # sample explicitly, avoiding floating-point drift around .5.
    start_samples = (round(start_us*400)+1)//2
    for k, (a, b) in enumerate(zip(events, events[1:])):
        origin, end = int(a["sample_index"]), int(b["sample_index"])
        require(abs(end-origin-6600000) < 2000, f"check CH4 interval at CPI {k+1}")
        for j in range(33):
            pos = origin + j*PRI_US*ADC_PER_US
            onset = pos + start_samples if j else None
            yield (k+1, k*33+j, j, pos, end if j==32 else pos+PRI_US*ADC_PER_US, onset)


def verify(folder, create=False, *, simulated=False):
    raw = folder/"rx"
    tx = read_json(folder/"tx_cycle.json")
    meta = read_json(raw/"capture.json")
    sid = str(meta["session"])
    require(tx["mock"] is simulated and str(tx["sid"]) == sid, "wrong data source or SID")
    for filename, val in [("capture_cpis.txt", "152"), ("capture_lead_us.txt", "1000"),
                          ("stopped.txt", sid)]:
        require((folder/filename).read_text().strip() == val, f"invalid {filename}")
    wave = tx.get("waveform", {})
    expected = dict(pulseUs=PULSE_US, priUs=PRI_US, startHz=12e9, stopHz=18e9,
                    adcRateHz=200e6, adcSamples=PULSE_SAMPLES, dacRateHz=6.4e9,
                    dacSamples=1280000, seamSample=597333, segmentUs=20, calibrationPulseUs=100)
    require(all(wave.get(k) == v for k, v in expected.items())
            and abs(wave.get("slopeHzPerS", 0)-30e12) < 30e6,
            "expected 200 us 12-18 GHz OEO metadata; use the original package for legacy records")
    # Earlier 200 us archives have no client tag or Mirror readbacks.
    if "source" in wave or any(key in tx for key in ("shapeStatus", "singleStatus", "imageCrc32")):
        shape, single = tx.get("shapeStatus", {}), tx.get("singleStatus", {})
        require(wave.get("source") == "Mirror" and wave.get("mode") == "cyclicBurst"
                and wave.get("calibrationWords") == 8192
                and all(type(c) is int and 0 <= c < 2**32 for c in
                        (wave.get("calibrationCrc32"), tx.get("imageCrc32"))),
                "wrong Mirror waveform or missing image checksums")
        require(single.get("enabled") is False and single.get("version") == tx["version"]
                and shape.get("version") == tx["version"] and shape.get("header") == [0]*8
                and all(shape.get(key) == 0 for key in ("wordCount", "active", "crc")),
                "unexpected Mirror shape or single mode")
    start = float(tx["startUs"])
    require(0 <= start <= 800 and abs(start*400-round(start*400)) < 1e-6, "invalid StartUs")
    starts = tx.get("segmentStartsUs", [])
    require(len(starts) == 10 and all(abs(x-start-20*j)<1e-8 for j,x in enumerate(starts)),
            "invalid 20 us LO segments")
    require(tx["scpiLog"].count(":INIT:IMM") == 1, "unexpected AWG start count")
    awg = read_json(folder/"awg.json")
    require(awg["fsAwgHz"] == 64e9 and awg["sequenceLoopMode"] == "continuous"
            and awg["markerMode"] == "ch3_ch4" and awg["segmentLengths"] == [640000]*3
            and [(e["segId"], e["segLoop"]) for e in awg["sequenceTable"]] == [(3, 1), (2, 3299)],
            "wrong AWG plan")
    if not simulated:
        for ref in (tx["clock"], tx["finalClock"]):
            require(ref["input"].upper().startswith("EXT") and ref["output"].upper().startswith("EXT")
                    and ref["div1"] == ref["div2"] == 1 and abs(ref["hz"]-1e7)<1
                    and abs(ref["sampleHz"]-64e9)<1 and ref["warning"] == 0, "reference readback")
    for s in (tx["before"], tx["armed"], tx["after"]):
        require(s["enabled"] and s["busy"] and s["cyclic"] and not s["motion"] and not s["dataPending"]
                and s["version"] == tx["version"] and s["lastStartedSequence"] == tx["seq"]
                and s["subframes"] == 32 and s["silenceMs"] == 1, "LO cycle/table mismatch")
    cycles = (tx["after"]["completedCount"]-tx["armed"]["completedCount"]) % (2**32)
    require(cycles == tx["cyclesAfterArm"] and cycles >= 152, "insufficient LO cycles")
    check(raw, session=folder, count=152, lead_us=1000, live=True)
    index = list(slots(rows(raw/"events.csv"), start))
    if create:
        with (folder/"pri_index.csv").open("x", newline="", encoding="utf-8") as f:
            writer = csv.writer(f)
            writer.writerow(["cpi_1based", "pri_0based", "pulse_1based_or_0_quiet", "begin_0based",
                             "end_exclusive", "lo_nominal_0based", "lo_nominal_end_exclusive"])
            for row in index:
                writer.writerow((*row, row[5]+PULSE_SAMPLES if row[5] is not None else None))
    tag = "OEO_SIM_CHECK" if simulated else "OEO_TRANSPORT_OK"
    print(f"{tag} sid={sid} samples={meta['samples']} StartUs={start:.4f} pulseUs=200 priUs=1000 pulses=4864")
    return index


def phase_steps(phase_deg, usable, step):
    """Compare only nominal neighbours, separating the quiet-slot boundary."""
    import numpy as np

    if step == 1:
        i = np.arange(1, len(usable))
        i = i[i % 33 >= 2]
    elif step == 2:
        i = np.arange(34, len(usable), 33)
    else:
        raise ValueError("expected 1 or 2 PRI")
    i = i[usable[i] & usable[i-step]]
    if not i.size:
        return dict(pairs=0, meanDeg=None, resultant=None)
    z = np.mean(np.exp(1j*np.deg2rad(phase_deg[i]-phase_deg[i-step])))
    angle = float(np.angle(z, deg=True)) if abs(z) > 1e-12 else None
    return dict(pairs=int(i.size), meanDeg=angle, resultant=float(abs(z)))


def evaluate(folder, index, delay_us):
    import numpy as np
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    require(math.isfinite(delay_us), "non-finite ADC delay")
    offset = round(delay_us*200)
    data = np.memmap(folder/"rx/adc.i16le", dtype="<i2", mode="r")
    # Central 160 us. A periodic Hann puts the phase reference at sample N/2.
    n = WINDOW
    win = np.hanning(n+1)[:-1]
    short = np.hanning(SUBWINDOW+1)[:-1]
    freqs = np.fft.rfftfreq(n, 1/200e6)/1e6
    t, peak, level, spread, phase, quality = (np.full(len(index), np.nan) for _ in range(6))
    image = np.full((1000,len(index)), np.nan, dtype=np.float32)
    trace = []
    for cpi, i, pulse, begin, end, lo in index:
        t[i] = begin/200e6
        if not pulse:
            guard = data[begin+40000:begin+160000].astype(float)
            noise = max(float(np.std(guard)), 1.)
            continue
        a = lo + offset + MARGIN
        require(begin <= a and a+n <= end, f"analysis window crosses slot {i}, check -AdcDelayUs")
        v = data[a:a+n].astype(float)
        v -= v.mean()
        level[i] = 20*np.log10(max(np.std(v), 1e-9)/noise)
        fft = np.fft.rfft(v*win)
        amp = np.abs(fft)
        image[:,i] = 20*np.log10(np.maximum(amp[:-1].reshape(1000,-1).max(1)*2/win.sum(),1e-6))
        k = int(np.argmax(amp[1:-1])) + 1
        left, mid, right = np.log(np.maximum(amp[k-1:k+2],1e-8))
        denom = left-2*mid+right
        frac = np.clip((left-right)/(2*denom),-.5,.5) if denom < 0 else 0.
        peak[i] = freqs[k]+frac*(freqs[1]-freqs[0])
        # Phase at the centre of the window, independent of nearest-bin parity.
        phase[i] = np.angle(fft[k]*(-1)**k, deg=True)
        pieces = v.reshape(8,SUBWINDOW)
        spec = abs(np.fft.rfft((pieces-pieces.mean(1,keepdims=True))*short, axis=1))
        sub = (1+np.argmax(spec[:,1:-1],axis=1))*(ADC_PER_US/SUBWINDOW)
        spread[i] = np.ptp(sub)
        rail = int(np.sum(np.abs(data[a:a+n].astype(np.int32)) >= 32764))
        quality[i] = int(level[i] >= 10 and 10 <= peak[i] <= 90 and not rail)
        trace.append([cpi, i, pulse, t[i], a+n//2, peak[i], level[i], spread[i], phase[i], rail,
                      int(quality[i]), *sub])
    mask = quality == 1
    good = peak[mask]
    jumps = [peak[i]-peak[i-2] for i in range(34,len(index),33) if mask[i] and mask[i-2]]
    summary = dict(pulseUs=PULSE_US, priUs=PRI_US, startGHz=12, stopGHz=18, nominalSlopeMHzPerUs=30,
                   adcSamplesPerPulse=PULSE_SAMPLES, windowSamples=n, windowUs=n/ADC_PER_US,
                   subwindowUs=SUBWINDOW/ADC_PER_US, fftBinHz=200e6/n,
                   pulses=len(trace), quietSlots=len(index)-len(trace), delayUs=offset/200,
                   withinGroup1ms=phase_steps(phase, mask, 1), acrossQuiet2ms=phase_steps(phase, mask, 2),
                   usable=int(mask.sum()), outside10to90=int(((peak<10) | (peak>90)).sum()),
                   medianMHz=float(np.median(good)) if good.size else None,
                   rangeMHz=[float(good.min()),float(good.max())] if good.size else None,
                   maxAbsBoundaryJumpMHz=float(np.max(np.abs(jumps))) if jumps else None,
                   validBoundaries=len(jumps), medianIntraPulseSpanMHz=float(np.median(spread[mask])) if good.size else None)
    out = folder/datetime.now().strftime("oeo_eval_%Y%m%d_%H%M%S_%f")
    out.mkdir()
    with (out/"pulses.csv").open("x", newline="", encoding="utf-8") as f:
        writer = csv.writer(f)
        writer.writerow(["cpi", "pri_0based", "pulse", "slot_s", "centre_sample", "beat_MHz",
                         "power_over_quiet_dB", "span_MHz", "phase_deg", "near_rail", "usable"] +
                        [f"beat_{k}_MHz" for k in range(8)])
        writer.writerows(trace)
    (out/"summary.json").write_text(json.dumps(summary, indent=2, allow_nan=False), encoding="utf-8")
    fig, axes = plt.subplots(4, 1, figsize=(13,9), sharex=True, height_ratios=[2,1,1,1],
                             layout="constrained")
    fig.suptitle("OEO  |  12–18 GHz, 200 µs, 1 ms PRI  |  152 groups of 32 pulses + 1 quiet PRI", fontsize=16)
    high = np.nanmax(image)
    axes[0].imshow(image, origin="lower", extent=(0,len(data)/200e6,0,100), aspect="auto",
                   vmin=high-55, vmax=high, cmap="viridis", interpolation="nearest")
    axes[0].set_ylabel("Beat (MHz)")
    axes[1].plot(t, peak, ".", ms=2, color="#bf542e", label="Detected maximum")
    axes[1].plot(t[mask], good, ".", ms=2, color="#166878", label="Usable")
    axes[1].set_ylabel("Peak (MHz)")
    axes[1].legend(loc="upper right", ncol=2)
    axes[2].plot(t, level, ".", ms=2, color="#166878")
    axes[2].axhline(10, color="#bf542e", linestyle="--", lw=1)
    axes[2].set_ylabel("Over quiet (dB)")
    axes[3].plot(t[mask],phase[mask],".",ms=2,color="#166878")
    axes[3].set_ylabel("Phase (deg)")
    axes[3].set_xlabel("Time from first CH4 edge (s)")
    fig.savefig(out/"overview.png", dpi=145)
    plt.close(fig)
    print(json.dumps(summary))
    print("OEO_EVAL="+str(out))
    return summary


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("session", type=Path)
    parser.add_argument("--create-index", action="store_true")
    parser.add_argument("--eval", action="store_true")
    parser.add_argument("--adc-delay-us", type=float, default=0)
    args = parser.parse_args()
    records = verify(args.session, args.create_index)
    if args.eval:
        evaluate(args.session, records, args.adc_delay_us)
