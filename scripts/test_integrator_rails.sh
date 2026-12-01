#!/usr/bin/env bash
set -eo pipefail
project_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "${VIVADO_SETTINGS:-/home/levlabcukomen/tools/Vivado/2024.1/settings64.sh}"
mkdir -p "$project_root/build/rail_sim"
cd "$project_root/build/rail_sim"
xvlog --sv "$project_root/src/sample_and_hold.sv" "$project_root/tb/tb_integrator_rails.sv" > compile.log 2>&1
xelab tb_integrator_rails -s rail_tests --timescale 1ns/1ps > elaborate.log 2>&1
xsim rail_tests -runall > rails.log 2>&1
grep -E 'METRIC:|PASS:|FAIL:|Fatal:' rails.log || true
test "$(grep -c '^PASS: RAILS' rails.log)" -eq 3
