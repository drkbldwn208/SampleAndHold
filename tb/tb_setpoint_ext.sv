`timescale 1ns/1ps
// External setpoint override (driven by setpoint_sequencer in the block design): the PI
// error must use setpoint_ext when setpoint_ext_en = 1 and the register setpoint otherwise; setpoint_mon follows the
// selection; manual output and hold are unaffected by the selection.
module tb_setpoint_ext;
  localparam integer DELAY_DEPTH = 8;
  reg clk = 0;
  always #4 clk = ~clk;
  reg rst_n = 0, hold_en = 0, integrator_reset = 0;
  reg dac_manual_setpoint_en = 0, setpoint_ext_en = 0;
  reg signed [13:0] data_in = 0, setpoint = 0, dac_manual_setpoint = 0, setpoint_ext = 0;
  reg signed [15:0] Kp = 0, Ki = 0;
  wire signed [13:0] data_out, setpoint_mon;
  wire signed [36:0] integral_state = dut.sample_and_hold_inst.integrator;
  sample_and_hold_wrapper dut(.*);

  task check(input bit condition, input string message);
    if (!condition) $fatal(1, "%s at %.3f us", message, $realtime/1000.0);
  endtask

  task tick;
    @(posedge clk); #1;
    check(!$isunknown({data_out, setpoint_mon, integral_state}), "Unknown controller state");
    @(negedge clk);
  endtask

  task settle;   // error -> P path (4) -> out -> clip -> DELAY_DEPTH -> data_out
    repeat (DELAY_DEPTH + 8) tick();
  endtask

  initial begin
    repeat (3) tick();
    rst_n = 1;

    // Pure P, Kp = 0.5: out = 0.5 * (data_in - setpoint_eff)
    Kp = 16384; data_in = 1000; setpoint = 0; setpoint_ext = 200;
    settle();
    check(setpoint_mon == 0, "setpoint_mon must show the register setpoint when src = 0");
    check(data_out == 500, "src = 0 must use the register setpoint (error 1000)");

    setpoint_ext_en = 1;
    #1 check(setpoint_mon == 200, "setpoint_mon must switch to ext combinationally");
    settle();
    check(data_out == 400, "src = 1 must use ext as setpoint (error 800)");

    setpoint_ext = -600;              // ext changes continuously; the loop must follow it
    settle();
    check(data_out == 800, "Changing ext must change the error (error 1600)");

    setpoint = 1000;                  // register setpoint is ignored while src = 1
    settle();
    check(data_out == 800, "Register setpoint must be ignored while src = 1");

    setpoint_ext_en = 0;
    settle();
    check(setpoint_mon == 1000 && data_out == 0, "Back to the register setpoint (error 0)");

    // Integrator uses the selected setpoint too: with ext = data_in the error is 0 and I must not move
    Kp = 0; Ki = 32767; setpoint_ext_en = 1; setpoint_ext = 1000; data_in = 1000;
    integrator_reset = 1; repeat (4) tick(); integrator_reset = 0;
    repeat (200) tick();
    check(integral_state == 0, "Zero error through ext setpoint must leave the integrator at 0");
    setpoint_ext = 0;                 // error = +1000 -> integrator grows for Ki > 0
    repeat (200) tick();
    check(integral_state > 0, "Nonzero error through ext setpoint must drive the integrator");

    // Manual output and hold are independent of the setpoint source
    dac_manual_setpoint_en = 1; dac_manual_setpoint = -1234;
    settle();
    check(data_out == -1234, "Manual output must work with src = 1");
    hold_en = 1; setpoint_ext_en = 0; setpoint_ext = 3000;
    repeat (20) tick();
    check(data_out == -1234, "Hold must freeze the output regardless of setpoint source changes");

    $display("PASS: SETPOINT_EXT register/ext selection, monitor, integrator, manual and hold independence");
    $finish;
  end
endmodule
