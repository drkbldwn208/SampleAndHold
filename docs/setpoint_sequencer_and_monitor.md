# Setpoint sequencer and servo monitor

This upgrade adds two things to the sample-and-hold servo and changes nothing else:

- **Setpoint sequencer**: a trigger edge on an E1 pin plays a table of up to 8192
  setpoints into the PI controller, for shaping a light pulse with hardware timing.
- **Servo monitor**: a read-only register pair with the current IN1, IN2, OUT1 and the
  setpoint in use, for a slow software scope.

After power-on or an overlay reload the sequencer is disabled, and the servo then
behaves exactly as in the previous bitstream. The existing registers, their addresses
and the notebook are unchanged.

## What was added

| Block | Address | Access | Content |
|---|---|---|---|
| `seq_ctrl` ch1 | `0x40070000` | RW | control word, see below |
| `seq_ctrl` ch2 | `0x40070008` | RW | divider: 125 MHz clocks per table sample (0 and 1 both mean 8 ns) |
| `servo_monitor` ch1 | `0x40080000` | RO | bits 13:0 IN1, bits 29:16 IN2 (14-bit signed) |
| `servo_monitor` ch2 | `0x40080008` | RO | bits 13:0 OUT1, bits 29:16 setpoint in use |
| `seq_status` | `0x40090000` | RO | bits 12:0 index, 13 running, 14 done, 15 trigger pin level, 16 override active |
| `seq_bram_ctrl` | `0x40100000` | RW | 8192 words of 32 bits, bits 13:0 = setpoint counts |

Control word:

| Bits | Name | Meaning |
|---|---|---|
| 0 | enable | 1 = armed. 0 aborts playback at once and returns to the setpoint register |
| 1 | hold_last | 1 = keep the last sample until the next trigger or a disable |
| 2 | soft_trig | software trigger on 0 -> 1 |
| 3 | fall_edge | 1 = trigger on the falling edge of the pin |
| 7:4 | pin | E1 pin - 3, same numbering as the hold selector |
| 20:8 | last | number of samples - 1 |

Setpoint counts use the same scale as the setpoint register (8192 counts per volt at
IN1). While a table plays, the PI error uses the table value instead of the setpoint
register; hold and the manual DAC output keep their priority. Each sample lasts exactly
`divider` clocks. A new trigger is accepted only when playback is not running. The
trigger pin can be the hold pin, so a table can start on the edge that releases the hold.

Source changes: new `src/setpoint_sequencer.v`; `src/sample_and_hold.sv` got the ports
`setpoint_ext`, `setpoint_ext_en` and `setpoint_mon`; `scripts/block_design.tcl` adds
the blocks above (AXI interconnect now has 9 masters).

## Upgrading a board

1. Close every other program that talks to the board's registers. Reading registers
   while the overlay is being loaded can hang the board.
2. Keep a copy of the old `sample_and_hold.bit` / `.hwh` on the board, then copy the new
   pair from `pynq_overlays/latest/` over them. The two files must match.
3. Load the overlay (first notebook cell, or `Link.load()` below). Loading resets every
   register to 0, so write Kp, Ki, setpoint, polarity and pin selection again.
4. Nothing else is needed. Use the sequencer and monitor from the notebook with the
   snippet below, or from a PC with `python/sh_link.py`.

## Use from the notebook

```python
from pynq import MMIO

seq    = MMIO(0x40070000, 0x10000)          # +0 control word, +8 divider
mon    = MMIO(0x40080000, 0x10000)          # read only
status = MMIO(0x40090000, 0x10000)          # read only
table  = MMIO(0x40100000, 4 * 8192).array   # one word per sample

def volts(word):                            # 14-bit signed field -> volts
    v = word & 0x3FFF
    return (v - 0x4000 if v & 0x2000 else v) / 8192

def load_table(volts_list, dt_s, e1_pin=5, falling=False, hold_last=False):
    counts = [max(-8192, min(8191, round(v * 8192))) & 0x3FFF for v in volts_list]
    seq.write(0, 0)                         # disable while the table changes
    table[:len(counts)] = counts
    seq.write(8, max(1, round(dt_s * 125e6)))
    seq.write(0, (hold_last << 1) | (falling << 3) | ((e1_pin - 3) << 4)
                 | ((len(counts) - 1) << 8))

def arm(on=True):
    c = seq.read(0)
    seq.write(0, (c | 1) if on else (c & ~1))

def soft_trigger():
    c = seq.read(0) & ~4
    seq.write(0, c | 4)
    seq.write(0, c)

def read_monitor():
    a, b = mon.read(0), mon.read(8)
    return {"in1": volts(a), "in2": volts(a >> 16),
            "out1": volts(b), "setpoint": volts(b >> 16)}

load_table([0.30 + 0.03 * i / 999 for i in range(1000)], 1e-6)   # 1 ms ramp, E1 pin 5
arm()             # plays on the next rising edge of the pin
soft_trigger()    # or start it from software
print(read_monitor(), hex(status.read(0)))
arm(False)
```

## Use from a PC (optional)

`python/sh_link.py` keeps one SSH session open to `python/board/sh_server.py`, which it
copies to `/home/xilinx/sample_and_hold/` on the board and runs in the PYNQ venv. It
needs the OpenSSH client and key login as root. It also wraps the existing registers
(gains, setpoint, polarity, pin, manual output).

```python
from sh_link import Link, ramp_shape

link = Link("192.168.1.66")
link.connect()
shape = ramp_shape(0.30, 0.33, 1e-3, 0.5e-3, 1e-3, 1e-6)   # base, top, rise, flat, fall, dt
link.seq_load(shape, 1e-6, trigger_pin=5)
link.seq_enable(True)
m = link.monitor(n=2500, wait=30)    # capture around the next trigger edge, t = 0 at the edge
link.seq_enable(False)
```

`monitor()` polls the monitor registers from Python on the board, about 49 000 samples
per second (20 us apart). The two words are separate snapshots, not a coherent capture,
and anything faster than a few kHz still needs a real scope.

## Build

The shipped bit was built from this source with the unmodified
`scripts/vivado_build.tcl` in Vivado 2023.1 on Windows: timing met (WNS 0.171 ns),
5161 LUT (29 %), 8 RAMB36, 2 DSP. `make all` with Vivado 2024.1 was not run for this
change. `scripts/test_sample_and_hold_rtl_windows.ps1` is a PowerShell port of the test
script for a Windows Vivado install.

## What was tested

Simulation (xsim 2023.1): all testbenches pass, including the new `tb_setpoint_ext`
and `tb_setpoint_sequencer`.

On a STEMlab 125-14 Gen 2 with PYNQ 3.0, through `sh_link.py`:

- The existing registers behave as before and a running lock was kept after reloading
  and rewriting the settings.
- A 32-sample table at 4 ms per sample, software triggered: every value appeared in
  order on the monitor, 4.000 ms each; with hold_last off the setpoint returned to the
  register, with hold_last on the last value stayed until disable.
- A full 8192-sample table played in the programmed time.
- An external rising edge on E1 pin 5 started an armed table.

Not tested on hardware: the falling-edge trigger, the delay from the trigger edge to
the first sample and timing below 20 us (no scope on the output yet), and a shaped
table started by an external edge (the external-edge test used a flat table).
