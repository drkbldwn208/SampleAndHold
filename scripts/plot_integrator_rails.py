#!/usr/bin/env python3
"""Small-Ki RTL simulation: integral state and the delayed DAC command."""
import csv
from pathlib import Path
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt

results = Path(__file__).resolve().parents[1] / 'build' / 'rail_sim'
with (results / 'integrator_rails.csv').open() as stream:
    rows = list(csv.DictReader(stream))
fig, axes = plt.subplots(3, 1, figsize=(10, 8), layout='constrained')
fig.set_layout_engine('constrained', rect=(0, 0.07, 1, 0.93))
for ax, ki in zip(axes, (1, -1, 11)):
    trace = [r for r in rows if int(r['ki_word']) == ki]
    time_ms = [float(r['time_s']) * 1000 for r in trace]
    integral = [float(r['integral_dac_counts']) for r in trace]
    dac = [int(r['dac_counts']) for r in trace]
    ax.plot(time_ms, integral, color='#2171b5', lw=2.8, label='Integral state / 2²³')
    ax.plot(time_ms, dac, color='#d95f0e', lw=1.2, ls='--', label='DAC command')
    for rail in (-8192, 8191):
        ax.axhline(rail, color='0.45', lw=0.8, ls=':')
    for phase, color, label in [('hold', '#cccccc', '3 ms hold'), ('ramp_down', '#fafafa', None)]:
        times = [float(r['time_s'])*1000 for r in trace if r['phase'] == phase]
        if times:
            ax.axvspan(min(times), max(times), color=color, alpha=0.6, label=label)
    ax.set_title(f'Ki register = {ki:+d}   |   Ki = {ki*125e6/2**23:+.3f} s⁻¹', loc='left')
    ax.set_ylabel('DAC counts')
    ax.set_xlabel('Time (ms)')
    ax.set_yticks([-8192, 0, 8191])
    ax.grid(alpha=0.2)
    ax.set_ylim(-9500, 9500)
    ax.spines[['top', 'right']].set_visible(False)
axes[0].legend(loc='lower left', fontsize=9, ncol=3)
fig.suptitle('Integrator reaches full scale even at the smallest nonzero Ki', fontsize=14)
fig.text(0.5, 0.01, 'Starts at zero; Kp = 0; constant |ADC error| = 16,383 counts. Error reverses after the hold.\n'
         'Full cycle-by-cycle state and delayed-DAC checks; no integrator state injection.', ha='center', fontsize=10)
fig.savefig(results / 'integrator_rails.png', dpi=170, bbox_inches='tight')
fig.savefig(results / 'integrator_rails.pdf', bbox_inches='tight')
print(results / 'integrator_rails.png')
