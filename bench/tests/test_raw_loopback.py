"""Run real TX code with an in-memory AWG and local 151-edge UDP peer only."""
import argparse
import csv
import importlib.util
import json
from pathlib import Path
import socket
import struct
import subprocess
import tempfile
import time


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("tx_matlab", type=Path)
    parser.add_argument("--replay", action="store_true", help="stage pilot RF plus markers with the loopback peer")
    args = parser.parse_args()
    tx = args.tx_matlab.resolve()
    bench = Path(__file__).resolve().parents[1]
    spec = importlib.util.spec_from_file_location("mock_dds", tx/"test_single_lfm_loopback.py")
    peer = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(peer)
    paths = [bench/"matlab", bench.parent/"functions"/"hil", tx, tx/"reference"]
    quoted = ",".join("'" + str(path).replace("'", "''") + "'" for path in paths)
    command = (f"addpath({quoted}); x=bench_raw_capture(struct('action','mock')); "
               "assert(ismethod('multilfm.Client','prepareBurst')); "
               "assert(x.snapshot.continuous && isequal(x.snapshot.outputsEnabled,logical([0 0 1 1]))); "
               "assert(~any(contains(x.snapshot.scpiLog,':INIT:IMM')) && x.stopped.stopped); "
               "assert(isequal([x.snapshot.sequenceTable.segId],[1 2 3 2])); "
               "assert(isequal([x.snapshot.sequenceTable.segLoop],[1 119 1 3199])); "
               "for k=1:3, d=typecast(x.snapshot.segments(k).segmentBytes,'int16'); "
               "v=zeros(640000,1,'int16'); a=[512 0 256]; v(320001:384000)=a(k); assert(isequal(d(:),v)); end; "
               "bench_raw_capture('config.json');")
    with tempfile.TemporaryDirectory() as tmp, socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        root = Path(tmp)
        cfg = dict(action="loopback", sid="731", sessionDir=tmp)
        if args.replay:
            # The external peer checks descriptor timing at a zero origin.
            cfg["replay"] = dict(kind="calibrate", startUs=0, maxSamples=8_000_000_000)
        (root/"config.json").write_text(json.dumps(cfg))
        sock.bind(("127.0.0.1", 5000))
        sock.settimeout(.25)
        proc = subprocess.Popen(["matlab", "-batch", command], cwd=root)
        try:
            # Release once MATLAB has actually staged and armed the first table.
            class Endpoint:
                @staticmethod
                def recvfrom(n):
                    if (root/"tx_ready.txt").exists() and not (root/"rx_armed.txt").exists():
                        assert (root/"tx_ready.txt").read_text() == "731"
                        time.sleep(.01)
                        (root/"go.tmp").write_text("731")
                        (root/"go.tmp").rename(root/"rx_armed.txt")
                    return sock.recvfrom(n)

                saw_idle_edge = False

                @staticmethod
                def sendto(data, addr):
                    # The fixture starts its wrapping completion counter at 0xfffffff0.
                    # Emulate the next B12 edge arriving before the final CLEAR.
                    if len(data) == 48 and struct.unpack_from("!I", data, 24)[0] == 13 << 16 and (
                            struct.unpack_from("!I", data, 44)[0] == (0xfffffff0 + 151) % 2**32):
                        data = bytearray(data)
                        data[35] |= 2
                        Endpoint.saw_idle_edge = True
                    return sock.sendto(data, addr)

            peer.exercise(Endpoint(), proc, None)
            assert Endpoint.saw_idle_edge
            assert (root/"tx_done.txt").read_text() == "731"
            with (root/"tx_frames.csv").open(encoding="utf-8-sig") as f:
                frames = list(csv.DictReader(f))
            assert len(frames) == 151 and len({row["Sequence"] for row in frames}) == 151
            if args.replay:
                plan = json.loads((root/"awg.json").read_text(encoding="utf-8-sig"))
                assert plan["segmentCount"] == 5 and plan["totalSamples"] == 14_720_000
                assert len((root/"slots.csv").read_text().splitlines()) == 33
            print("REPLAY_TX_LOOPBACK_PASS" if args.replay else "RAW_AWG_TX_LOOPBACK_PASS")
        finally:
            if proc.poll() is None:
                (root/"cancel.txt").touch()
                proc.terminate()
                proc.wait(timeout=5)


if __name__ == "__main__":
    main()
