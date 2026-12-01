`timescale 1ns / 1ps
// E1 wiring diagnostic and hold-source selection at the 125 MHz fabric clock.
// gpio_in[0..15] = physical E1 pins 3..18 (DIO0_P, DIO0_N, ..., DIO7_N).
module gpio_input_mux (
    input wire clk,
    input wire rst_n,
    input wire [15:0] gpio_in,
    input wire [3:0] select_pin,
    output wire selected_raw,
    (* ASYNC_REG = "TRUE" *) output reg [15:0] sync_levels
);
    (* ASYNC_REG = "TRUE" *) reg [15:0] meta;

    always @(posedge clk) begin
        if (!rst_n) begin
            meta <= 16'b0;
            sync_levels <= 16'b0;
        end else begin
            meta <= gpio_in;
            sync_levels <= meta;
        end
    end

    assign selected_raw = gpio_in[select_pin];
endmodule
