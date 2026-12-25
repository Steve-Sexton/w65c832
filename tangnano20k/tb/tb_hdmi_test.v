// The whole HDMI test design, from the 27 MHz clock to the HDMI pins. This bench is
// the monitor: it gets its bit clock from the TMDS clock pins, finds the symbols,
// decodes them, measures the sync and writes one full frame to frame.hex (one RGB
// value in each line). run_monitor_tb.py compares it with the page or the color bars.
//   +bars    S2 is down
//   +short   start at line 488, near the end of a frame, to save half of the time
`timescale 1ns/1ps
module tb_hdmi_test;
reg clk = 0;
always #18.5185 clk = ~clk;
reg s2 = 0;
wire [5:0] led_n;
wire clk_p, clk_n;
wire [2:0] d_p, d_n;
hdmi_test_top dut(.clk(clk), .s2(s2), .led_n(led_n),
  .tmds_clk_p(clk_p), .tmds_clk_n(clk_n), .tmds_d_p(d_p), .tmds_d_n(d_n));

// One counter for each kind of error.
integer bad_pair = 0, bad_blank = 0, bad_de = 0, bad_hsync = 0, bad_vsync = 0;
integer bad_line = 0, bad_frame = 0, bad_clock = 0, bad_led = 0;

realtime rose = 0, period = 0;
reg locked = 0;
always @(posedge clk_p) begin
  if (locked && (period < 39.48 || period > 39.88)) bad_clock = bad_clock + 1;
  period = $realtime - rose;
  rose = $realtime;
end

localparam C00 = 10'b1101010100, C01 = 10'b0010101011, C10 = 10'b0101010100, C11 = 10'b1010101011;
function is_control(input [9:0] w);
  is_control = w == C00 || w == C01 || w == C10 || w == C11;
endfunction
function [7:0] decode(input [9:0] w);
  reg [7:0] t;
  begin
    t = w[9] ? ~w[7:0] : w[7:0];
    decode = w[8] ? t ^ { t[6:0], 1'b0 } : { ~(t[7:1] ^ t[6:0]), t[0] };
  end
endfunction

// Sample each bit in its middle. 100 control symbols in a row at the same place are
// the symbol edge.
reg [9:0] w0 = 0, w1 = 0, w2 = 0;
integer bits = 0, phase = 0, good = 0, i;
always @(posedge clk_p) if (period > 30) begin
  #(period / 20.0);
  for (i = 0; i < 10; i = i + 1) begin
    if (i != 0) #(period / 10.0);
    if (d_n !== ~d_p || clk_n !== ~clk_p) bad_pair = bad_pair + 1;
    w0 = { d_p[0], w0[9:1] };
    w1 = { d_p[1], w1[9:1] };
    w2 = { d_p[2], w2[9:1] };
    bits = bits == 9 ? 0 : bits + 1;
    if (bits == phase) begin
      if (locked) symbol;
      else if (w1 == C00) begin
        good = good + 1;
        locked = good == 100;
      end else begin
        good = 0;
        phase = phase == 9 ? 0 : phase + 1;
      end
    end
  end
end

// Times in symbols (pixels). The first frame is not complete, so only its sync
// starts the measurement: in_frame.
integer now = 0, hs_fell = 0, vs_fell = 0, de_rose = 0, de_fell = 0, hs_rose = 0;
integer lines = 0, h_syncs = 0;
reg hs = 1, vs = 1, de = 0, hs_last = 1, vs_last = 1, de_last = 0;
reg in_frame = 0, done = 0;
reg [23:0] frame [0:640 * 480 - 1];

task symbol;
  begin
    now = now + 1;
    de = !is_control(w0);
    if (de == is_control(w1) || de == is_control(w2)) bad_de = bad_de + 1;
    if (!de) begin
      { vs, hs } = w0 == C00 ? 2'b00 : w0 == C01 ? 2'b01 : w0 == C10 ? 2'b10 : 2'b11;
      if (w1 != C00 || w2 != C00) bad_blank = bad_blank + 1;
    end
    // The frame starts with the vertical sync, which comes with a horizontal line start.
    if (!vs && vs_last) begin
      if (in_frame) begin
        if (now - vs_fell != 800 * 525 || lines != 480 || h_syncs != 525) bad_frame = bad_frame + 1;
        if (now - de_fell != 160 + 10 * 800) bad_vsync = bad_vsync + 1;
        done = 1;
      end
      in_frame = 1;
      lines = 0;
      h_syncs = 0;
      vs_fell = now;
    end
    if (in_frame) begin
      if (vs && !vs_last && now - vs_fell != 2 * 800) bad_vsync = bad_vsync + 1;
      if (!hs && hs_last) begin
        if (h_syncs > 0 && now - hs_fell != 800) bad_hsync = bad_hsync + 1;
        if (lines > 0 && now - de_fell < 160 && now - de_fell != 16) bad_hsync = bad_hsync + 1;
        h_syncs = h_syncs + 1;
        hs_fell = now;
      end
      if (hs && !hs_last) begin
        if (h_syncs > 0 && now - hs_fell != 96) bad_hsync = bad_hsync + 1;
        hs_rose = now;
      end
      if (de && !de_last) begin
        if (now - hs_rose != 48) bad_hsync = bad_hsync + 1;
        if (lines == 0 && now - vs_fell != (2 + 33) * 800) bad_vsync = bad_vsync + 1;
        de_rose = now;
      end
      if (de && lines < 480 && now - de_rose < 640)
        frame[lines * 640 + now - de_rose] = { decode(w2), decode(w1), decode(w0) };
      if (!de && de_last) begin
        if (now - de_rose != 640) bad_line = bad_line + 1;
        lines = lines + 1;
        de_fell = now;
      end
    end
    hs_last = hs;
    vs_last = vs;
    de_last = de;
  end
endtask

task check(input [255:0] what, input integer count);
  if (count != 0) $display("FAIL: %0s (%0d)", what, count);
endtask

initial begin
  s2 = $test$plusargs("bars");
  dut.frames = $test$plusargs("short") ? 31 : 30;   // LED 2 changes at frame 32
  #100 if (led_n !== 6'b111111) bad_led = bad_led + 1;
  if ($test$plusargs("short")) begin
    @(negedge dut.reset);
    dut.video_core_0.u_timing.vcount = 488;
  end
  wait (in_frame);
  if (led_n !== 6'b111101) bad_led = bad_led + 1;
  wait (done);
  if (led_n !== 6'b111001) bad_led = bad_led + 1;
  $writememh("frame.hex", frame);
  check("pairs", bad_pair);
  check("blank", bad_blank);
  check("de", bad_de);
  check("hsync", bad_hsync);
  check("vsync", bad_vsync);
  check("line", bad_line);
  check("frame", bad_frame);
  check("clock", bad_clock);
  check("leds", bad_led);
  if (bad_pair + bad_blank + bad_de + bad_hsync + bad_vsync + bad_line + bad_frame + bad_clock + bad_led == 0)
    $display("tb_hdmi_test: ALL TESTS PASSED");
  else
    $display("tb_hdmi_test: FAILED");
  $finish;
end
initial begin #60000000; $display("FAIL: timeout"); $finish; end
endmodule
