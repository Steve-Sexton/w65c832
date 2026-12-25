// The whole HDMI test design, from the 27 MHz clock to the HDMI pins. hdmi_screen.v
// writes a frame to frame.hex. run_monitor_tb.py compares it with the page or the bars.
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

wire in_frame, done;
hdmi_screen screen(.clk_p(clk_p), .clk_n(clk_n), .d_p(d_p), .d_n(d_n), .in_frame(in_frame), .done(done));

integer errors, bad_led = 0;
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
  screen.finish(errors);
  if (bad_led != 0) $display("FAIL: leds (%0d)", bad_led);
  if (errors + bad_led == 0) $display("tb_hdmi_test: ALL TESTS PASSED"); else $display("tb_hdmi_test: FAILED");
  $finish;
end
initial begin #60000000; $display("FAIL: timeout"); $finish; end
endmodule
