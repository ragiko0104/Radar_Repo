"""Exercise the MATLAB OEO driver with a mock M8195A and a loopback-only DDS."""
import argparse
import json
import os
from pathlib import Path
import socket
import struct
import subprocess
import tempfile
import time
import zlib


def exercise(root, sock, proc, cancel=False, bad_shape=False):
    pending = running = armed = configured = cyclic = False
    active = last = sequence = 0
    version, started, count = 1, None, 0
    commands = [("tune", 35.1676), ("tune", 800), ("freeze", 0)]
    if cancel:
        commands = commands[:1]
    delays = [8, 14067, 320000]
    uploads = step = 0
    modes = []
    limit = time.monotonic() + 120
    while proc.poll() is None and time.monotonic() < limit:
        ack = root / (f"request_{step}.ack" if step else "tuning.txt")
        if ack.exists() and not (root/"rx_armed.txt").exists() and not (root/"cancel.txt").exists():
            assert ack.read_text().startswith("731 ")
            if step < len(commands):
                op, us = commands[step]
                step += 1
                path = root/f"request_{step}.json"
                path.with_suffix(".tmp").write_text(json.dumps(dict(sid="731", op=op, startUs=us)))
                path.with_suffix(".tmp").rename(path)
            elif cancel:
                (root/"cancel.txt").write_text("731")
            else:
                assert (root/"tx_ready.txt").read_text() == "731"
                (root/"rx_armed.txt").write_text("731")
        try:
            packet, addr = sock.recvfrom(1500)
        except socket.timeout:
            continue
        assert addr[0] == "127.0.0.1"
        now = time.monotonic()
        if armed and now >= started:
            cycles = 1 + int((now - started)/.033)
            if cycles != count:
                count = cycles
                running = True
                if pending:
                    active, pending = sequence, False
        header, _, seq, size = struct.unpack("!4I", packet[:16])
        assert header == 0x01030001 and size == (len(packet)-16) << 16
        words = struct.unpack(f"!{(len(packet)-16)//4}I", packet[16:])
        op = words[0]
        extra = [0]*4
        if op == 1:
            flags = 0x58800 | (configured << 10) | (armed << 7) | (armed << 8) | (running << 9)
            extra = [flags, last, count, active]
        elif op in (17, 20):
            assert configured and not armed
            modes.append(words)
            if bad_shape and words == (20, 2):
                extra[2] = 1
        elif op == 13:
            if words[1] == 0:
                flags = int(cyclic)*17 | (int(pending) << 2) | (running << 3) | (int(count > 1) << 1)
                extra = [flags, sequence if pending else 0, active, (0xffffffc0 + count) % 2**32]
            else:
                extra = [count, 400000, 32, 0]
        else:
            assert seq > last
            last = seq
            if op in (2, 3):
                armed = running = pending = False
            elif op == 5:
                _, version, frame_words, crc = words
                assert frame_words == 400000
                image = bytearray()
            elif op == 6:
                assert words[2:] == (400000, 128000, 0, 0, 0, 0)*10 + (0,)*36
                image.extend(packet[24:])
            elif op == 14:
                ch = words[2]
                assert ch in (0,1) and len(words) == 131 and len(image) == (96+128*ch)*4
                lo, hi = [(597333,1280000), (0,597333)][ch]
                for j in range(16):
                    n = 128000*j
                    w = words[3+8*j:11+8*j]
                    left, right = max(0,lo-n), min(128000,hi-n)
                    if left >= right:
                        assert w == (0,)*8
                        continue
                    assert w[:2] == (left, right)
                    df = (w[4]+(w[5]<<32)) % (1<<64)
                    step_word = 6000000000*(1<<48)//(6400000000*1279999)
                    assert df == ((2*ch-1)*step_word) % (1<<64)
                    f0 = ([6_000_000_000,400_000_000][ch]*(1<<48))//6_400_000_000
                    assert w[2]+(w[3]<<32) == (f0+n*df) % (1<<48)
                    phase = w[6]+(w[7]<<32)
                    if n <= lo:
                        phase0 = (phase-2*n*f0-n*n*df) % (1<<49)
                    assert phase == (phase0+2*n*f0+n*n*df) % (1<<49)
                image.extend(packet[28:])
            elif op == 7:
                assert words[2] == len(image)//4-96-256
                image.extend(packet[28:])
            elif op == 8:
                assert len(image) == (96+256+8192)*4 and zlib.crc32(image) == crc
                assert image[(96+256)*4:] == (root/"original.bin").read_bytes()
                configured = True
            elif op == 11:
                assert not bad_shape, "Reached SET_BURST with a stale shape"
                assert modes == [(17,), (20, 0), (20, 1), (20, 2)]
                assert configured and words == (11, version, 1, 400000, 32)
                cyclic = True
            elif op == 12:
                assert cyclic and not pending and words[1] == version
                assert zlib.crc32(packet[28:]) == words[2]
                assert words[3:] == tuple(delays[uploads]+8000*k for k in range(10))*32
                uploads += 1
                pending, sequence = True, seq
            elif op == 4:
                assert not armed and pending and started is None
                armed, started = True, now+.1
            else:
                raise AssertionError(op)
        sock.sendto(struct.pack("!4I8I", header, 0, 0, 32 << 16, 0x4d4c4631, seq,
                                op << 16, version, *extra), addr)
    assert proc.poll() == 0 and not armed and not pending
    assert (root/"stopped.txt").read_text() == "731"
    if bad_shape:
        assert modes == [(17,), (20, 0), (20, 1), (20, 2)] and uploads == 0 and started is None
        assert not (root/"tx_done.txt").exists() and not (root/"tuning.txt").exists()
        print("OEO_STALE_SHAPE_REJECTED")
        return
    if cancel:
        assert not (root/"tx_done.txt").exists() and uploads == 2
        print("OEO_CANCEL_OK")
        return
    record = json.loads((root/"tx_cycle.json").read_text(encoding="utf-8-sig"))
    assert record["imageCrc32"] == crc and not record["singleStatus"]["enabled"]
    assert not record["shapeStatus"]["active"] and not any(record["shapeStatus"]["header"])
    assert record["waveform"]["calibrationCrc32"] == zlib.crc32((root/"original.bin").read_bytes())
    assert record["mock"] and record["startUs"] == 800 and record["cyclesAfterArm"] >= 152
    assert record["segmentStartsUs"] == list(range(800,1000,20))
    w = record["waveform"]
    assert (w["pulseUs"], w["priUs"], w["startHz"], w["stopHz"], w["adcSamples"]) == (200,1000,12e9,18e9,40000)
    assert record["scpiLog"].count(":INIT:IMM") == 1 and uploads == 3
    assert (root/"tx_done.txt").read_text() == "731"
    assert [x["segLoop"] for x in json.loads((root/"awg.json").read_text())["sequenceTable"]] == [1,3299]
    print("OEO_LOOPBACK_OK", record["cyclesAfterArm"])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("tx", type=Path)
    parser.add_argument("--model", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--cancel", action="store_true")
    mode.add_argument("--bad-shape", action="store_true")
    args = parser.parse_args()
    bench = Path(__file__).resolve().parents[1]
    model = (args.model or args.tx/"calibration"/"chassis18_H.mat").resolve()
    assert model.is_file(), "Pass --model with the original chassis18_H.mat"
    paths = [bench/"matlab", bench.parent/"functions"/"hil", args.tx, args.tx/"reference"]
    quoted = ",".join("'" + str(p.resolve()).replace("'", "''") + "'" for p in paths)
    cmd = (f"addpath({quoted}); q=jsondecode(fileread(getenv('OEO_LOOPBACK_CONFIG'))); "
           "[~,oldCal]=multilfm.compileChassis18(q.modelFile); "
           "fid=fopen(fullfile(q.sessionDir,'original.bin'),'w','ieee-be'); "
           "assert(fwrite(fid,oldCal,'uint32')==8192); fclose(fid); ")
    if args.bad_shape:
        cmd += ("try, bench_raw_capture(q); error('bad shape accepted'); "
                "catch ex, assert(strcmp(ex.identifier,'bench:OeoMirror'),'%s',ex.message); end;")
    else:
        cmd += ("r=bench_raw_capture(q); "
                "s=r.snapshot; assert(~any(s.outputsEnabled)); "
                "assert(sum(s.scpiLog==':INIT:IMM')==1); "
                "d=typecast(s.segments(3).segmentBytes,'int16'); v=zeros(640000,1,'int16'); "
                "v(320001:384000)=768; assert(isequal(d(:),v));")
    with tempfile.TemporaryDirectory() as tmp, socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        root = Path(tmp)
        print(root, flush=True)
        (root/"cfg.json").write_text(json.dumps(dict(action="loopback", sessionDir=tmp, sid="731", modelFile=str(model),
                                                     cpiCount=152, leadUs=1000, oeo=dict(startUs=.02))))
        sock.bind(("127.0.0.1", 5000))
        sock.settimeout(.05)
        # MATLAB helper processes may outlive -batch and lock their cwd on Windows.
        env = dict(os.environ, OEO_LOOPBACK_CONFIG=str(root/"cfg.json"))
        proc = subprocess.Popen(["matlab", *(["-wait"] if os.name == "nt" else []), "-batch", cmd], cwd=bench, env=env)
        try:
            exercise(root, sock, proc, args.cancel, args.bad_shape)
        finally:
            if proc.poll() is None:
                (root/"cancel.txt").touch()
                proc.terminate()
                proc.wait(timeout=10)


if __name__ == "__main__":
    main()
