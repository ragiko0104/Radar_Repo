"""Validate a4_r2 files and optional bench logs for 151 CPIs at 33.2 ms.
The optional index is created once. No connection to hardware is made.
RF content and physical trigger alignment require separate measurements.
"""
import argparse
import csv
import json
import re
from pathlib import Path
import sys
import zlib

COUNT = 151
PERIOD = 6_640_000
SPAN = 6_400_000


def require(condition, message):
    if not condition:
        raise ValueError(message)


def rows(path):
    with path.open(encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))


def snapshot(folder, op):
    log = (folder / "logs" / f"vio_{op}.log").read_text(encoding="utf-8-sig")
    lines = [line for line in log.splitlines() if line.startswith("RAW_SNAPSHOT ")]
    require(len(lines) == 1 and "RAW_VIO_OK" in log, f"invalid VIO {op} log")
    return {key: int(value) for key, value in re.findall(r"(\w+)=(\d+)", lines[0])}


def check_session(folder, meta):
    before, after = snapshot(folder, "arm"), snapshot(folder, "finish")
    sid = meta["session"]
    require(not (folder / "cancel.txt").exists(), "cancelled session")
    rx_log = (folder / "logs" / "rx.out").read_text(encoding="utf-8-sig")
    require(re.search(rf"(?m)^READY session={sid} port=12001\s*$", rx_log) and
            re.search(rf"(?m)^PASS packets={meta['packets']}\b", rx_log), "raw_rx log mismatch")
    require(meta["mode"] == 2 and meta["delay"] == 0 and meta["span"] == SPAN and
            (meta["minimum"], meta["maximum"]) == (1_000_000_000, 1_100_000_000), "wrong stream configuration")
    for file in ("tx_ready.txt", "rx_armed.txt", "tx_done.txt"):
        require((folder/file).read_text().strip() == str(sid), f"SID mismatch in {file}")
    require(before["sid"] == after["sid"] == sid and before["samples"] == before["events"] == 0 and
            before["status"] & 0x7ff == 0x783, "wrong session or early trigger")
    require(after["status"] & 0xfffff87b == 0x30 and after["accepted"] == 1 and after["events"] == 152
            and after["submitted"] == after["mac_frames"] == 1 and not after["rejected"]
            and not after["gaps"] and not after["used"], "VIO incomplete")
    require(after["samples"] == meta["samples"] and after["crc"] == meta["crc32"], "board/host discrepancy")
    for name in ("tx_aborted", "tx_input_errors", "tx_cdc_drops"):
        require(before[name] == after[name], f"new {name}")


def check(root, tx=None, index=None, session=None):
    meta = json.loads((root / "capture.json").read_text(encoding="utf-8-sig"))
    n, mode = meta["samples"], meta["mode"]
    if session:
        check_session(session, meta)
    require(meta["readback"] is True and mode in (1, 2), "expected readback and mode 1 or 2")
    stream = mode == 2
    ev = rows(root / "events.csv")
    frames = rows(root / "frames.csv")
    expected = COUNT + int(stream)
    require(len(ev) == expected, f"expected {expected} trigger events, found {len(ev)}")
    require(len(frames) == (1 if stream else COUNT), "wrong number of DATA frames")
    for i, frame in enumerate(frames):
        begin, end = (0, n) if stream else (i*SPAN, (i+1)*SPAN)
        require((int(frame["frame"]), int(frame["begin"]), int(frame["end"])) == (i, begin, end),
                f"wrong DATA boundary at frame {i}")
    ticks = [int(row["tick"]) for row in ev]
    positions = [int(row["sample_index"]) for row in ev]
    flags = [int(row["flags"]) for row in ev]
    require([int(e["event"]) for e in ev] == list(range(expected)), "event numbering")
    if stream:
        require(flags == [1]+[4]*(COUNT-1)+[12], "expected start, 150 markers and end")
        require(positions == [t-ticks[0] for t in ticks] and positions[-1] == n, "stream positions")
        require(1_000_000_000 <= n and meta["minimum"] <= n <= meta["maximum"], "stream duration")
    else:
        require(flags == [1]*COUNT and meta["span"] == SPAN and n == COUNT*SPAN, "window count or size")
        require(positions == [i*SPAN for i in range(COUNT)], "window positions")
    delta = [b-a for a,b in zip(ticks,ticks[1:])]
    # Reject errors of half a 1 ms slot or more. Actual drift is reported separately.
    require(all(abs(d-PERIOD) < 100_000 for d in delta), "unexpected 33.2 ms trigger interval")
    require(positions[COUNT-1]+SPAN <= n, "last CPI incomplete")
    require(meta["packets"] == (n+3999)//4000+len(ev)+2, "unexpected datagram count")
    seq = [""] * COUNT
    if tx is not None:
        sent = rows(tx)
        require(len(sent) == COUNT and [int(r["CPI"]) for r in sent] == list(range(1, COUNT+1)),
                "TX CPI count or order")
        seq = [int(r["Sequence"]) for r in sent]
        require(all(b>a for a,b in zip(seq,seq[1:])), "TX sequence")
        require(all(float(r["PendingSeenSec"]) < float(r["StartSeenSec"]) for r in sent),
                "TX preload was not observed in time")
    path = root / "adc.i16le"
    require(path.stat().st_size == 2*n, "raw file size")
    crc = 0
    with path.open("rb") as f:
        for block in iter(lambda: f.read(4 << 20), b""):
            crc = zlib.crc32(block, crc)
    require(crc == meta["crc32"], "raw file CRC32 mismatch")
    if index is not None:
        with index.open("x", encoding="utf-8", newline="") as f:
            out = csv.writer(f)
            out.writerow(["cpi_1based","sample_begin_0based","sample_end_exclusive","byte_offset",
                          "lfm_begin_nominal","tick","tx_seq"])
            for i, pos in enumerate(positions[:COUNT]):
                end = positions[i+1] if stream else pos+SPAN
                out.writerow([i+1, pos, end, 2*pos, pos+240000 if stream else pos, ticks[i], seq[i]])
    print(f"RX_FILE_PASS sid={meta['session']} mode={mode} events={len(ev)} samples={n} crc32={crc:08X}")
    print(f"AWG intervals: min={min(delta)} max={max(delta)} ticks, nominal={PERIOD}")
    print("TX table log checked" if tx else "TX not checked")
    print("VIO matched" if session else "VIO not checked")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("root", type=Path)
    p.add_argument("--tx", type=Path, help="Optional MATLAB txResult.frames CSV")
    p.add_argument("--session", type=Path, help="Cross-check SID and receiver snapshots")
    p.add_argument("--index", type=Path, help="Write full CPI boundaries to a NEW CSV")
    a = p.parse_args()
    try:
        check(a.root, a.tx, a.index, a.session)
    except (ValueError, KeyError, OSError, TypeError, csv.Error) as e:
        sys.exit(f"FAIL: {e}")
