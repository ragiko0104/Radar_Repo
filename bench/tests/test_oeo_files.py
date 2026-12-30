"""Full-size synthetic .2 record. Exercise CRC, event map, missing data and beat metrics."""
import csv
import json
from pathlib import Path
import sys
import tempfile
import zlib

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/"raw"))
import oeo_review as review


def reject(fn):
    try:
        fn()
    except ValueError:
        return
    raise AssertionError("bad record accepted")


def main(folder):
    logs, raw = folder/"logs", folder/"rx"
    logs.mkdir()
    raw.mkdir()
    for key in ["tx_ready", "rx_armed", "tx_done", "stopped", "capture_cpis", "capture_lead_us"]:
        (folder/(key+".txt")).write_text(dict(capture_cpis="152",capture_lead_us="1000").get(key,"731"))
    state = dict(version=5,lastStartedSequence=3,enabled=True,cyclic=True,motion=False,
                 busy=True,dataPending=False,subframes=32,silenceMs=1)
    tx = dict(mock=True, sid="731", startUs=35.1675, version=5, seq=3, scpiLog=[":INIT:IMM"],
              cyclesAfterArm=159, before=state, armed=dict(state,completedCount=2**32-50),
              after=dict(state,completedCount=109))
    cycle = folder/"tx_cycle.json"
    tx["waveform"] = dict(pulseUs=200, priUs=1000, startHz=12e9, stopHz=18e9, slopeHzPerS=3.00000233983e13,
                          adcSamples=40000, adcRateHz=200e6, dacRateHz=6.4e9, dacSamples=1280000,
                          seamSample=597333, segmentUs=20, calibrationPulseUs=100)
    tx["waveform"].update(source="Mirror", mode="cyclicBurst", calibrationWords=8192,
                          calibrationCrc32=3751849584)
    tx.update(singleStatus=dict(version=5, enabled=False), imageCrc32=4321,
              shapeStatus=dict(version=5, header=[0]*8, active=0, wordCount=0, crc=0))
    tx["segmentStartsUs"] = [tx["startUs"]+j*20 for j in range(10)]
    cycle.write_text(json.dumps(tx))
    awg = dict(fsAwgHz=64e9, markerMode="ch3_ch4", segmentLengths=[640000]*3, sequenceLoopMode="continuous",
               sequenceTable=[dict(segId=3,segLoop=1), dict(segId=2,segLoop=3299)])
    (folder/"awg.json").write_text(json.dumps(awg))
    n = 1003200000
    packets = 250800+155
    rng = np.random.default_rng(314)
    mat = np.zeros(6600000, dtype="<i2")
    mat[:] = rng.integers(-12,13,len(mat))
    for j in range(1,33):
        a = 200000*j+7034
        mat[a:a+40000] += (4000*np.cos(np.arange(40000)*np.pi/2+.3)).astype("<i2")
    crc = pos = 0
    with (raw/"adc.i16le").open("wb") as f, (raw/"events.csv").open("w") as log:
        log.write("event,tick,sample_index,flags\n")
        for k in range(152):
            log.write(f"{k},{pos+432},{pos},{4 if k else 1}\n")
            part = mat.tobytes()
            if k==0:
                part = bytes(400000*2)+part[400000*2:]  # one missing pulse
                # Last 20 us of the central 160 us in pulse 3 has a different beat.
                a = 600000+7034+32000
                tail = (4000*np.cos(np.arange(4000)*2*np.pi*53.25/200)).astype("<i2")
                part = part[:2*a]+tail.tobytes()+part[2*(a+4000):]
                # One clipped late sample in pulse 4 must also be detected.
                a = 800000+7034+34000
                part = part[:2*a]+b"\xff\x7f"+part[2*(a+1):]
            if k==10:
                part += bytes(2)
            if k==12:
                part = part[:-2]
            f.write(part)
            crc = zlib.crc32(part,crc)
            pos += len(part)//2
        log.write(f"152,{pos+432},{pos},12\n")
    assert pos == n
    info = dict(session=731, samples=n, crc32=crc, packets=packets, mode=2, span=6400000,
                delay=0, minimum=n-3300000, maximum=n+3300000, readback=True)
    (raw/"capture.json").write_text(json.dumps(info))
    (raw/"frames.csv").write_text(f"frame,begin,end\n0,0,{n}\n")
    (logs/"rx.out").write_text(f"READY session=731 port=12001\nPASS packets={packets}\n")
    counts = "tx_aborted=0 tx_input_errors=0 tx_cdc_drops=0"
    for mode, detail in [("arm_live","status=1935 samples=20100000 events=4"),
                         ("finish",f"status=1972 samples={n} events=153 crc={crc} submitted=1 mac_frames=1 used=0")]:
        (logs/f"vio_{mode}.log").write_text(f"OEO_BEFORE {counts}\nRAW_SNAPSHOT sid=731 {counts} "
                                            f"accepted=1 rejected=0 gaps=0 {detail}\nRAW_VIO_OK\n")
    reject(lambda: review.verify(folder))   # synthetic files cannot be reported as hardware
    for patch in [dict(waveform={}), dict(waveform=dict(tx["waveform"], pulseUs=100)),
                  dict(shapeStatus=dict(tx["shapeStatus"], active=1)),
                  dict(singleStatus=dict(tx["singleStatus"], enabled=True)),
                  dict(waveform=dict(tx["waveform"], calibrationWords=4096)),
                  dict(startUs=800.0025), dict(segmentStartsUs=[35.1675+j*10 for j in range(10)])]:
        cycle.write_text(json.dumps(dict(tx, **patch)))
        reject(lambda: review.verify(folder, simulated=True))
    cycle.write_text(json.dumps(tx))
    index = review.verify(folder, create=True, simulated=True)
    with (folder/"pri_index.csv").open() as f:
        slots = list(csv.DictReader(f))
    assert slots[0]["lo_nominal_end_exclusive"] == ""
    assert int(slots[1]["lo_nominal_0based"]) == 207034 and int(slots[1]["lo_nominal_end_exclusive"]) == 247034
    last = list(review.slots([dict(sample_index=0),dict(sample_index=6600000)],800))[-1]
    assert last[5]+40000 == last[4] == 6600000
    assert len(index)==5016 and sum(x[5] is None for x in index)==152
    assert index[34][3] == 6800000 and index[11*33][3]==11*6600000+1
    summary = review.evaluate(folder, index, 0)
    assert summary["adcSamplesPerPulse"] == 40000 and summary["windowSamples"] == 32000
    assert summary["windowUs"] == 160 and summary["subwindowUs"] == 20 and summary["fftBinHz"] == 6250
    assert summary["withinGroup1ms"]["pairs"] == 152*31-3
    assert summary["acrossQuiet2ms"]["pairs"] == 151
    assert summary["acrossQuiet2ms"]["resultant"] > .9999
    assert summary["withinGroup1ms"]["resultant"] > .9999
    assert summary["usable"] == 4862 and abs(summary["medianMHz"]-50)<.001
    table = list(csv.DictReader(next(folder.glob("oeo_eval_*/pulses.csv")).open()))
    assert len(table)==4864 and table[0]["usable"]=="0" and table[32]["pri_0based"]=="34"
    assert int(table[1]["centre_sample"]) == 427034
    assert float(table[2]["beat_7_MHz"]) == 53.25 and float(table[2]["span_MHz"]) == 3.25
    assert table[3]["near_rail"]=="1" and table[3]["usable"]=="0"
    assert abs(float(table[1]["phase_deg"])-np.degrees(.3)) < .2
    with (raw/"adc.i16le").open("r+b") as f:
        f.write(b"x")
    reject(lambda: review.verify(folder, simulated=True))
    print("OEO_TEST_FILES_OK")


if __name__=="__main__":
    phase = np.arange(66)*23.0
    valid = np.arange(66) % 33 != 0
    assert abs(review.phase_steps(phase, valid, 1)["meanDeg"]-23) < 1e-9
    assert abs(review.phase_steps(phase, valid, 2)["meanDeg"]-46) < 1e-9
    assert review.phase_steps(phase, ~valid, 1)["pairs"] == 0
    with tempfile.TemporaryDirectory() as tmp:
        main(Path(tmp))
