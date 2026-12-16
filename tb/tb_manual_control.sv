`timescale 1ns/1ps
module tb_manual_control;
  localparam integer DELAY_DEPTH = 8;
  reg clk = 0;
  always #4 clk = ~clk;
  reg rst_n = 0, hold_en = 0, integrator_reset = 0;
  reg dac_manual_setpoint_en = 0;
  reg signed [13:0] data_in = 0, setpoint = 0, dac_manual_setpoint = 0;
  reg signed [15:0] Kp = 0, Ki = 0;
  wire signed [13:0] data_out;
  wire signed [36:0] integral_state = dut.sample_and_hold_inst.integrator;
  sample_and_hold_wrapper dut(.setpoint_ext(14'sd0), .setpoint_ext_en(1'b0), .setpoint_mon(), .*);
  longint saved_i;
  integer saved_dac, expected_dac;

  task check(input bit condition, input string message);
    if (!condition) $fatal(1, "%s at %.3f us", message, $realtime/1000.0);
  endtask

  task tick;
    @(posedge clk); #1;
    check(!$isunknown({data_out, integral_state}), "Unknown controller state");
    @(negedge clk);
  endtask

  task reset_dut;
    rst_n = 0; hold_en = 0; integrator_reset = 0;
    dac_manual_setpoint_en = 0; dac_manual_setpoint = 0;
    data_in = 0; setpoint = 0; Kp = 0; Ki = 0;
    repeat (3) tick();
    rst_n = 1;
  endtask

  task set_manual(input integer counts);
    saved_dac = data_out;
    dac_manual_setpoint = counts;
    // Manual selection enters at out, then clipping, DELAY_DEPTH, data_out.
    for (integer n = 0; n < DELAY_DEPTH + 4; n = n + 1) begin
      tick();
      expected_dac = n < DELAY_DEPTH + 1 ? saved_dac : counts;
      check(data_out == expected_dac, "Signed manual value or output latency mismatch");
    end
  endtask

  initial begin
    reset_dut();
    dac_manual_setpoint_en = 1;
    set_manual(-8192);
    set_manual(-1234);
    set_manual(-1);
    set_manual(0);
    set_manual(1);
    set_manual(1234);
    set_manual(8191);

    reset_dut();
    Kp = 16384; data_in = 1000;
    repeat (32) tick();
    dac_manual_setpoint = -8192;
    repeat (32) tick();
    check(data_out == 500, "Disabled manual input must not affect PI output");
    dac_manual_setpoint_en = 1;
    set_manual(-1234);
    dac_manual_setpoint_en = 0;
    for (integer n = 0; n < DELAY_DEPTH + 4; n = n + 1) begin
      tick();
      expected_dac = n < DELAY_DEPTH + 1 ? -1234 : 500;
      check(data_out == expected_dac, "Return-to-PI selection or latency mismatch");
    end

    // Manual mode must preserve a nonzero integral despite sustained error.
    Ki = 8192;
    repeat (60) tick();
    saved_i = integral_state;
    check(saved_i > 0, "Nonzero integral established before manual mode");
    dac_manual_setpoint_en = 1; dac_manual_setpoint = 1234; Ki = 32767;
    for (integer n = 0; n < 3000; n = n + 1) begin
      data_in = n < 1500 ? 8191 : -8192;
      tick();
      check(integral_state == saved_i, "Manual mode must freeze integrator for either error sign");
      if (n >= DELAY_DEPTH + 1)
        check(data_out == 1234, "Manual output must override changing PI command");
    end

    // Clear pending increments before checking the stored-state handover.
    Ki = 0; data_in = 1000;
    repeat (32) tick();
    dac_manual_setpoint_en = 0;
    repeat (32) tick();
    check(integral_state == saved_i, "Return to PI preserves stored integral with Ki=0");
    check(data_out == 500 + (saved_i >>> 23), "PI resumes with stored I plus current P");

    dac_manual_setpoint_en = 1;
    set_manual(-1234);
    integrator_reset = 1;
    repeat (20) begin
      tick();
      check(integral_state == 0 && data_out == -1234,
            "Integrator clear must work in manual mode without changing manual output");
    end
    integrator_reset = 0;

    hold_en = 1; dac_manual_setpoint = 2000;
    repeat (20) begin
      tick();
      check(data_out == -1234, "Hold overrides manual value changes");
    end
    dac_manual_setpoint_en = 0;
    repeat (20) begin
      tick();
      check(data_out == -1234, "Hold overrides manual-to-PI mode changes");
    end
    dac_manual_setpoint_en = 1;
    repeat (20) tick();
    hold_en = 0;
    tick();
    check(data_out == 2000, "Hold release takes queued manual value");

    rst_n = 0; hold_en = 1;
    tick();
    check(data_out == 0 && integral_state == 0, "Reset overrides hold and manual mode");
    rst_n = 1; hold_en = 0;
    repeat (20) tick();
    check(data_out == 2000, "Manual command resumes after reset");
    $display("PASS: MANUAL signed limits, exact latency, selection, frozen I, hold/reset priority, return to PI");
    $finish;
  end
endmodule
