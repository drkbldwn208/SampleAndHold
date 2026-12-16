`timescale 1ns/1ps
// setpoint_sequencer with a behavioural one-clock-latency BRAM: trigger edge selection,
// sample timing (divider), length, hold_last / return, software trigger, abort on disable.
module tb_setpoint_sequencer;
  reg clk = 0;
  always #4 clk = ~clk;
  reg rst_n = 0;
  reg [31:0] ctrl = 0, divider = 1;
  reg [15:0] e1_sync = 16'hFFFF;        // unconnected E1 inputs read HIGH on the board
  wire [31:0] status, bram_addr, bram_dout_w;
  wire bram_en, active;
  wire signed [13:0] setpoint_out;
  reg [31:0] mem [0:8191];
  reg [31:0] bram_dout = 0;
  assign bram_dout_w = bram_dout;
  always @(posedge clk) if (bram_en) bram_dout <= mem[bram_addr[14:2]];

  setpoint_sequencer dut(.clk(clk), .rst_n(rst_n), .ctrl(ctrl), .divider(divider), .e1_sync(e1_sync),
                         .status(status), .bram_addr(bram_addr), .bram_dout(bram_dout_w), .bram_en(bram_en),
                         .setpoint_out(setpoint_out), .active(active));

  task check(input bit condition, input string message);
    if (!condition) $fatal(1, "%s at %.3f us", message, $realtime/1000.0);
  endtask

  task tick;
    @(posedge clk); #1;
    check(!$isunknown({status, bram_addr, active, setpoint_out}), "Unknown sequencer state");
    @(negedge clk);
  endtask

  function [31:0] make_ctrl(input bit en, input bit hold, input bit fall, input integer sel, input integer last);
    make_ctrl = {11'b0, last[12:0], sel[3:0], fall, 1'b0, hold, en};
  endfunction

  // Wait for sample 0, then check every following sample lasts `period` clocks and comes in order.
  task expect_playback(input integer last, input integer period);
    integer n, i;
    n = 0;
    while (setpoint_out !== mem[0][13:0] || !active) begin
      tick(); n = n + 1;
      check(n < 10, "Sample 0 did not appear within 10 clocks of the trigger");
    end
    for (i = 1; i <= last; i = i + 1) begin
      n = 0;
      while (setpoint_out == mem[i-1][13:0]) begin
        tick(); n = n + 1;
        check(n <= period + 1, "Sample lasted longer than the divider period");
        check(active, "active dropped during playback");
      end
      check(n == period, "Sample duration must equal the divider period");
      check(setpoint_out == mem[i][13:0], "Samples must play in table order");
    end
  endtask

  integer k;
  initial begin
    for (k = 0; k < 8192; k = k + 1) mem[k] = (k * 37 - 4000) & 32'h3FFF;   // distinct 14-bit patterns
    mem[0] = 14'd1234; mem[1] = 14'd2345; mem[2] = -14'sd3456 & 14'h3FFF; mem[3] = 14'd8191;
    repeat (3) tick();
    rst_n = 1;
    repeat (3) tick();

    // Disabled: edges on any pin do nothing.
    e1_sync[2] = 0; repeat (3) tick(); e1_sync[2] = 1; repeat (10) tick();
    check(!active && status[13] == 0, "Disabled sequencer must ignore triggers");

    // Enabled with the pin already HIGH: no spurious trigger.
    ctrl = make_ctrl(1, 0, 0, 2, 3); divider = 4;
    repeat (10) tick();
    check(!active, "Enabling with a static HIGH input must not trigger");

    // Rising edge on E1 index 2 (physical pin 5): 4 samples x 4 clocks, then back to the register.
    e1_sync[2] = 0; repeat (3) tick();
    e1_sync[2] = 1;
    expect_playback(3, 4);
    repeat (4 + 3) tick();
    check(!active && status[14] && !status[13], "Without hold_last, active must drop after the last sample (done set)");

    // hold_last: output stays on the last sample; re-trigger restarts from 0.
    ctrl = make_ctrl(1, 1, 0, 2, 3); divider = 1;
    e1_sync[2] = 0; repeat (3) tick(); e1_sync[2] = 1;
    expect_playback(3, 1);
    repeat (20) tick();
    check(active && setpoint_out == mem[3][13:0] && status[14], "hold_last must keep the last sample and stay active");
    e1_sync[2] = 0; repeat (3) tick(); e1_sync[2] = 1;
    expect_playback(3, 1);

    // Falling edge on another pin (index 7 = physical pin 10), long table, divider 3.
    ctrl = make_ctrl(1, 0, 1, 7, 40); divider = 3;
    repeat (5) tick();
    check(!active, "Switching trigger pin/edge must not trigger by itself");
    e1_sync[7] = 0;                                  // falling edge
    expect_playback(40, 3);

    // Re-selecting a pin whose level is already HIGH (while enabled) must not trigger,
    // even though the previously selected pin/edge combination read LOW.
    e1_sync[7] = 1; repeat (5) tick();
    ctrl = make_ctrl(1, 0, 0, 2, 5); divider = 2;
    repeat (10) tick();
    check(!active && !status[13], "Reconfiguring the trigger while enabled must not trigger");

    // Enabling in the same write as the pin selection, pin HIGH: no trigger either.
    ctrl = 0; repeat (3) tick();
    ctrl = make_ctrl(1, 0, 0, 7, 5);
    repeat (10) tick();
    check(!active && !status[13], "Enable + select in one write with a HIGH pin must not trigger");
    ctrl = make_ctrl(1, 0, 0, 2, 5);
    repeat (3) tick();

    // Software trigger.
    ctrl[2] = 1; tick(); ctrl[2] = 0;
    expect_playback(5, 2);

    // Disable mid-playback aborts immediately.
    ctrl = make_ctrl(1, 0, 0, 2, 8191); divider = 100;
    ctrl[2] = 1; tick(); ctrl[2] = 0;
    repeat (50) tick();
    check(active && status[13], "Long playback must be running");
    ctrl = 0;
    repeat (3) tick();
    check(!active && !status[13] && status[12:0] == 0, "Disabling must abort playback and clear the index");

    $display("PASS: SEQUENCER edge select/polarity, divider timing, order, hold_last, re-trigger, soft trigger, abort");
    $finish;
  end
endmodule
