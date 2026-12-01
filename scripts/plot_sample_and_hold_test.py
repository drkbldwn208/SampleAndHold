#!/usr/bin/env python3
"""Scope-style RF/hold, photodiode, and DAC traces from the RTL laser test.

Photodiode and DAC units are counts: no voltage or optical-power calibration
has been supplied. The first RF rising edge is the common trigger (t = 0).
"""
import csv
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

root = Path(__file__).resolve().parents[1]
results = root / "build" / "rtl_sim"
colors = {0: "#1672b8", -328: "#d55e00"}
labels = {0: "Integral only", -328: "PI"}
traces = {}

for kp in (0, -328):
    with (results / f"laser_kp_{kp}.csv").open() as stream:
        rows = list(csv.DictReader(stream))
    first_pulse = next(row for row in rows if row["phase"] == "pulse")
    trigger_us = float(first_pulse["time_us"])
    # Keep the entire first shutter sequence and some off-time after the pulse.
    rows = [row for row in rows if -3120 <= float(row["time_us"]) - trigger_us <= 60]
    times, photo, dac, rf, hold = [], [], [], [], []
    for row in rows:
        time_us = float(row["time_us"]) - trigger_us
        rf_now = int(row["rf_on"])
        # The RF gate is ideal in this model. Preserve vertical optical edges
        # rather than joining sparse off-state samples with a sloping line.
        if rf and rf_now != rf[-1]:
            times.append(time_us)
            photo.append(photo[-1])
            dac.append(dac[-1])
            rf.append(rf[-1])
            hold.append(hold[-1])
        times.append(time_us)
        photo.append(float(row["monitor_counts"]))
        dac.append(int(row["dac_counts"]))
        rf.append(rf_now)
        hold.append(int(row["hold_en"]))
    traces[kp] = (times, photo, dac, rf, hold)

plt.rcParams.update({"font.size": 10, "axes.spines.top": False,
                     "axes.spines.right": False, "axes.grid": True,
                     "grid.alpha": 0.22, "lines.linewidth": 1.6})
fig, axes = plt.subplots(3, 2, figsize=(12.5, 8), sharex="col",
                         gridspec_kw={"height_ratios": [0.75, 1.3, 1.1]})
fig.suptitle("Scope view: 3 ms hold, then a 10 µs optical pulse", fontsize=16, y=0.98)
axes[0, 0].set_title("Shutter sequence", loc="left", fontsize=12)
axes[0, 1].set_title("Triggered on RF reopening", loc="left", fontsize=12)

for col, scale in enumerate((1000.0, 1.0)):
    t, _, _, rf, hold = traces[0]
    x = [v/scale for v in t]
    axes[0, col].step(x, rf, where="post", color="#333333", label="RF on")
    axes[0, col].step(x, hold, where="post", color="#8a3b99", linestyle="--", label="Hold")
    axes[0, col].set_ylim(-0.15, 1.35)
    axes[0, col].set_yticks([0, 1], ["Low", "High"])
    for kp in (0, -328):
        t, photo, dac, _, _ = traces[kp]
        x = [v/scale for v in t]
        axes[1, col].plot(x, photo, color=colors[kp], label=labels[kp])
        axes[2, col].step(x, dac, where="post", color=colors[kp], label=labels[kp])
    axes[1, col].axhline(600, color="#888888", linestyle=":", linewidth=1, label="Setpoint")
    axes[1, col].set_ylim(-20, 660)
    axes[2, col].set_ylim(145, 160)
    axes[2, col].set_yticks([145, 150, 155, 160])
    for ax in axes[:, col]:
        ax.axvline(0, color="#777777", linewidth=0.8, linestyle=":")
    axes[0, col].legend(loc="upper right", ncol=2, fontsize=9)

axes[0, 0].set_ylabel("Control inputs")
axes[1, 0].set_ylabel("Photodiode\n(ADC counts)")
axes[2, 0].set_ylabel("DAC command\n(counts)")
axes[1, 0].legend(loc="center", ncol=3, fontsize=9)
axes[0, 0].text(-1.5, 0.45, "3 ms blank / hold\nshutter opens", ha="center", va="center",
                 bbox={"facecolor": "white", "edgecolor": "none", "alpha": 0.9})
axes[0, 1].annotate("", xy=(0, 0.5), xytext=(10, 0.5),
                    arrowprops={"arrowstyle": "<->", "color": "#555555"})
axes[0, 1].text(5, 0.58, "10 µs", ha="center", va="bottom")
axes[2, 0].set_xlim(-3.12, 0.06)
axes[2, 0].set_xlabel("Time relative to RF reopening (ms)")
axes[2, 1].set_xlim(-0.5, 12)
axes[2, 1].set_xlabel("Time relative to RF reopening (µs)")
fig.text(0.5, 0.015, "Simulation, not a hardware measurement. Photodiode is before the shutter; pulse samples every 8 ns.\n"
         "Counts are shown because volts-per-count and optical-power calibration were not supplied.",
         ha="center", fontsize=9, color="#555555")
fig.tight_layout(rect=(0, 0.065, 1, 0.95))
fig.savefig(results / "laser_scope.png", dpi=170)

# A second scope acquisition with vertical magnification of the pulse plateau.
fig2, ax2 = plt.subplots(2, 1, figsize=(10, 6), sharex=True)
fig2.suptitle("Pulse-top zoom: optical power and DAC command", fontsize=15)
for kp in (0, -328):
    t, photo, dac, _, _ = traces[kp]
    ax2[0].plot(t, photo, color=colors[kp], label=labels[kp])
    ax2[1].step(t, dac, where="post", color=colors[kp])
ax2[0].axhline(600, color="#888888", linestyle=":", label="Setpoint")
ax2[0].set_ylim(590, 610)
ax2[0].set_ylabel("Photodiode (ADC counts)")
ax2[0].legend(loc="upper right", ncol=3)
ax2[1].set_ylim(145, 160)
ax2[1].set_ylabel("DAC command (counts)")
ax2[1].set_xlabel("Time after RF reopening (µs)")
ax2[1].set_xlim(0, 10)
fig2.text(0.5, 0.015, "First pulse, +0.5% modeled gain drift. Vertical zoom deliberately excludes the zero-light baseline.",
          ha="center", fontsize=9, color="#555555")
fig2.tight_layout(rect=(0, 0.04, 1, 0.95))
fig2.savefig(results / "laser_scope_zoom.png", dpi=170)
print(results / "laser_scope.png")
print(results / "laser_scope_zoom.png")
