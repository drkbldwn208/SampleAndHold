`timescale 1ns/1ps
// Exercise the actual synchronizer and passthrough wrapper at 125 MHz.
module tb_trigger_control;
  reg clk = 0;
  always #4 clk = ~clk;
  reg rst_n = 0, pmod_in = 0, hold_invert = 0;
  wire sync_level, hold_en, sync_neg, sync_edge;
  wire signed [13:0] data_out;
  integer errors = 0, saved_dac;
  longint saved_i;

  pmod_sync_edge trigger_input(.*);
  sample_and_hold_wrapper dut (
    .clk(clk), .rst_n(rst_n), .data_in(14'sd100), .setpoint(14'sd0),
    .hold_en(hold_en), .integrator_reset(1'b0),
    .Kp(16'sd0), .Ki(16'sd32767), .dac_manual_setpoint(14'sd0),
        .dac_manual_setpoint_en(1'b0), .setpoint_ext(14'sd0), .setpoint_ext_en(1'b0),
        .setpoint_mon(), .data_out(data_out)
  );

  task tick;
    @(posedge clk); #1;
    if ($isunknown({sync_level, hold_en, data_out})) $fatal(1, "Unknown trigger/controller state");
    @(negedge clk);
  endtask

  task check(input bit condition, input string message);
    if (!condition) begin
      $display("FAIL: %s at %.3f ns", message, $realtime);
      errors = errors + 1;
    end
  endtask

  task check_frozen;
    saved_i = dut.sample_and_hold_inst.integrator;
    saved_dac = data_out;
    repeat (20) begin
      tick();
      check(data_out == saved_dac, "hold preserves preceding DAC command");
      check(dut.sample_and_hold_inst.integrator == saved_i, "hold freezes integrator");
    end
  endtask

  initial begin
    repeat (3) tick();
    check(sync_level == 0 && hold_en == 0, "reset clears readback; default polarity is high-active");
    rst_n = 1;
    repeat (40) tick();
    check(dut.sample_and_hold_inst.integrator > 0, "default low input runs servo");

    // Drive between clock edges. RTL simulation checks latency, not metastability.
    #1; pmod_in = 1;
    tick();
    check(sync_level == 0 && hold_en == 0, "raw pin cannot bypass first synchronizer stage");
    tick();
    check(sync_level == 1 && hold_en == 1 && sync_edge == 1, "high level arrives after two captures");
    check_frozen();

    #1; pmod_in = 0;
    tick();
    check(sync_level == 1 && hold_en == 1, "falling input is also synchronized");
    tick();
    check(sync_level == 0 && hold_en == 0, "default low releases hold");
    repeat (3) begin
      tick();
      check(dut.sample_and_hold_inst.integrator == saved_i, "release waits for valid sample");
    end
    tick();
    check(dut.sample_and_hold_inst.integrator > saved_i, "core resumes on fourth sampling edge");

    // Same-clock GPIO changes polarity without changing physical pin readback.
    hold_invert = 1; #1;
    check(sync_level == 0 && hold_en == 1, "inverted polarity holds on physical low");
    check_frozen();
    #1; pmod_in = 1;
    tick(); tick();
    check(sync_level == 1 && hold_en == 0, "inverted polarity runs on physical high");
    repeat (3) begin
      tick();
      check(dut.sample_and_hold_inst.integrator == saved_i, "inverted release waits for valid sample");
    end
    tick();
    check(dut.sample_and_hold_inst.integrator > saved_i, "inverted release resumes integration");

    hold_invert = 0; #1;
    check(sync_level == 1 && hold_en == 1, "switching polarity leaves pin readback unchanged");
    check_frozen();
    rst_n = 0;
    tick();
    check(data_out == 0 && dut.sample_and_hold_inst.integrator == 0,
          "controller reset overrides hold");
    check(sync_level == 0 && sync_neg == 1, "synchronizer reset clears physical readback");

    if (errors != 0) $fatal(1, "%0d trigger-control checks failed", errors);
    $display("PASS: TRIGGER both polarities, synchronized pin readback, latency, hold and release");
    $finish;
  end
endmodule
