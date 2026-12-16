# Windows port of scripts/test_sample_and_hold_rtl.sh (xsim, Vivado 2023.1 in C:\Xilinx; edit $bin for another install).
# -Root: this repository on a local disk; -Work: a local scratch folder.
#   powershell -ExecutionPolicy Bypass -File scripts\test_sample_and_hold_rtl_windows.ps1 -Root C:\tmp\SampleAndHold -Work C:\tmp\sim -Laser
# Expect PASS for setpoint_ext, sequencer, manual, gpio_mux, trigger, rtl (+ acquisition / laser with -Laser).
param([string]$Root, [string]$Work, [switch]$Laser)
$bin = "C:\Xilinx\Vivado\2023.1\bin"
New-Item -ItemType Directory -Force $Work | Out-Null
Set-Location $Work
$r = $Root -replace '\\', '/'
$srcs = @("src/sample_and_hold.sv", "tb/tb_sample_and_hold_rtl.sv", "tb/tb_sample_and_hold_laser.sv",
          "tb/tb_manual_control.sv", "tb/tb_setpoint_ext.sv", "src/setpoint_sequencer.v",
          "tb/tb_setpoint_sequencer.sv", "src/sample_and_hold_wrapper.v", "src/pmod_sync.v",
          "tb/tb_trigger_control.sv", "src/gpio_input_mux.v", "tb/tb_gpio_input_mux.sv") | ForEach-Object { "$r/$_" }
& "$bin\xvlog.bat" --sv @srcs > compile.log 2>&1
if ($LASTEXITCODE) { "COMPILE FAILED"; Get-Content compile.log | Select-Object -Last 30; exit 1 }
$tests = [ordered]@{ setpoint_ext = "tb_setpoint_ext"; sequencer = "tb_setpoint_sequencer"; manual = "tb_manual_control";
                     gpio_mux = "tb_gpio_input_mux"; trigger = "tb_trigger_control"; rtl = "tb_sample_and_hold_rtl" }
foreach ($k in $tests.Keys) {
    & "$bin\xelab.bat" $tests[$k] -s "${k}_tests" --timescale 1ns/1ps > "elaborate_$k.log" 2>&1
    if ($LASTEXITCODE) { "ELAB FAILED $k"; Get-Content "elaborate_$k.log" | Select-Object -Last 20; continue }
    & "$bin\xsim.bat" "${k}_tests" -runall > "$k.log" 2>&1
    "[$k] exit=$LASTEXITCODE"
    Select-String -Path "$k.log" -Pattern 'PASS:|FAIL:|Fatal:|Error' | ForEach-Object { "   " + $_.Line }
}
if ($Laser) {
    & "$bin\xelab.bat" tb_sample_and_hold_laser -s laser_tests --timescale 1ns/1ps > elaborate_laser.log 2>&1
    foreach ($bw in 100, 1000) {
        cmd /c "`"$bin\xsim.bat`" laser_tests -runall -testplusarg `"BW_HZ=$bw`" -testplusarg `"ACQUISITION_ONLY=1`" -testplusarg `"CSV=acquisition_$bw.csv`" > acquisition_$bw.log 2>&1"
        "[acquisition $bw] exit=$LASTEXITCODE"
        Select-String -Path "acquisition_$bw.log" -Pattern 'METRIC:|PASS:|FAIL:|Fatal:' | ForEach-Object { "   " + $_.Line }
    }
    foreach ($kp in 0, -328) {
        cmd /c "`"$bin\xsim.bat`" laser_tests -runall -testplusarg `"KP=$kp`" -testplusarg `"CSV=laser_kp_$kp.csv`" > laser_kp_$kp.log 2>&1"
        "[laser kp=$kp] exit=$LASTEXITCODE"
        Select-String -Path "laser_kp_$kp.log" -Pattern 'METRIC:|PASS:|FAIL:|Fatal:' | ForEach-Object { "   " + $_.Line }
    }
}
