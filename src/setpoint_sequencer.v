`timescale 1ns / 1ps
// Hardware setpoint playback for pulse shaping.
//
// When ctrl[0] = 1, a rising (or falling) edge of the selected synchronized E1 input, or a
// software trigger, plays last+1 samples from the BRAM table into the PI setpoint, one
// sample every `divider` clocks (8 ns at 125 MHz). While playing, and afterwards if
// hold_last = 1, `active` is high and the controller uses setpoint_out instead of the
// setpoint register. With ctrl[0] = 0 the block is idle and the servo is a plain
// sample-and-hold. A new trigger is accepted whenever playback is not running.
// The table data reaches setpoint_out two clocks after the index (BRAM read + output
// register); `active` is delayed by the same two clocks, so every sample, including the
// first and the last, overrides the setpoint for exactly `divider` clocks.
//
// ctrl bit map (AXI GPIO output, same clock):
//   [0]    enable
//   [1]    hold_last   1: keep the last sample until re-trigger / disable
//                      0: return to the register setpoint after the last sample
//   [2]    soft_trig   software trigger on 0 -> 1
//   [3]    fall_edge   1: trigger on the falling edge of the E1 input
//   [7:4]  trigger E1 index = physical pin - 3 (same numbering as the hold selector)
//   [20:8] last        number of samples - 1 (0 .. 8191)
// divider: clocks per sample (0 and 1 both mean one clock = 8 ns).
// status: [12:0] current index, [13] running, [14] done, [15] selected E1 level, [16] active.
// bram_addr is a byte address (32-bit words); bits 13:0 of each word are the setpoint counts.
module setpoint_sequencer #(
  parameter DATA_WIDTH = 14,
  parameter ADDR_WIDTH = 13            // 8192 samples; status packing assumes 13
)(
  input  wire clk,
  input  wire rst_n,
  input  wire [31:0] ctrl,
  input  wire [31:0] divider,
  input  wire [15:0] e1_sync,          // gpio_input_mux.sync_levels (already two-flop synchronized)
  output wire [31:0] status,
  output wire [31:0] bram_addr,
  input  wire [31:0] bram_dout,        // one clock after bram_addr
  output wire bram_en,
  output reg  signed [DATA_WIDTH-1:0] setpoint_out,
  output reg  active
);
  wire enable    = ctrl[0];
  wire hold_last = ctrl[1];
  wire soft_trig = ctrl[2];
  wire fall_edge = ctrl[3];
  wire [3:0] sel = ctrl[7:4];
  wire [ADDR_WIDTH-1:0] last = ctrl[8 +: ADDR_WIDTH];

  reg trig_d, soft_d, running, done;
  reg active_i, active_d;              // active_i leads the table data by two clocks
  reg enable_d, fall_d;
  reg [3:0] sel_d;
  // One clock after enable / pin / edge selection changes, trig_d holds the new level; do
  // not treat the change itself as an edge.
  wire cfg_stable = enable_d & (sel == sel_d) & (fall_edge == fall_d);
  reg [ADDR_WIDTH-1:0] idx;
  reg [31:0] cnt;
  wire level     = e1_sync[sel] ^ fall_edge;   // a rising edge of `level` triggers
  wire ext_edge  = level & ~trig_d;
  wire soft_edge = soft_trig & ~soft_d;
  wire start     = enable & cfg_stable & ~running & (ext_edge | soft_edge);
  wire [31:0] period = (divider < 32'd2) ? 32'd1 : divider;

  assign bram_addr = {{(30 - ADDR_WIDTH){1'b0}}, idx, 2'b00};
  assign bram_en   = 1'b1;
  assign status    = {15'b0, active, e1_sync[sel], done, running, idx};

  always @(posedge clk) begin
    if (!rst_n) begin
      trig_d <= 1'b0; soft_d <= 1'b0;
      enable_d <= 1'b0; fall_d <= 1'b0; sel_d <= 4'd0;
      running <= 1'b0; done <= 1'b0; active <= 1'b0; active_i <= 1'b0; active_d <= 1'b0;
      idx <= {ADDR_WIDTH{1'b0}}; cnt <= 32'd0;
      setpoint_out <= {DATA_WIDTH{1'b0}};
    end else begin
      trig_d <= level;
      soft_d <= soft_trig;
      enable_d <= enable; fall_d <= fall_edge; sel_d <= sel;
      active_d <= active_i; active <= active_d;   // same latency as the table data
      if (!enable) begin
        running <= 1'b0; done <= 1'b0;
        active <= 1'b0; active_i <= 1'b0; active_d <= 1'b0;   // disable aborts at once
        idx <= {ADDR_WIDTH{1'b0}}; cnt <= 32'd0;
      end else if (start) begin
        running <= 1'b1; done <= 1'b0; active_i <= 1'b1;
        idx <= {ADDR_WIDTH{1'b0}}; cnt <= 32'd1;
      end else if (running) begin
        if (cnt >= period) begin
          cnt <= 32'd1;
          if (idx == last) begin
            running <= 1'b0; done <= 1'b1;
            if (!hold_last) active_i <= 1'b0;
          end else begin
            idx <= idx + 1'b1;
          end
        end else begin
          cnt <= cnt + 32'd1;
        end
      end else if (!hold_last) begin
        active_i <= 1'b0;               // idle: clearing hold_last releases a held sample
      end
      // BRAM read latency is one clock; register the word belonging to the current index.
      setpoint_out <= bram_dout[DATA_WIDTH-1:0];
    end
  end
endmodule
