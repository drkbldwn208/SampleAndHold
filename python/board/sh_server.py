"""Board-side helper for sh_link.py: runs on the Red Pitaya (PYNQ venv, as root).

Protocol: one JSON request per line on stdin, one JSON reply per line on stdout.
    {"op": "loaded"}                         -> {"ok": true, "loaded": bool}
    {"op": "load", "bit": "/path/x.bit"}     -> {"ok": true, "ips": [...]}
    {"op": "io", "ops": [["w", addr, val] | ["r", addr] | ["sleep", s], ...]}
                                             -> {"ok": true, "out": [reads...]}
    {"op": "sweep", "pkpk": V, "freq": Hz, "offset": V, "shape": "triangle|sine|square"}
    {"op": "sweep_stop"} -> {"rate": updates/s}      {"op": "sweep_status"} -> {"running", "rate", ...}
  Sequencer bit only (on an older bit these addresses have no slave):
    {"op": "seq_load", "samples": [counts...], "ctrl": pin/edge/hold_last bits, "divider": clocks}
                                             -> {"ok": true, "n": samples}   (left disabled)
    {"op": "mon", "n": N, "dt": s}           -> {"ok": true, "t": [s...], "in": [...], "out": [...]}
                 optional "trig": i          -> software trigger of the sequencer just before sample i
                 optional "wait": s          -> hardware trigger: start when the armed sequencer starts
                                                playing (up to s seconds), n/10 samples from before; t = 0 at the edge
The sweep is a software loop rewriting the setpoint register (manual mode: OUT1 = setpoint - IN1).
Register access is refused until the overlay has been loaded since the last boot
(reading unmapped AXI addresses hangs the Zynq). The marker lives in /run (tmpfs).
"""
import collections
import contextlib
import json
import math
import os
import sys
import threading
import time

MARKER = "/run/sample_and_hold_loaded"
ALLOWED = (0x40020000, 0x40030000, 0x40040000, 0x40050000,
           0x40060000,  # servo AXI GPIO blocks only; 0x40060000 = dac_manual_setpoint (bit 0b68dc1+)
           0x40070000, 0x40080000, 0x40090000)  # seq_ctrl, servo_monitor, seq_status (sequencer bit)
DAC_MANUAL_BASE = 0x40060000   # ch1 (+0) = DAC counts, ch2 (+8) = enable (bypasses the PI)
SEQ_CTRL_BASE = 0x40070000     # ch1 = control word, ch2 = divider (clocks per sample)
MON_BASE = 0x40080000          # ch1 = IN1 | IN2 << 16, ch2 = OUT1 | effective setpoint << 16 (read only)
SEQ_STATUS_BASE = 0x40090000   # bits 12:0 index, 13 running, 14 done, 15 trigger pin level, 16 active
SEQ_BRAM_BASE, SEQ_MAX = 0x40100000, 8192   # setpoint table, one 32-bit word per sample
mm = {}
sweep = {"thread": None, "stop": None, "rate": 0.0, "params": None}


def _mmio(base):
    return mm.get(base) or mm.setdefault(base, MMIO(base, 0x10000))


def _sp_counts(v):
    return max(-8192, min(8191, round(v * 8192)))


def _sweep_loop(stop, p):
    """Software waveform: rewrite the manual DAC register as fast as Python allows.

    The manual output bypasses the PI, so OUT1 follows this waveform regardless of IN1
    (unless the servo is in HOLD, which has priority over the manual output).
    """
    m = _mmio(DAC_MANUAL_BASE)
    write = m.write
    amp, f, off, shape = p["pkpk"] / 2, p["freq"], p["offset"], p["shape"]
    write(0, _sp_counts(off) & 0x3FFF)
    m.write(8, 1)                        # manual output on
    two_pi = 2 * math.pi
    t0 = time.perf_counter()
    n = 0
    try:
        while not stop.is_set():
            ph = ((time.perf_counter() - t0) * f) % 1.0
            if shape == "triangle":
                y = 4 * ph - 1 if ph < 0.5 else 3 - 4 * ph
            elif shape == "sine":
                y = math.sin(two_pi * ph)
            else:  # square
                y = 1.0 if ph < 0.5 else -1.0
            write(0, _sp_counts(off + amp * y) & 0x3FFF)
            n += 1
            if n & 0x3FF == 0:
                sweep["rate"] = n / (time.perf_counter() - t0)
    finally:
        write(0, _sp_counts(off) & 0x3FFF)   # park at the offset when stopped


def sweep_start(p):
    sweep_stop()
    if p["shape"] not in ("triangle", "sine", "square"):
        raise ValueError("shape must be triangle, sine or square")
    if not 0 < p["freq"] <= 5000:
        raise ValueError("frequency must be in (0, 5000] Hz")
    if p["offset"] - p["pkpk"] / 2 < -1 or p["offset"] + p["pkpk"] / 2 > 1 or p["pkpk"] <= 0:
        raise ValueError("offset +- pkpk/2 must stay within -1 .. 1 V")
    if not os.path.exists(MARKER):
        raise RuntimeError("overlay not loaded since last boot - load it first")
    stop = threading.Event()
    th = threading.Thread(target=_sweep_loop, args=(stop, p), daemon=True)
    sweep.update(thread=th, stop=stop, rate=0.0, params=p)
    th.start()


def sweep_stop():
    if sweep["thread"] is not None:
        sweep["stop"].set()
        sweep["thread"].join(timeout=2)
    rate = sweep["rate"]
    sweep.update(thread=None, stop=None, params=None)
    return rate


def sweep_status():
    running = sweep["thread"] is not None and sweep["thread"].is_alive()
    return {"running": running, "rate": sweep["rate"], "params": sweep["params"]}


def reply(**kw):
    sys.stdout.write(json.dumps(kw) + "\n")
    sys.stdout.flush()


def load(bit):
    sweep_stop()
    from pathlib import Path
    from pynq import Overlay
    from pynq.lib import AxiGPIO  # noqa: F401  (registers the AXI GPIO driver)
    from pynq.pl_server import embedded_device
    from pynq.pl_server.global_state import clear_global_state
    clear_global_state()
    cache = Path(embedded_device.__file__).parent / "_current_metadata.pkl"
    if cache.exists():
        cache.unlink()
    with contextlib.redirect_stdout(sys.stderr):  # keep stdout clean for the protocol
        ol = Overlay(bit)
    with open(MARKER, "w") as f:
        f.write(bit)
    mm.clear()
    return list(ol.ip_dict)


def io(ops):
    if not os.path.exists(MARKER):
        raise RuntimeError("overlay not loaded since last boot - load it first")
    out = []
    for op in ops:
        if op[0] == "sleep":
            time.sleep(float(op[1]))
            continue
        addr = int(op[1])
        base = addr & ~0xFFFF
        if base not in ALLOWED or addr & 0x3 or addr - base > 0xC:
            raise ValueError(f"address 0x{addr:08X} not in the servo register map")
        m = _mmio(base)
        if op[0] == "w":
            m.write(addr - base, int(op[2]) & 0xFFFFFFFF)
        elif op[0] == "r":
            out.append(m.read(addr - base))
        else:
            raise ValueError(f"bad op {op!r}")
    return out


def seq_load(samples, ctrl, divider):
    """Write a setpoint table for the sequencer and leave it disabled (arm with a ctrl write).

    `ctrl` carries only hold_last (bit 1), fall_edge (bit 3) and the trigger pin (bits 7:4);
    the length field is set from len(samples) here.
    """
    if not os.path.exists(MARKER):
        raise RuntimeError("overlay not loaded since last boot - load it first")
    n = len(samples)
    if not 1 <= n <= SEQ_MAX:
        raise ValueError(f"the table needs 1 .. {SEQ_MAX} samples, got {n}")
    if not 1 <= int(divider) <= 0xFFFFFFFF:
        raise ValueError("divider must be 1 .. 2**32 - 1 clocks")
    c = _mmio(SEQ_CTRL_BASE)
    c.write(0, 0)                         # disable first: aborts playback while the table changes
    table = (mm.get(SEQ_BRAM_BASE) or mm.setdefault(SEQ_BRAM_BASE, MMIO(SEQ_BRAM_BASE, 4 * SEQ_MAX))).array
    words = [int(v) & 0x3FFF for v in samples]
    table[:n] = words
    if [int(w) for w in table[:n]] != words:
        raise RuntimeError("setpoint table did not read back")
    c.write(8, int(divider))
    c.write(0, (int(ctrl) & 0xFA) | ((n - 1) << 8))
    return n


def mon(n, dt, trig=None, wait=0.0):
    """n snapshots of the two monitor words, dt seconds apart (0 = as fast as Python reads).

    One request blocks the server for the whole burst, so keep n * dt short.
    `trig` = sample index at which the sequencer gets a software trigger (pulse of ctrl
    bit 2), so the played table falls inside the burst.
    `wait` > 0 = hardware trigger: free-run until the armed sequencer starts playing (its
    E1 edge), at most `wait` seconds; the last n/10 samples from before are kept and the
    times are relative to the edge (from the sequencer index, so the table must still be
    playing at the first poll, ~30 us).
    """
    if not os.path.exists(MARKER):
        raise RuntimeError("overlay not loaded since last boot - load it first")
    n, dt, wait = max(1, min(int(n), 5000)), float(dt), min(float(wait or 0), 60.0)
    if n * dt > 5:
        raise ValueError("monitor burst longer than 5 s")
    a = _mmio(MON_BASE).array            # numpy view: a[0] = ch1 data, a[2] = ch2 data
    c = _mmio(SEQ_CTRL_BASE)
    t, w_in, w_out = [], [], []
    clock = time.perf_counter
    ring = ()
    t0 = clock()
    if wait:
        s = _mmio(SEQ_STATUS_BASE).array
        tick = max(1, c.read(8)) * 8e-9  # time per table sample
        ring = collections.deque(maxlen=max(1, n // 10))
        while True:
            w = int(s[0])
            now = clock()
            if w & 0x2000:               # running
                break
            if now - t0 > wait:
                raise TimeoutError(f"no trigger within {wait:g} s (is the sequencer armed?)")
            ring.append((now, int(a[0]), int(a[2])))
        t0 = now - (w & 0x1FFF) * tick   # time of the trigger edge
        n -= len(ring)
    ts = clock()
    for i in range(n):
        if dt:
            time.sleep(max(0.0, ts + i * dt - clock()))
        if i == trig:
            w = c.read(0) & ~4
            c.write(0, w | 4)
            c.write(0, w)
        t.append(round(clock() - t0, 6))
        w_in.append(int(a[0]))
        w_out.append(int(a[2]))
    if ring:                             # the samples from before the edge go in front
        t = [round(x[0] - t0, 6) for x in ring] + t
        w_in = [x[1] for x in ring] + w_in
        w_out = [x[2] for x in ring] + w_out
    return {"t": t, "in": w_in, "out": w_out}


from pynq import MMIO  # noqa: E402  slow (~8 s) - pay it at connect time, not on first request

reply(ok=True, hello=True, loaded=os.path.exists(MARKER))
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    try:
        req = json.loads(line)
        if req["op"] == "loaded":
            reply(ok=True, loaded=os.path.exists(MARKER))
        elif req["op"] == "load":
            reply(ok=True, ips=load(req["bit"]))
        elif req["op"] == "io":
            reply(ok=True, out=io(req["ops"]))
        elif req["op"] == "sweep":
            sweep_start({k: req[k] for k in ("pkpk", "freq", "offset", "shape")})
            reply(ok=True)
        elif req["op"] == "sweep_stop":
            reply(ok=True, rate=sweep_stop())
        elif req["op"] == "sweep_status":
            reply(ok=True, **sweep_status())
        elif req["op"] == "seq_load":
            reply(ok=True, n=seq_load(req["samples"], req["ctrl"], req["divider"]))
        elif req["op"] == "mon":
            reply(ok=True, **mon(req["n"], req["dt"], req.get("trig"), req.get("wait")))
        else:
            reply(ok=False, error=f"unknown op {req['op']!r}")
    except Exception as e:  # report and keep serving
        reply(ok=False, error=f"{type(e).__name__}: {e}")
sweep_stop()  # PC closed the link: stop any sweep, OUT1 parks at the sweep offset
