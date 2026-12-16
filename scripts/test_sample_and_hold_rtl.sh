#!/usr/bin/env bash
# Standalone controller and laser tests; no hardware build.
set -eo pipefail
project_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "${VIVADO_SETTINGS:-/home/levlabcukomen/tools/Vivado/2024.1/settings64.sh}"
mkdir -p "$project_root/build/rtl_sim"
cd "$project_root/build/rtl_sim"
xvlog --sv "$project_root/src/sample_and_hold.sv" \
    "$project_root/tb/tb_sample_and_hold_rtl.sv" \
    "$project_root/tb/tb_sample_and_hold_laser.sv" \
    "$project_root/tb/tb_manual_control.sv"     "$project_root/tb/tb_setpoint_ext.sv" \
    "$project_root/src/setpoint_sequencer.v" \
    "$project_root/tb/tb_setpoint_sequencer.sv" \
    "$project_root/src/sample_and_hold_wrapper.v" \
    "$project_root/src/pmod_sync.v" \
    "$project_root/tb/tb_trigger_control.sv" \
    "$project_root/src/gpio_input_mux.v" \
    "$project_root/tb/tb_gpio_input_mux.sv" > compile.log 2>&1
xelab tb_sample_and_hold_rtl -s rtl_tests --timescale 1ns/1ps > elaborate_rtl.log 2>&1
xelab tb_sample_and_hold_laser -s laser_tests --timescale 1ns/1ps > elaborate_laser.log 2>&1
xelab tb_trigger_control -s trigger_tests --timescale 1ns/1ps > elaborate_trigger.log 2>&1
xelab tb_gpio_input_mux -s gpio_mux_tests --timescale 1ns/1ps > elaborate_gpio_mux.log 2>&1
xelab tb_manual_control -s manual_tests --timescale 1ns/1ps > elaborate_manual.log 2>&1
xelab tb_setpoint_ext -s setpoint_ext_tests --timescale 1ns/1ps > elaborate_setpoint_ext.log 2>&1
xelab tb_setpoint_sequencer -s sequencer_tests --timescale 1ns/1ps > elaborate_sequencer.log 2>&1
status=0
xsim setpoint_ext_tests -runall > setpoint_ext.log 2>&1 || status=1
grep -E 'PASS:|FAIL:|Fatal:' setpoint_ext.log || true
grep -q '^PASS: SETPOINT_EXT' setpoint_ext.log || status=1
xsim sequencer_tests -runall > sequencer.log 2>&1 || status=1
grep -E 'PASS:|FAIL:|Fatal:' sequencer.log || true
grep -q '^PASS: SEQUENCER' sequencer.log || status=1
xsim manual_tests -runall > manual.log 2>&1 || status=1
grep -E 'PASS:|FAIL:|Fatal:' manual.log || true
grep -q '^PASS: MANUAL' manual.log || status=1
xsim gpio_mux_tests -runall > gpio_mux.log 2>&1 || status=1
grep -E 'PASS:|FAIL:|Fatal:' gpio_mux.log || true
grep -q '^PASS: GPIO_MUX' gpio_mux.log || status=1
xsim trigger_tests -runall > trigger.log 2>&1 || status=1
grep -E 'PASS:|FAIL:|Fatal:' trigger.log || true
grep -q '^PASS: TRIGGER' trigger.log || status=1
xsim rtl_tests -runall > rtl.log 2>&1 || status=1
grep -E 'PASS:|FAIL:|Fatal:' rtl.log || true
grep -q '^PASS: RTL' rtl.log || status=1
# Verify useful low-gain resolution as well as the full 10 kHz pulse scenario.
for bandwidth_hz in 100 1000; do
    xsim laser_tests -runall -testplusarg "BW_HZ=$bandwidth_hz" \
        -testplusarg "ACQUISITION_ONLY=1" -testplusarg "CSV=acquisition_${bandwidth_hz}.csv" \
        > "acquisition_${bandwidth_hz}.log" 2>&1 || status=1
    grep -E 'METRIC:|PASS:|FAIL:|Fatal:' "acquisition_${bandwidth_hz}.log" || true
    grep -q '^PASS: ACQUISITION' "acquisition_${bandwidth_hz}.log" || status=1
done
# Pure I is a valid ~10 kHz servo. Also test a small proportional term to expose
# any delayed dark-sample transient at release; do not conceal a failed case.
for kp in 0 -328; do
    xsim laser_tests -runall -testplusarg "KP=$kp" -testplusarg "CSV=laser_kp_${kp}.csv" \
        > "laser_kp_${kp}.log" 2>&1 || status=1
    grep -E 'METRIC:|PASS:|FAIL:|Fatal:' "laser_kp_${kp}.log" || true
    grep -q '^PASS: LASER' "laser_kp_${kp}.log" || status=1
done
printf 'Simulation logs and CSV traces: %s/build/rtl_sim\n' "$project_root"
exit "$status"
