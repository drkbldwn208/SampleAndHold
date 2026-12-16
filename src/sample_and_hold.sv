module sample_and_hold #(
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
  // External setpoint override (setpoint sequencer): with setpoint_ext_en = 1 the error
  // uses setpoint_ext instead of the register setpoint. setpoint_mon shows the one in use.
  input wire signed [DATA_WIDTH-1:0] setpoint_ext,
  input wire setpoint_ext_en,
  output wire signed [DATA_WIDTH-1:0] setpoint_mon,
  output reg signed [DATA_WIDTH-1:0] data_out
);

  wire signed [DATA_WIDTH-1:0] setpoint_eff = setpoint_ext_en ? setpoint_ext : setpoint;
  assign setpoint_mon = setpoint_eff;

  reg signed [DATA_WIDTH-1:0] delay [DELAY_DEPTH-1:0];
  reg signed [DATA_WIDTH:0] error;
  reg signed [INTEGRATOR_WIDTH-1:0] integrator;
  reg signed [GAIN_WIDTH+DATA_WIDTH:0] proportional, proportional_d1, proportional_d2, proportional_d3;
  reg signed [GAIN_WIDTH+DATA_WIDTH:0] integral_step, integral_step_delayed;
  reg signed [DATA_WIDTH-1:0] integral_max, integral_min;
  reg signed [INTEGRATOR_WIDTH+GAIN_WIDTH:0] integral;
  reg signed [DATA_WIDTH-1:0] hold_value;
  reg signed [INTEGRATOR_WIDTH+GAIN_WIDTH:0] out;
  wire signed [GAIN_WIDTH+DATA_WIDTH:0] proportional_scaled = proportional_d3 >>> (GAIN_WIDTH-1);
  wire signed [INTEGRATOR_WIDTH+GAIN_WIDTH:0] integral_scaled = integral >>> 23;
  reg signed [2:0]error_valid;

  localparam signed [DATA_WIDTH-1:0] DAC_MAX = {1'b0, {(DATA_WIDTH-1){1'b1}}};
  localparam signed [DATA_WIDTH-1:0] DAC_MIN = {1'b1, {(DATA_WIDTH-1){1'b0}}};
  reg signed [INTEGRATOR_WIDTH:0] integrator_next, upper_limit, lower_limit;
  reg signed [DATA_WIDTH:0] proportional_now;

  always @(posedge clk) begin
    if (!rst_n) begin
      data_out <= 14'sb0;
      integrator <= 16'sb0;
      out <= 15'sb0;
      hold_value <= 14'sb0;
      error <= '0;
      proportional <= '0;
      proportional_d1 <= '0;
      proportional_d2 <= '0;
      proportional_d3 <= '0;
      integral <= '0;
      integral_step <= '0;
      integral_step_delayed <= '0;
      integral_max <= DAC_MAX;
      integral_min <= DAC_MIN;
      error_valid <= 3'b000;
      for (int i = 0; i < DELAY_DEPTH; i = i + 1) begin
        delay[i] <= 14'sb0;
      end
    end else begin
      if (hold_en) begin
        data_out <= hold_value;
        error_valid <= 3'b0;
      end else begin
        error_valid <= {error_valid[1:0], 1'b1};
        hold_value <= delay[DELAY_DEPTH-1];
        data_out <= delay[DELAY_DEPTH-1];
      end
      error <= data_in - setpoint_eff;
      // Integral update path - delay to allow for proper clamping and anti-windup. 5 clocks total. 
      integral_step <= Ki * error;
      integral_step_delayed <= integral_step;
      proportional_now = proportional >>> (GAIN_WIDTH-1);
      if (proportional_now > 0) begin
        integral_max <= $signed(DAC_MAX) - proportional_now;
      end else begin
        integral_max <= DAC_MAX;
      end
      if (proportional_now < 0) begin
        integral_min <= $signed(DAC_MIN) - proportional_now;
      end else begin
        integral_min <= DAC_MIN;
      end

      if (integrator_reset) begin
        integrator <= '0;
      end else if (!hold_en && error_valid[2] &&!dac_manual_setpoint_en) begin
        // Integral state is in DAC counts with 23 fractional bits.
        integrator_next = $signed(integrator) + $signed(integral_step_delayed);
        upper_limit = $signed(integral_max);
        upper_limit = upper_limit <<< 23;
        lower_limit = $signed(integral_min);
        lower_limit = lower_limit <<< 23;

        if ((integral_step_delayed > 0) && (integrator_next > upper_limit)) begin
          if (integrator < upper_limit) begin
            integrator <= upper_limit[INTEGRATOR_WIDTH-1:0];
          end
        end else if ((integral_step_delayed < 0) && (integrator_next < lower_limit)) begin
          if (integrator > lower_limit) begin
            integrator <= lower_limit[INTEGRATOR_WIDTH-1:0];
          end
        end else begin
          integrator <= integrator_next[INTEGRATOR_WIDTH-1:0];
        end
      end
      
      if (integrator_reset) integral <= '0;
      else integral <= integrator;
      // Proportional update path (3 delay registers to align with integral)
      if (!hold_en && error_valid[0]) begin
        proportional <= Kp * error;
      end
      proportional_d1 <= proportional;
      proportional_d2 <= proportional_d1;
      proportional_d3 <= proportional_d2;

      // Output calculation and clamping
      if (dac_manual_setpoint_en) begin
        out <= dac_manual_setpoint;
      end else begin 
      out <= proportional_scaled + integral_scaled;
      end
      if (out > DAC_MAX) begin
        delay[0] <= DAC_MAX;
      end else if (out < DAC_MIN) begin
        delay[0] <= DAC_MIN;
      end else begin
        delay[0] <= out;
      end

      for (int i = 1; i < DELAY_DEPTH; i = i + 1) begin
        delay[i] <= delay[i-1];
      end

    end
  end
endmodule
