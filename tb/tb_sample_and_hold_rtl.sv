`timescale 1ns/1ps
module tb_sample_and_hold_rtl;
  localparam integer DELAY_DEPTH = 8;
  localparam longint I_MAX = 64'sd8191 << 23;
  localparam longint I_MIN = -64'sd8192 << 23;
  reg clk = 0;
  always #4 clk = ~clk; // 125 MHz, 8 ns/sample
  reg rst_n = 0, hold_en = 0, integrator_reset = 0;
  reg signed [13:0] data_in = 0, setpoint = 0;
  reg signed [15:0] Kp = 0, Ki = 0;
  wire signed [13:0] data_out;
  sample_and_hold dut(.dac_manual_setpoint(14'sd0), .dac_manual_setpoint_en(1'b0),
                      .setpoint_ext(14'sd0), .setpoint_ext_en(1'b0), .setpoint_mon(), .*);
  integer errors = 0;
  longint saved_i;
  integer saved_dac, expected_dac;

  task tick;
    @(posedge clk); #1;
    if (rst_n && $isunknown({data_out, dut.integrator, dut.error}))
      $fatal(1, "Unknown state after reset");
    @(negedge clk);
  endtask

  task check(input bit condition, input string message);
    if (!condition) begin
      $display("FAIL: %s at %.3f us", message, $realtime / 1000.0);
      errors = errors + 1;
    end
  endtask

  task reset_dut;
    rst_n = 0; hold_en = 0; data_in = 0; setpoint = 0; Kp = 0; Ki = 0;
    repeat (3) tick();
    check(data_out === 0 && dut.integrator === 0, "reset clears output and integrator");
    rst_n = 1;
  endtask

  initial begin
    // Software clear has priority over hold and cannot change the held DAC word.
    reset_dut();
    data_in = 100; Ki = 1000;
    repeat (100) tick();
    check(dut.integrator > 0, "accumulates before software clear");
    saved_dac = data_out;
    hold_en = 1; integrator_reset = 1;
    repeat (4) tick();
    check(dut.integrator == 0 && dut.integral == 0, "software clear works during hold");
    check(data_out == saved_dac, "software clear preserves held DAC command");
    integrator_reset = 0;
    repeat (4) tick();
    check(dut.integrator == 0, "cleared integrator remains frozen during hold");
    hold_en = 0;
    repeat (3) begin
      tick();
      check(dut.integrator == 0, "release waits for fresh integral sample");
    end
    tick();
    check(dut.integrator == 100000, "integration resumes after clear and hold release");
    integrator_reset = 1;
    repeat (4) tick();
    check(dut.integrator == 0, "level clear prevents accumulation while running");
    integrator_reset = 0;

    // Independent impulse check: error, product, sum, delay, output registers.
    reset_dut();
    Kp = 16'sd32767;
    for (integer n = 0; n < 30; n = n + 1) begin
      data_in = n == 0 ? 4096 : 0;
      tick();
      expected_dac = n == DELAY_DEPTH + 6 ? 4095 : 0;
      check(data_out == expected_dac, "positive impulse amplitude and exact delay");
    end
    reset_dut();
    Kp = 16'sd32767;
    for (integer n = 0; n < 30; n = n + 1) begin
      data_in = n == 0 ? -4096 : 0;
      tick();
      expected_dac = n == DELAY_DEPTH + 6 ? -4096 : 0;
      check(data_out == expected_dac, "negative impulse and arithmetic right shift");
    end

    // One ADC impulse must contribute P and I at the same output clock.
    reset_dut();
    Kp = 16384; Ki = 8192;
    for (integer n = 0; n < 35; n = n + 1) begin
      data_in = n == 0 ? 4096 : 0;
      tick();
      expected_dac = n < DELAY_DEPTH + 6 ? 0 : (n == DELAY_DEPTH + 6 ? 2052 : 4);
      check(data_out == expected_dac, "P impulse and accumulated I arrive together");
    end

    // Preserve a nonzero P contribution, then admit only fresh post-hold data.
    reset_dut();
    Kp = 16384; data_in = 1000;
    repeat (32) tick();
    check(data_out == 500, "nonzero P established before hold");
    hold_en = 1; data_in = -8192;
    repeat (32) begin
      tick();
      check(data_out == 500 && dut.proportional == 16384000,
            "hold preserves P despite dark input");
    end
    hold_en = 0; data_in = 2000;
    for (integer n = 0; n < 32; n = n + 1) begin
      tick();
      expected_dac = n < DELAY_DEPTH + 6 ? 500 : 1000;
      check(data_out == expected_dac, "release contains only held or fresh P command");
    end

    // Short and long holds must discard all dark samples in both branches.
    for (integer hold_length = 1; hold_length <= 32; hold_length = hold_length * 2) begin
      reset_dut();
      Kp = 16384; Ki = 1000;
      repeat (32) tick();
      hold_en = 1; data_in = -8192;
      repeat (hold_length) tick();
      hold_en = 0; data_in = 0;
      repeat (32) begin
        tick();
        check(dut.integrator == 0 && dut.proportional == 0 && data_out == 0,
              "dark sample never reaches P, I, or DAC after release");
      end
    end

    // Exact -1 and +0.5 gains, including a negative input sample.
    reset_dut();
    Kp = -16'sd32768; data_in = 4096;
    repeat (30) tick();
    check(data_out == -4096, "Kp minimum gives exactly -1 gain");
    data_in = -4096;
    repeat (30) tick();
    check(data_out == 4096, "negative Kp times negative error is positive");
    Kp = 16'sd16384;
    repeat (30) tick();
    check(data_out == -2048, "Kp half scale gives +0.5 gain");

    // Fixed-point state and gain changes preserve the existing I output.
    reset_dut();
    dut.integrator = 64'sd64 << 23;
    Ki = 32;
    repeat (30) tick();
    check(data_out == 64, "positive I state uses 23 fractional bits");
    Ki = -32;
    repeat (30) tick();
    check(data_out == 64, "changing Ki does not rescale stored integral");
    dut.integrator = -(64'sd64 << 23) - 1;
    repeat (30) tick();
    check(data_out == -65, "negative fractional I uses arithmetic shift");

    // A large P command must not wrap or accumulate more outward I.
    reset_dut();
    Kp = 32767; Ki = 32767;
    data_in = 8191; setpoint = -8192;
    repeat (30) tick();
    check(dut.error == 16383, "positive full-scale signed difference");
    check(dut.integrator == 0 && data_out == 8191,
          "positive P saturation blocks outward I from zero");
    force dut.integrator = 37'sd68711088128;
    repeat (30) tick();
    check(dut.out > 16383 && data_out == 8191, "wide positive P+I does not wrap");
    release dut.integrator;
    reset_dut();
    Kp = 32767; Ki = 32767;
    data_in = -8192; setpoint = 8191;
    repeat (30) tick();
    check(dut.error == -16383, "negative full-scale signed difference");
    check(dut.integrator == 0 && data_out == -8192,
          "negative P saturation blocks outward I from zero");
    force dut.integrator = -37'sd68719476736;
    repeat (30) tick();
    check(dut.out < -16384 && data_out == -8192, "wide negative P+I does not wrap");
    release dut.integrator;

    // Both Ki signs, both rails, sustained saturation and reversed error.
    for (integer sign_case = 0; sign_case < 2; sign_case = sign_case + 1) begin
      reset_dut();
      Ki = sign_case == 0 ? 32767 : -32768;
      data_in = sign_case == 0 ? 8191 : -8191;
      repeat (2300) tick();
      check(dut.integrator == I_MAX && data_out == 8191, "I reaches positive full scale");
      repeat (1000) tick();
      check(dut.integrator == I_MAX, "positive rail cannot wind up");
      data_in = -data_in;
      repeat (4) tick();
      check(dut.integrator < I_MAX, "reversed error immediately unwinds positive rail");
      repeat (4500) tick();
      check(dut.integrator == I_MIN && data_out == -8192, "I reaches negative full scale");
      repeat (1000) tick();
      check(dut.integrator == I_MIN, "negative rail cannot wind up");
      data_in = -data_in;
      repeat (4) tick();
      check(dut.integrator > I_MIN, "reversed error immediately unwinds negative rail");
    end

    // Seed near the rails to avoid billions of cycles with Ki = +/-1.
    for (integer sign_case = 0; sign_case < 2; sign_case = sign_case + 1) begin
      reset_dut();
      Ki = sign_case == 0 ? 1 : -1;
      data_in = sign_case == 0 ? 1 : -1;
      hold_en = 1;
      repeat (4) tick();
      dut.integrator = I_MAX - 3;
      hold_en = 0;
      repeat (30) tick();
      check(dut.integrator == I_MAX && data_out == 8191, "small Ki reaches positive full scale");
      hold_en = 1; data_in = -data_in;
      repeat (4) tick();
      dut.integrator = I_MIN + 3;
      hold_en = 0;
      repeat (30) tick();
      check(dut.integrator == I_MIN && data_out == -8192, "small Ki reaches negative full scale");
    end

    // P uses some DAC headroom: stop I exactly at the combined output rail.
    reset_dut();
    Kp = 16384; Ki = 32767; data_in = 2000;
    repeat (11000) tick();
    check(dut.integrator == (64'sd7191 << 23) && data_out == 8191,
          "positive P+I stops exactly at rail, without a shortfall");
    saved_i = dut.integrator;
    repeat (1000) tick();
    check(dut.integrator == saved_i, "P+I saturation blocks further accumulation");
    Ki = -32768; Kp = 32767;
    repeat (3) tick();
    check(dut.integrator < saved_i, "I unwinds while positive P+I remains saturated");
    check(dut.integrator + (64'sd1999 << 23) > I_MAX, "unwinding tested above positive rail");

    reset_dut();
    Kp = 16384; Ki = 32767; data_in = -2000;
    repeat (11000) tick();
    check(dut.integrator == -(64'sd7192 << 23) && data_out == -8192,
          "negative P+I stops exactly at rail, without a shortfall");
    saved_i = dut.integrator;
    repeat (1000) tick();
    check(dut.integrator == saved_i, "negative P+I saturation blocks accumulation");
    Ki = -32768; Kp = 32767;
    repeat (3) tick();
    check(dut.integrator > saved_i, "I unwinds while negative P+I remains saturated");
    check(dut.integrator - (64'sd2000 << 23) < I_MIN, "unwinding tested below negative rail");

    // Assert hold during a changing command, not only at a settled equilibrium.
    reset_dut();
    Kp = -328; Ki = -1054; setpoint = 600;
    repeat (80) tick();
    saved_i = dut.integrator; saved_dac = data_out;
    hold_en = 1;
    for (integer n = 0; n < 1000; n = n + 1) begin
      data_in = n % 2 ? 8191 : -8192;
      tick();
      check(data_out == saved_dac, "hold preserves immediately preceding DAC command");
      check(dut.integrator == saved_i, "hold freezes integrator despite changing ADC");
    end
    rst_n = 0;
    tick();
    check(data_out == 0 && dut.integrator == 0, "reset overrides hold");

    if (errors != 0) $fatal(1, "%0d RTL checks failed", errors);
    $display("PASS: RTL reset, signed arithmetic, delay, full-scale conditional integration, reversal recovery, and hold");
    $finish;
  end
endmodule
