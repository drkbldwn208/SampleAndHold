`timescale 1ns/1ps
// Check every connector bit, readback, source selection, and unchanged hold latency.
module tb_gpio_input_mux;
    reg clk = 0;
    always #4 clk = ~clk;
    reg rst_n = 0;
    reg [15:0] gpio_in = 0;
    reg [3:0] select_pin = 2; // AXI GPIO's reset value: E1 pin 5 / H16
    reg hold_invert = 0;
    wire selected_raw;
    wire [15:0] sync_levels;
    wire sync_level, hold_en, sync_neg, sync_edge;
    wire signed [13:0] data_out;
    integer index, saved_dac;
    longint saved_i;

    gpio_input_mux mux(.*);
    pmod_sync_edge trigger_input(
        .clk(clk), .rst_n(rst_n), .pmod_in(selected_raw), .hold_invert(hold_invert),
        .sync_level(sync_level), .hold_en(hold_en), .sync_neg(sync_neg), .sync_edge(sync_edge)
    );
    sample_and_hold_wrapper controller(
        .clk(clk), .rst_n(rst_n), .data_in(14'sd100), .setpoint(14'sd0),
        .hold_en(hold_en), .integrator_reset(1'b0), .Kp(16'sd0),
        .Ki(16'sd32767), .dac_manual_setpoint(14'sd0),
        .dac_manual_setpoint_en(1'b0), .setpoint_ext(14'sd0), .setpoint_ext_en(1'b0),
        .setpoint_mon(), .data_out(data_out)
    );

    task tick;
        @(posedge clk); #1;
        if ($isunknown({sync_levels, sync_level, hold_en, data_out}))
            $fatal(1, "Unknown diagnostic/controller state");
        @(negedge clk);
    endtask

    initial begin
        repeat (3) tick();
        if (sync_levels !== 0 || sync_level !== 0) $fatal(1, "Reset did not clear inputs");
        rst_n = 1;
        gpio_in = 16'h0004;
        tick(); tick();
        if (!hold_en || sync_levels !== 16'h0004) $fatal(1, "Default H16 selection failed");
        gpio_in = 0;
        repeat (3) tick();

        for (index = 0; index < 16; index = index + 1) begin
            select_pin = index;
            gpio_in = 0;
            hold_invert = 0;
            repeat (30) tick();
            saved_i = controller.sample_and_hold_inst.integrator;
            tick();
            if (controller.sample_and_hold_inst.integrator <= saved_i)
                $fatal(1, "Low input did not run controller, bit %0d", index);
            #1; gpio_in = 16'h0001 << index;
            tick();
            if (hold_en || sync_levels !== 0) $fatal(1, "First CDC stage bypassed");
            tick();
            if (!hold_en || sync_levels !== (16'h0001 << index))
                $fatal(1, "Two-cycle latency or readback failed, bit %0d", index);
            // Next controller edge consumes the synchronized hold.
            tick();
            saved_i = controller.sample_and_hold_inst.integrator;
            saved_dac = data_out;
            // Other physical inputs may change without altering the selected hold.
            gpio_in = 16'hffff;
            repeat (12) begin
                tick();
                if (!hold_en || data_out != saved_dac ||
                    controller.sample_and_hold_inst.integrator != saved_i)
                    $fatal(1, "Unselected pins disturbed hold, bit %0d", index);
            end
            if (sync_levels !== 16'hffff) $fatal(1, "All-high readback failed");
            // Ground just this pin while every other pin stays high.
            #1; gpio_in = ~(16'h0001 << index);
            tick();
            if (!hold_en) $fatal(1, "Falling input bypassed synchronizer");
            tick();
            if (hold_en || sync_levels !== ~(16'h0001 << index))
                $fatal(1, "Selected low did not release hold, bit %0d", index);
            repeat (3) begin
                tick();
                if (controller.sample_and_hold_inst.integrator != saved_i)
                    $fatal(1, "Release integrated before fresh sample, bit %0d", index);
            end
            tick();
            if (controller.sample_and_hold_inst.integrator <= saved_i)
                $fatal(1, "Selected low did not resume integration");
            hold_invert = 1; #1;
            if (!hold_en || sync_level) $fatal(1, "Low-active polarity failed");
            tick();
            saved_i = controller.sample_and_hold_inst.integrator;
            repeat (5) tick();
            if (controller.sample_and_hold_inst.integrator != saved_i)
                $fatal(1, "Inverted hold did not freeze integrator");
            hold_invert = 0;
            gpio_in = 0;
            repeat (3) tick();
        end
        // Switch between opposite steady levels: source selection is synchronized too.
        select_pin = 0;
        gpio_in = 16'h8000;
        repeat (3) tick();
        select_pin = 15;
        tick();
        if (hold_en) $fatal(1, "Selection bypassed trigger synchronizer");
        tick();
        if (!hold_en) $fatal(1, "New selected high missing");
        select_pin = 0;
        tick(); tick();
        if (hold_en || sync_levels !== 16'h8000) $fatal(1, "Readback depends on selection");
        rst_n = 0;
        tick();
        if (sync_levels !== 0 || data_out !== 0) $fatal(1, "Reset failure");
        $display("PASS: GPIO_MUX all 16 inputs, both polarities, default H16, selection, two-cycle latency, controller hold/release");
        $finish;
    end
endmodule
