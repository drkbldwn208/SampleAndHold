"""Persistent SSH link to board/sh_server.py on the PYNQ Red Pitaya, plus servo register helpers."""
import json
import queue
import subprocess
import threading
from pathlib import Path

HERE = Path(__file__).resolve().parent
KEY = Path.home() / ".ssh" / "id_ed25519"
REMOTE_DIR = "/home/xilinx/sample_and_hold"
BITFILE = f"{REMOTE_DIR}/sample_and_hold.bit"
PY = "/usr/local/share/pynq-venv/bin/python"
ENV = ". /etc/profile.d/boardname.sh; . /etc/profile.d/xrt_setup.sh >/dev/null 2>&1; "

# AXI GPIO blocks: channel 1 data at +0x0, channel 2 data at +0x8
REG = {
    "kp": 0x40020000, "ki": 0x40020008,
    "setpoint": 0x40030000, "int_reset": 0x40030008,
    "polarity": 0x40040000, "trig_status": 0x40040008,
    "pin_select": 0x40050000, "e1_status": 0x40050008,
    # upstream commit 0b68dc1+: true manual DAC output (bypasses PI, freezes the integrator)
    "dac_manual": 0x40060000, "dac_manual_en": 0x40060008,
    # sequencer bit only - an older bit has no slave at
    # these addresses, do not touch them there
    "seq_ctrl": 0x40070000, "seq_div": 0x40070008, "seq_status": 0x40090000,
    "mon_in": 0x40080000, "mon_out": 0x40080008,
}
SEQ_MAX, CLK_HZ = 8192, 125e6     # setpoint table length, sample clock

# Register scaling (see SampleAndHold notebook)
def kp_counts(kp):            # gain = counts / 2**15, [-1, 1)
    return max(-32768, min(32767, round(kp * 2**15)))

def ki_counts(ki_per_s):      # gain = counts * 125e6 / 2**23 per second
    return max(-32768, min(32767, round(ki_per_s * 2**23 / 125e6)))

def sp_counts(volts):         # nominal +-1 V ADC range -> 8192 counts / V
    return max(-8192, min(8191, round(volts * 2**13)))

KP_LSB, KI_LSB, SP_LSB = 2**-15, 125e6 / 2**23, 2**-13


def volts14(word):            # 14-bit signed field in the low bits of `word` -> volts
    v = word & 0x3FFF
    return (v - 0x4000 if v & 0x2000 else v) * SP_LSB


def ramp_shape(base, top, t_rise, t_flat, t_fall, dt):
    """Setpoint table [V]: base -> top in t_rise, top for t_flat, back to base in t_fall."""
    nr, nf, nd = (max(0, round(t / dt)) for t in (t_rise, t_flat, t_fall))
    up = [base + (top - base) * (i + 1) / nr for i in range(nr)]
    down = [top + (base - top) * (i + 1) / nd for i in range(nd)]
    return up + [top] * nf + down


def _ssh_base():
    o = ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
         "-o", "StrictHostKeyChecking=accept-new", "-o", "ServerAliveInterval=5"]
    if KEY.exists():
        o += ["-i", str(KEY)]
    return o


class BoardError(RuntimeError):
    pass


class Link:
    def __init__(self, host="192.168.1.66", log=print):
        self.host, self.log = host, log
        self.proc = None
        self.lines = queue.Queue()
        self.lock = threading.Lock()

    # --- connection ---------------------------------------------------------------
    def connect(self):
        self.close()
        self._upload_server()
        cmd = _ssh_base() + [f"root@{self.host}", ENV + f"{PY} -u {REMOTE_DIR}/sh_server.py"]
        self.proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.PIPE, text=True, bufsize=1,
                                     creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        self.lines = queue.Queue()
        threading.Thread(target=self._pump, args=(self.proc.stdout, self.lines), daemon=True).start()
        threading.Thread(target=self._pump_err, args=(self.proc.stderr,), daemon=True).start()
        hello = self._get(timeout=45)  # includes the board importing pynq (~10 s)
        return hello.get("loaded", False)

    def _upload_server(self):
        r = subprocess.run(["scp", *_ssh_base()[1:], str(HERE / "board" / "sh_server.py"),
                            f"root@{self.host}:{REMOTE_DIR}/sh_server.py"],
                           capture_output=True, text=True,
                           creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        if r.returncode:
            raise BoardError("cannot reach board: " + (r.stderr.strip() or "scp failed"))

    @staticmethod
    def _pump(stream, q):
        for line in stream:
            q.put(line)
        q.put(None)

    def _pump_err(self, stream):
        for line in stream:
            line = line.strip()
            if line:
                self.log("[board] " + line)

    def close(self):
        if self.proc and self.proc.poll() is None:
            try:
                self.proc.stdin.close()
                self.proc.wait(timeout=3)
            except Exception:
                self.proc.kill()
        self.proc = None

    @property
    def connected(self):
        return self.proc is not None and self.proc.poll() is None

    # --- requests -----------------------------------------------------------------
    def _get(self, timeout):
        try:
            line = self.lines.get(timeout=timeout)
        except queue.Empty:
            raise BoardError("board did not answer (timeout)")
        if line is None:
            raise BoardError("connection to board closed")
        rep = json.loads(line)
        if not rep.get("ok"):
            raise BoardError(rep.get("error", "unknown board error"))
        return rep

    def request(self, timeout=10, **req):
        with self.lock:
            if not self.connected:
                raise BoardError("not connected")
            self.proc.stdin.write(json.dumps(req) + "\n")
            self.proc.stdin.flush()
            return self._get(timeout)

    def is_loaded(self):
        return self.request(op="loaded")["loaded"]

    def load(self, bit=BITFILE):
        return self.request(op="load", bit=bit, timeout=60)["ips"]

    def io(self, ops):
        return self.request(op="io", ops=ops)["out"]

    # --- servo helpers --------------------------------------------------------------
    def write(self, name, value):
        self.io([["w", REG[name], value]])

    def set_pid(self, kp, ki, setpoint_v):
        """Write the PI gains/setpoint and hand OUT1 back to the PI (manual DAC output off)."""
        self.io([["w", REG["kp"], kp_counts(kp) & 0xFFFF],
                 ["w", REG["ki"], ki_counts(ki) & 0xFFFF],
                 ["w", REG["setpoint"], sp_counts(setpoint_v) & 0x3FFF],
                 ["w", REG["dac_manual_en"], 0]])

    def reset_integrator(self):
        self.io([["w", REG["int_reset"], 1], ["sleep", 0.001], ["w", REG["int_reset"], 0]])

    def set_manual_out(self, volts):
        """True manual OUT1 (bit 0b68dc1+): the DAC gets `volts` directly, the PI is bypassed
        and its integrator is frozen. Kp/Ki/setpoint are left untouched. HOLD still has
        priority: while the servo is held the DAC keeps the held value instead.
        """
        self.io([["w", REG["dac_manual"], sp_counts(volts) & 0x3FFF],
                 ["w", REG["dac_manual_en"], 1]])

    def sweep_start(self, pkpk, freq, offset=0.0, shape="triangle"):
        """Manual DAC output + software waveform written to the manual register."""
        self.set_manual_out(offset)
        self.request(op="sweep", pkpk=pkpk, freq=freq, offset=offset, shape=shape)

    def sweep_stop(self):
        return self.request(op="sweep_stop")["rate"]

    def sweep_status(self):
        return self.request(op="sweep_status")

    def set_polarity(self, hold_when_high):
        self.write("polarity", 0 if hold_when_high else 1)

    def set_pin(self, e1_pin):
        if not 3 <= e1_pin <= 18:
            raise ValueError("E1 pin must be 3..18")
        self.write("pin_select", e1_pin - 3)

    def status(self):
        """Live trigger state plus the settings actually in the registers.

        The AXI GPIO output registers read back what was written (checked on hardware),
        so this is the board's real state.
        """
        t, g, kp, ki, sp, pol, mv, me = self.io([["r", REG[n]] for n in
                                                 ("trig_status", "e1_status", "kp", "ki", "setpoint",
                                                  "polarity", "dac_manual", "dac_manual_en")])
        sx = lambda v, bits: v - (1 << bits) if v & (1 << (bits - 1)) else v
        return {"pin_high": bool(t & 1), "hold": bool(t & 2),
                "pin": ((g >> 16) & 0xF) + 3, "e1": g & 0xFFFF,
                "kp": sx(kp & 0xFFFF, 16) * KP_LSB, "ki": sx(ki & 0xFFFF, 16) * KI_LSB,
                "setpoint": sx(sp & 0x3FFF, 14) * SP_LSB, "hold_when_high": not (pol & 1),
                "manual_en": bool(me & 1), "manual_v": sx(mv & 0x3FFF, 14) * SP_LSB}

    # --- setpoint sequencer + monitor (sequencer bit only) ----------------------------
    def seq_load(self, samples_v, dt_s, trigger_pin, falling=False, hold_last=False):
        """Upload a setpoint table [V at IN1], one sample every dt_s, played on an edge of
        E1 `trigger_pin`. The sequencer is left disabled: arm it with seq_enable(True).
        Returns the real sample time (dt_s rounded to a whole number of 8 ns clocks).
        """
        if not 3 <= trigger_pin <= 18:
            raise ValueError("E1 pin must be 3..18")
        if not 1 <= len(samples_v) <= SEQ_MAX:
            raise ValueError(f"the table needs 1 .. {SEQ_MAX} samples, got {len(samples_v)}")
        div = max(1, round(dt_s * CLK_HZ))
        ctrl = (bool(hold_last) << 1) | (bool(falling) << 3) | ((trigger_pin - 3) << 4)
        self.request(op="seq_load", samples=[sp_counts(v) for v in samples_v],
                     ctrl=ctrl, divider=div, timeout=30)
        return div / CLK_HZ

    def seq_enable(self, on):
        """Arm (wait for the trigger edge) or disable (aborts playback, back to the register setpoint)."""
        c = self.io([["r", REG["seq_ctrl"]]])[0]
        self.write("seq_ctrl", (c | 1) if on else (c & ~1))

    def seq_soft_trigger(self):
        c = self.io([["r", REG["seq_ctrl"]]])[0] & ~4
        self.io([["w", REG["seq_ctrl"], c | 4], ["w", REG["seq_ctrl"], c]])

    def seq_status(self):
        c, d, s = self.io([["r", REG[n]] for n in ("seq_ctrl", "seq_div", "seq_status")])
        return {"enabled": bool(c & 1), "hold_last": bool(c & 2), "falling": bool(c & 8),
                "pin": ((c >> 4) & 0xF) + 3, "n": ((c >> 8) & 0x1FFF) + 1, "dt": max(1, d) / CLK_HZ,
                "index": s & 0x1FFF, "running": bool(s & 1 << 13), "done": bool(s & 1 << 14),
                "pin_high": bool(s & 1 << 15), "active": bool(s & 1 << 16)}

    def monitor(self, n=200, dt=0.0, trig=None, wait=0.0):
        """n snapshots of IN1 / IN2 / OUT1 / effective setpoint [V], dt seconds apart
        (0 = as fast as the board's Python reads). "t" is the time of each sample in the burst.
        trig = i: software trigger of the sequencer just before sample i (table inside the burst).
        wait = s: hardware trigger: the burst starts when the armed sequencer starts playing
                  (its E1 edge), waiting at most s seconds; n/10 samples are from before the
                  edge and t = 0 is the edge. Blocks the board server while it waits.
        """
        r = self.request(op="mon", n=n, dt=dt, trig=trig, wait=wait, timeout=10 + n * dt + wait)
        return {"t": r["t"],
                "in1": [volts14(w) for w in r["in"]], "in2": [volts14(w >> 16) for w in r["in"]],
                "out1": [volts14(w) for w in r["out"]], "setpoint": [volts14(w >> 16) for w in r["out"]]}
