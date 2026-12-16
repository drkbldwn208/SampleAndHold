module sample_and_hold_wrapper #(
  parameter DELAY_DEPTH = 8,
  parameter DATA_WIDTH = 14,
  parameter GAIN_WIDTH = 16,
  parameter INTEGRATOR_WIDTH = DATA_WIDTH + 23
) (
  input wire clk,
  input wire rst_n,
  input wire signed [DATA_WIDTH-1:0] data_in,
  input wire hold_en,
  input wire integrator_reset,
  input wire signed [GAIN_WIDTH-1:0] Kp,
  input wire signed [GAIN_WIDTH-1:0] Ki,
  input wire signed [DATA_WIDTH-1:0] setpoint,
  input wire signed [DATA_WIDTH-1:0] dac_manual_setpoint,
  input wire dac_manual_setpoint_en,
  input wire signed [DATA_WIDTH-1:0] setpoint_ext,
  input wire setpoint_ext_en,
  output wire signed [DATA_WIDTH-1:0] setpoint_mon,
  output wire signed [DATA_WIDTH-1:0] data_out
);

  sample_and_hold #(
    .DELAY_DEPTH(DELAY_DEPTH),
    .DATA_WIDTH(DATA_WIDTH),
    .GAIN_WIDTH(GAIN_WIDTH),
    .INTEGRATOR_WIDTH(INTEGRATOR_WIDTH)
  ) sample_and_hold_inst (
    .clk(clk),
    .rst_n(rst_n),
    .data_in(data_in),
    .hold_en(hold_en),
    .integrator_reset(integrator_reset),
    .Kp(Kp),
    .Ki(Ki),
    .setpoint(setpoint),
    .dac_manual_setpoint(dac_manual_setpoint),
    .dac_manual_setpoint_en(dac_manual_setpoint_en),
    .setpoint_ext(setpoint_ext),
    .setpoint_ext_en(setpoint_ext_en),
    .setpoint_mon(setpoint_mon),
    .data_out(data_out)
  );

endmodule
