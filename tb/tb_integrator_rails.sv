`timescale 1ns/1ps
module tb_integrator_rails;
  localparam longint I_MAX = 64'sd8191 << 23;
  localparam longint I_MIN = -64'sd8192 << 23;
  reg clk = 0;
  always #4 clk = ~clk;
  reg rst_n = 0, hold_en = 0, integrator_reset = 0;
  reg signed [13:0] data_in = 0, setpoint = 0;
  reg signed [15:0] Kp = 0, Ki = 0;
  wire signed [13:0] data_out;
  sample_and_hold dut(.dac_manual_setpoint(14'sd0), .dac_manual_setpoint_en(1'b0),
                      .setpoint_ext(14'sd0), .setpoint_ext_en(1'b0), .setpoint_mon(), .*);
  longint expected_i = 0, step_1 = 0, step_2 = 0, expected_error = 0;
  longint dac_history[0:10];
  longint cycles_to_rail, cycle = 0, phase_cycle;
  integer csv, expected_dac, running_samples = 0;
  string phase;

  task tick;
    @(posedge clk);
    if (!rst_n) begin
      expected_i = 0; step_1 = 0; step_2 = 0; expected_error = 0;
      expected_dac = 0; running_samples = 0;
      for (integer j = 0; j < 11; j = j + 1) dac_history[j] = 0;
    end else begin
      expected_dac = dac_history[10];
      if (!hold_en && running_samples >= 3) begin
        expected_i = expected_i + step_2;
        if (expected_i > I_MAX) expected_i = I_MAX;
        if (expected_i < I_MIN) expected_i = I_MIN;
      end
      if (hold_en) running_samples = 0;
      else if (running_samples < 3) running_samples = running_samples + 1;
      step_2 = step_1;
      step_1 = Ki * expected_error;
      expected_error = $signed(data_in) - $signed(setpoint);
      for (integer j = 10; j > 0; j = j - 1) dac_history[j] = dac_history[j-1];
      dac_history[0] = expected_i >>> 23;
    end
    #1;
    if (dut.integrator !== expected_i[36:0])
      $fatal(1, "Ki=%0d phase=%s cycle=%0d I=%0d expected=%0d", Ki, phase, cycle, $signed(dut.integrator), expected_i);
    if (data_out != expected_dac)
      $fatal(1, "DAC latency/value mismatch: Ki=%0d cycle=%0d got=%0d expected=%0d", Ki, cycle, $signed(data_out), expected_dac);
    cycle = cycle + 1;
    phase_cycle = phase_cycle + 1;
    if ((cycle % 4096 == 0) || phase_cycle <= 20)
      $fdisplay(csv, "%0d,%.9f,%s,%0d,%0d,%0d,%.9f,%0d", Ki, cycle*8.0e-9, phase,
          expected_error, hold_en, $signed(dut.integrator),
          $signed(dut.integrator)/(2.0**23), $signed(data_out));
    @(negedge clk);
  endtask

  task run_gain(input integer ki_word);
    rst_n = 0; hold_en = 0; Ki = ki_word;
    phase = "reset"; cycle = 0; phase_cycle = 0;
    repeat (3) tick();
    rst_n = 1;
    data_in = ki_word > 0 ? 8191 : -8192;
    setpoint = ki_word > 0 ? -8192 : 8191;
    cycles_to_rail = (I_MAX + (ki_word > 0 ? ki_word : -ki_word)*64'sd16383 - 1) /
                    ((ki_word > 0 ? ki_word : -ki_word)*64'sd16383);
    phase = "ramp_up"; phase_cycle = 0;
    repeat (cycles_to_rail + 3) tick();
    if (dut.integrator != I_MAX) $fatal(1, "Small Ki did not reach positive full scale");
    $display("METRIC: Ki=%0d positive_rail_ms=%.6f expected_updates=%0d", Ki, phase_cycle*8.0e-6, cycles_to_rail);
    phase = "positive_rail"; phase_cycle = 0;
    repeat (125000) tick(); // 1 ms of persistent outward error
    if (data_out != 8191) $fatal(1, "Positive DAC rail not reached");
    phase = "hold"; phase_cycle = 0; hold_en = 1;
    repeat (375000) tick(); // 3 ms hold at the rail
    hold_en = 0;
    data_in = ki_word > 0 ? -8192 : 8191;
    setpoint = ki_word > 0 ? 8191 : -8192;
    cycles_to_rail = (I_MAX - I_MIN + (ki_word > 0 ? ki_word : -ki_word)*64'sd16383 - 1) /
                    ((ki_word > 0 ? ki_word : -ki_word)*64'sd16383);
    phase = "ramp_down"; phase_cycle = 0;
    repeat (4) tick();
    if (dut.integrator >= I_MAX) $fatal(1, "Reversed error did not unwind after four clocks");
    repeat (cycles_to_rail - 1) tick();
    if (dut.integrator != I_MIN) $fatal(1, "Small Ki did not reach negative full scale");
    $display("METRIC: Ki=%0d rail_to_rail_ms=%.6f expected_updates=%0d", Ki, phase_cycle*8.0e-6, cycles_to_rail);
    phase = "negative_rail"; phase_cycle = 0;
    repeat (125000) tick();
    if (data_out != -8192) $fatal(1, "Negative DAC rail not reached");
    $display("PASS: RAILS Ki=%0d from zero, exact cycle checks, both DAC rails, saturation, hold, reversal", Ki);
  endtask

  initial begin
    csv = $fopen("integrator_rails.csv", "w");
    if (csv == 0) $fatal(1, "Cannot write rail trace");
    $fdisplay(csv, "ki_word,time_s,phase,error_adc_counts,hold,integrator_q23,integral_dac_counts,dac_counts");
    run_gain(1);
    run_gain(-1);
    run_gain(11);
    $fclose(csv);
    $finish;
  end
endmodule
