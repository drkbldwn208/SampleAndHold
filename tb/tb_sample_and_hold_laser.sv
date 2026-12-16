`timescale 1ns/1ps
// Model: 100 kHz first-order inner VVA loop, ideal downstream RF gate,
// photodiode after RF gate but before shutter. Shutter opens during first blank.
// Command and measurement are ADC/DAC counts, not calibrated volts or watts.
module tb_sample_and_hold_laser;
  localparam real PI = 3.141592653589793;
  localparam real DT_S = 8.0e-9;
  localparam real INNER_BW_HZ = 100000.0;
  localparam real PLANT_GAIN = 4.0; // ADC counts per DAC count; positive slope
  localparam real ALPHA = 1.0 - $exp(-2.0 * PI * INNER_BW_HZ * DT_S);
  localparam integer BLANK_CYCLES = 375000; // 3 ms
  localparam integer PULSE_CYCLES = 1250;   // 10 us
  localparam integer SETPOINT_COUNTS = 600;
  localparam real PULSE_TOLERANCE = 0.02; // Assumption: +/-2% optical amplitude

  reg clk = 0;
  always #4 clk = ~clk;
  reg rst_n = 0, hold_en = 0, integrator_reset = 0;
  reg signed [13:0] data_in = 0, setpoint = SETPOINT_COUNTS;
  // Target integral coefficient G*|ki|/(2*pi) = 10 kHz; same ~-0.01 P gain.
  localparam real SAMPLE_RATE_HZ = 1.0 / DT_S;
  integer target_bw_hz = 10000, ki_word, settle_cycles, acquisition_only = 0;
  reg signed [15:0] Kp = 0, Ki = 0;
  wire signed [13:0] data_out;
  sample_and_hold dut(.dac_manual_setpoint(14'sd0), .dac_manual_setpoint_en(1'b0),
                      .setpoint_ext(14'sd0), .setpoint_ext_en(1'b0), .setpoint_mon(), .*);

  real vva_power_counts = 0.0;
  real monitor_power_counts = 0.0;
  real chamber_power_counts = 0.0;
  real gain_factor = 1.0;
  real shutter_fraction = 0.0;
  real target_power_counts, max_pulse_error, pulse_error, first_pulse_power;
  real gain_start, gain_target, crossing_time_s, estimated_bw_hz;
  integer errors = 0, tick_count = 0, csv, kp_setting = 0;
  integer held_dac, peak_command_change, command_change;
  longint held_integrator;
  bit rf_on = 1;
  string phase = "reset", csv_name;
  string previous_logged_phase = "";

  function real abs_real(input real x);
    return x < 0.0 ? -x : x;
  endfunction

  task check(input bit condition, input string message);
    if (!condition) begin
      $display("FAIL: %s at %.3f us", message, $realtime / 1000.0);
      errors = errors + 1;
    end
  endtask

  task tick;
    // Inputs are presented before the capture edge; hold_en is already synced.
    monitor_power_counts = rf_on ? gain_factor * vva_power_counts : 0.0;
    if (monitor_power_counts < 0.0) monitor_power_counts = 0.0;
    data_in = monitor_power_counts >= 8191.0 ? 8191 : $rtoi(monitor_power_counts + 0.5);
    // Record exact RF/hold edges before the next FPGA update. Analog and DAC
    // values here are the state already present at that boundary.
    if (phase != previous_logged_phase) begin
      $fdisplay(csv, "%.3f,%s,%0d,%0d,%.6f,%0d,%.6f,%.6f,%0d,%0d,%.6f",
          $realtime/1000.0, phase, hold_en, rf_on, shutter_fraction,
          $signed(data_out), monitor_power_counts, shutter_fraction*monitor_power_counts,
          $signed(setpoint), $signed(dut.integrator), gain_factor);
      previous_logged_phase = phase;
    end
    @(posedge clk); #1;
    if ($isunknown({data_out, dut.integrator})) $fatal(1, "Unknown controller state");
    @(negedge clk);
    // Exact zero-order-hold update for a single-pole inner loop.
    target_power_counts = PLANT_GAIN * $itor($signed(data_out));
    if (target_power_counts < 0.0) target_power_counts = 0.0;
    vva_power_counts = vva_power_counts + ALPHA * (target_power_counts - vva_power_counts);
    monitor_power_counts = rf_on ? gain_factor * vva_power_counts : 0.0;
    chamber_power_counts = shutter_fraction * monitor_power_counts;
    tick_count = tick_count + 1;
    if ((tick_count % 1250 == 0) || (phase == "pulse"))
      $fdisplay(csv, "%.3f,%s,%0d,%0d,%.6f,%0d,%.6f,%.6f,%0d,%0d,%.6f",
          $realtime/1000.0, phase, hold_en, rf_on, shutter_fraction,
          $signed(data_out), monitor_power_counts, chamber_power_counts,
          $signed(setpoint), $signed(dut.integrator), gain_factor);
  endtask

  initial begin
    if ($value$plusargs("KP=%d", kp_setting)) begin end
    if ($value$plusargs("BW_HZ=%d", target_bw_hz)) begin end
    if ($value$plusargs("ACQUISITION_ONLY=%d", acquisition_only)) begin end
    ki_word = -$rtoi(2.0*PI*target_bw_hz/PLANT_GAIN * (2.0**23)/SAMPLE_RATE_HZ + 0.5);
    if (ki_word < -32768 || ki_word > 32767) $fatal(1, "Target Ki exceeds signed 16-bit range");
    Ki = ki_word;
    settle_cycles = $rtoi(12.0/(2.0*PI*target_bw_hz*DT_S));
    if (settle_cycles < 250000) settle_cycles = 250000;
    Kp = kp_setting;
    if (!$value$plusargs("CSV=%s", csv_name)) csv_name = "laser.csv";
    csv = $fopen(csv_name, "w");
    if (csv == 0) $fatal(1, "Cannot create %s", csv_name);
    $fdisplay(csv, "time_us,phase,hold_en,rf_on,shutter_fraction,dac_counts,monitor_counts,chamber_counts,setpoint_counts,integrator_counts,gain_factor");
    repeat (3) tick();
    rst_n = 1; phase = "settle";
    crossing_time_s = 0.0;
    for (integer n = 0; n < settle_cycles; n = n + 1) begin
      tick();
      if (crossing_time_s == 0.0 && monitor_power_counts >= SETPOINT_COUNTS * (1.0 - $exp(-1.0)))
        crossing_time_s = (n + 1) * DT_S;
    end
    check(crossing_time_s > 0.0, "closed loop reaches 63% of setpoint");
    estimated_bw_hz = crossing_time_s > 0.0 ? 1.0/(2.0*PI*crossing_time_s) : 0.0;
    $display("METRIC: Ki=%0d ki_per_s=%.3f", ki_word, ki_word*SAMPLE_RATE_HZ/(2.0**23));
    $display("METRIC: Kp=%0d estimated outer bandwidth=%.1f Hz, settled power=%.3f counts, DAC=%0d",
        kp_setting, estimated_bw_hz, monitor_power_counts, $signed(data_out));
    check(estimated_bw_hz > 0.8*target_bw_hz && estimated_bw_hz < 1.2*target_bw_hz, "outer-loop response is within 20% of target");
    check(abs_real(monitor_power_counts - SETPOINT_COUNTS) < 0.01*SETPOINT_COUNTS, "settles within 1% before shutter sequence");

    if (acquisition_only) begin
      $fclose(csv);
      if (errors != 0) $fatal(1, "%0d acquisition checks failed", errors);
      $display("PASS: ACQUISITION target=%0d Hz Ki=%0d", target_bw_hz, ki_word);
      $finish;
    end

    for (integer pulse = 0; pulse < 3; pulse = pulse + 1) begin
      held_dac = data_out;
      held_integrator = dut.integrator;
      gain_start = gain_factor;
      case (pulse)
        0: gain_target = 1.005;
        1: gain_target = 0.995;
        2: gain_target = 1.000;
      endcase
      phase = "blank"; hold_en = 1; rf_on = 0;
      for (integer n = 0; n < BLANK_CYCLES; n = n + 1) begin
        gain_factor = gain_start + (gain_target-gain_start) * (n+1.0)/BLANK_CYCLES;
        if (pulse == 0) shutter_fraction = (n+1.0)/BLANK_CYCLES;
        tick();
        if (data_out != held_dac || dut.integrator != held_integrator)
          $fatal(1, "DAC or integrator changed during 3 ms optical blank");
        if (chamber_power_counts != 0.0) $fatal(1, "Light leaked through closed ideal RF gate");
      end
      check(shutter_fraction == 1.0, "shutter fully open before RF pulse");
      phase = "pulse"; hold_en = 0; rf_on = 1;
      max_pulse_error = 0.0; peak_command_change = 0; first_pulse_power = 0.0;
      for (integer n = 0; n < PULSE_CYCLES; n = n + 1) begin
        tick();
        if (n == 0) first_pulse_power = monitor_power_counts;
        pulse_error = abs_real(chamber_power_counts - SETPOINT_COUNTS) / SETPOINT_COUNTS;
        if (pulse_error > max_pulse_error) max_pulse_error = pulse_error;
        command_change = $signed(data_out) - held_dac;
        if (command_change < 0) command_change = -command_change;
        if (command_change > peak_command_change) peak_command_change = command_change;
      end
      $display("METRIC: Kp=%0d pulse=%0d first_power=%.3f counts peak_error=%.3f%% peak_DAC_change=%0d counts integrator_change=%0d",
          kp_setting, pulse+1, first_pulse_power, 100.0*max_pulse_error,
          peak_command_change, $signed(dut.integrator)-held_integrator);
      check(max_pulse_error <= PULSE_TOLERANCE, "10 us pulse stays within assumed +/-2% amplitude tolerance");
      check(peak_command_change <= 2, "servo command changes by at most two DAC counts during pulse");
      check(abs_real($itor($signed(dut.integrator)-held_integrator)) < 20000.0 * abs_real(ki_word),
          "no large hidden integrator accumulation across blank/release");
    end
    // RF off without hold: P+I reaches the DAC rail, then stops integrating.
    phase = "limit"; hold_en = 0; rf_on = 0; setpoint = 2000;
    for (integer n = 0; n < 125000; n = n + 1) begin
      tick();
      if (dut.integrator < (-64'sd8192 << 23) || dut.integrator > (64'sd8191 << 23))
        $fatal(1, "Integral contribution escaped DAC full scale");
    end
    check(dut.out == 8191 && data_out == 8191, "unreachable setpoint reaches positive DAC rail");
    held_integrator = dut.integrator;
    repeat (12500) tick(); // additional 100 us at the clamp
    check(dut.integrator == held_integrator, "no further accumulation while error persists at clamp");
    $display("METRIC: Kp=%0d unreachable_setpoint=2000 output_power=%.3f counts integrator=%0d",
        kp_setting, monitor_power_counts, $signed(dut.integrator));
    phase = "recover"; rf_on = 1; setpoint = SETPOINT_COUNTS;
    repeat (4) tick();
    check(dut.integrator < held_integrator, "integrator leaves clamp promptly on reversed error");
    repeat (250000) tick(); // 2 ms recovery
    check(abs_real(monitor_power_counts - SETPOINT_COUNTS) < 0.01*SETPOINT_COUNTS,
          "recovers to within 1% after unreachable setpoint");
    $display("METRIC: Kp=%0d recovered_power=%.3f counts integrator=%0d",
        kp_setting, monitor_power_counts, $signed(dut.integrator));
    $fclose(csv);
    if (errors != 0) $fatal(1, "%0d laser checks failed for Kp=%0d", errors, kp_setting);
    $display("PASS: LASER Kp=%0d: 10 kHz acquisition, three 3 ms blanks and 10 us pulses, small gain drift", kp_setting);
    $finish;
  end
endmodule
