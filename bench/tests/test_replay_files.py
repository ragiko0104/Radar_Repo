"""Offline checks of a4_r2 mode 2 timing, file, SID and CRC validation."""
import csv
import json
import sys
import tempfile
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/"raw"))
import check_151 as verifier


def fixture(root, count, lead):
    rx = root/"rx"
    rx.mkdir()
    logs = root/"logs"
    logs.mkdir()
    period = 6400000+lead*200
    n = count*period
    with (rx/"adc.i16le").open("wb") as f:
        f.truncate(n*2)
    crc = 0
    with (rx/"adc.i16le").open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            crc = zlib.crc32(chunk, crc)
    minimum, maximum = verifier.limits(count, lead)
    packets = (n+3999)//4000+count+3
    meta = dict(session=47, minimum=minimum, maximum=maximum, samples=n, mode=2, readback=True,
                crc32=crc, packets=packets, span=6400000, delay=0)
    (rx/"capture.json").write_text(json.dumps(meta))
    (rx/"frames.csv").write_text(f"frame,begin,end\n0,0,{n}\n")
    events = ["event,tick,sample_index,flags"]
    for i in range(count+1):
        flag = 1 if i == 0 else 12 if i == count else 4
        events.append(f"{i},{123+i*period},{i*period},{flag}")
    (rx/"events.csv").write_text("\n".join(events))
    for name in ["tx_ready", "rx_armed", "tx_done"]:
        (root/f"{name}.txt").write_text("47")
    (logs/"rx.out").write_text(f"READY session=47 port=12001\nPASS packets={packets}\n")
    common = "RAW_SNAPSHOT sid=47 tx_aborted=0 tx_input_errors=0 tx_cdc_drops=0"
    (logs/"vio_arm.log").write_text(f"{common} status=1923 samples=0 events=0\nRAW_VIO_OK\n")
    (logs/"vio_finish.log").write_text(f"{common} status=1972 samples={n} events={count+1} accepted=1 "
        f"rejected=0 gaps=0 used=0 submitted=1 mac_frames=1 crc={crc}\nRAW_VIO_OK\n")
    tx = root/"tx_frames.csv"
    tx.write_text("CPI,Sequence,PendingSeenSec,StartSeenSec\n" +
                  "".join(f"{k},{k+10},0,1\n" for k in range(1, count+1)))
    index = root/"cpi_index.csv"
    verifier.check(rx, tx, index, root, count, lead)
    with index.open() as f:
        rows = list(csv.DictReader(f))
    assert len(rows) == count and int(rows[-1]["lfm_begin_nominal"]) == n-6400000
    for bad in [dict(count=count+1, lead_us=lead), dict(count=count, lead_us=lead+10)]:
        try:
            verifier.check(rx, tx, None, root, **bad)
        except ValueError:
            continue
        raise AssertionError("invalid expected capture accepted")
    with (rx/"adc.i16le").open("r+b") as f:
        f.write(b"x")
    try:
        verifier.check(rx, tx, None, root, count, lead)
    except ValueError as err:
        assert "CRC32" in str(err)
    else:
        raise AssertionError("corrupted stream accepted")


if __name__ == "__main__":
    for cpis, lead_us in ((1, 10), (2, 1200), (18, 0)):
        with tempfile.TemporaryDirectory() as temporary:
            fixture(Path(temporary), cpis, lead_us)
    print("REPLAY_FILE_TEST_PASS")
