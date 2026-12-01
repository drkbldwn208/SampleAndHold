# Sample-and-hold RTL tests

Run `make test` from the project root. The runner uses Vivado's
xvlog/xelab/xsim and writes logs and CSV traces to `build/rtl_sim/`.
A failed assertion or missing PASS marker returns nonzero, even if XSim
itself returns success after `$fatal`. Run
`python3 scripts/plot_sample_and_hold_test.py` for the scope-style figures.

## Scaling and directed tests

At 125 MHz, signed 16-bit gains have these scalings:

- `kp = Kp / 2**15`, ranging from -1 to +0.999969.
- `ki_per_s = Ki * 125e6 / 2**23`, in DAC counts/(ADC count second).
- Each Ki count changes the integral gain by 14.9012 per second.

Error is measurement minus setpoint. Negative gains close negative feedback
around the modeled positive-slope plant. The Verilog wrapper remains a direct
passthrough, and the shared-clock GPIO registers need no internal CDC.

The integral state now stores the DAC contribution with 23 fractional bits,
clamped to `-8192 * 2**23` through `8191 * 2**23`, independently of Ki.
Conditional integration stops outward updates when P+I reaches a DAC rail,
allows unwinding, and retains a partial final step to reach the rail exactly.
Changing Ki changes the integration rate, not the stored integral contribution.
Ki=0 freezes that contribution; use integrator reset to clear it.

The directed tests cover reset during hold, signed P gain, fixed-point I scaling,
wide P+I addition, both rails with either Ki sign, reversal recovery while still
saturated, and retention of the immediately preceding DAC command on hold.
Products and available DAC headroom are pipelined before the accumulator update.
Three P delay registers align it with the integral contribution. With
DELAY_DEPTH=8, both reach the DAC command after 14 clock intervals (112 ns),
excluding physical ADC/DAC interfaces. Hold still takes effect immediately.
Validity clears during hold; P accepts fresh error on the second release edge,
and I accepts the corresponding increment on the fourth. Tests check a combined
P/I impulse, nonzero P retention, and rejection of dark samples for short holds
of 1, 2, 4, 8, 16, and 32 clocks.

## Small-Ki full-scale test

```bash
bash scripts/test_integrator_rails.sh
python3 scripts/plot_integrator_rails.py
```

This separate long test writes logs, CSV, PNG and PDF plots to `build/rail_sim/`.
It starts from zero with Kp=0 and Ki=+1, -1, +11. A constant error of magnitude
16,383 ADC counts drives the output to +8191, persists for 1 ms, and is held
for 3 ms. Reversing the error drives the output to -8192, followed by another
1 ms dwell. No integrator state is injected. Every clock is checked against
an independent integer recurrence, including the delayed DAC value.

At |Ki|=1, the expected positive rail time is 33.552408 ms, including three
startup intervals. Reversal takes 67.108888 ms to reach the other rail.
Ki=11 takes 3.050248 ms and 6.100832 ms respectively. Smaller experimental
errors take proportionally longer: `dI/dt = Ki * 125e6 / 2**23 * error`.
These are open-loop saturation tests, not a model of the optical plant.

## Laser model

The inner VVA servo is a 100 kHz first-order plant with DC gain 4 ADC counts
per DAC count and exact zero-order-hold integration at an 8 ns timestep.
Negative optical power is clipped to zero. The RF switch is ideal; the monitor
photodiode is after the RF switch and before the shutter. Hold is already
synchronized to the FPGA clock. Analog conversion and synchronization latency
are excluded. ADC rounding and integer DAC commands are included.

For small Kp, `G*abs(ki_per_s)/(2*pi)` estimates the outer-loop bandwidth.
The test computes Ki from each requested bandwidth using the new divisor:
100 Hz -> -11, 1 kHz -> -105, 10 kHz -> -1054. Acquisition time is at least
12 nominal outer-loop time constants or 2 ms, whichever is longer. The measured
bandwidth uses the 63% step-response crossing; it is not a frequency sweep.

At 10 kHz, the test compares pure I with Kp=-328 (approximately -0.01).
Both use a 600-count setpoint, followed by three 3 ms RF-off/hold intervals,
each followed by a 10 us RF-on pulse. The shutter opens over the first blank.
Plant gain drifts to 1.005, 0.995, then 1.000 during the successive blanks.
The deterministic drift is an assumption, not a measured noise spectrum.

Acceptance checks retain the original limits: exact held command and integrator,
zero light during RF blanking, +/-2% pulse amplitude, at most two DAC counts
of pulse excursion, and under `20000 * abs(Ki)` fixed-point accumulator units
of change per pulse (the original tolerance converted to the new state units).
Acquisition must be within 20% of target bandwidth and settle within 1%.

The anti-windup stress test leaves RF off with hold disabled and a 2000-count
setpoint for 1 ms plus a 100 us dwell. It checks full-scale DAC saturation and
no further accumulation, then restores RF and the 600-count setpoint. The
integrator must begin unwinding on the fourth capture edge after reversed
error, and optical power must recover within 1% in 2 ms.

## Results

The original PI release-transient limits remain unchanged. Validity gating
now prevents dark samples from updating P or the integrator after release;
the P register retains its last valid value during hold.

All three acquisition targets reach the same 600-count setpoint.

| Target | Kp | Ki | Measured step-response estimate | Result |
|---|---:|---:|---:|---|
| 100 Hz | 0 | -11 | 104.5 Hz | Acquisition passes |
| 1 kHz | 0 | -105 | 990.3 Hz | Acquisition passes |
| 10 kHz | 0 | -1054 | 9887.9 Hz | Acquisition, pulses, and clamp recovery pass |
| 10 kHz | -328 | -1054 | 9887.9 Hz | Acquisition, pulses, and clamp recovery pass |

At 10 kHz, pure I has at most 1.163% optical pulse error and one DAC count of
excursion. PI has at most 1.163% optical error and two DAC counts of excursion.
Both freeze the DAC and integrator throughout all three blanks, reach the
+8191 DAC rail under sustained blocked-light error, and recover to
600 counts within 2 ms after RF resumes. All `make test` assertions pass.

## Trigger polarity and readback

`tb_trigger_control.sv` connects the actual `pmod_sync_edge` module to the
Verilog controller wrapper. It checks high-active hold (default), low-active
hold, physical-level readback independent of polarity, two-capture input
synchronization, and the core's next-edge response. It also verifies DAC and
integrator preservation while held and resumption after release. Input changes
are driven between clock edges; RTL simulation does not model metastability.

The trigger test passes, including the four-edge wait for valid integration
after release in both polarities.
The block design exposes polarity on `servo_trigger.channel1` and packs
physical level into readback bit 0 and effective hold into bit 1 of channel 2.


## E1 source selection

`tb_gpio_input_mux.sv` exercises every E1 digital input through the source mux,
existing trigger synchronizer, and controller wrapper. It checks the default
H16 selection, all 16 readback bits, both hold polarities, two-capture latency,
selection changes, and integrator/DAC hold and release. All checks pass.
The selector is at `servo_gpio.channel1`; channel 2 reports levels in bits 15:0
and the selected source index in bits 19:16.
