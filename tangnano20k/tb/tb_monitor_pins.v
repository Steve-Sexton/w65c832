// The whole monitor design, from the 27 MHz clock to the HDMI pins. The program runs
// until instruction +stop=<n>. Then the screen must show the registers that the core has
// at this time. hdmi_screen.v writes the frame to frame.hex, and monitor_log.v the events
// to screens.txt. Then the PC reads the screen (command C) while the painter works again:
// link.hex. run_monitor_tb.py compares them.
`timescale 1ns/1ps
`define SYSTEM tb_monitor_pins.dut.monitor
module tb_monitor_pins;
reg clk = 0;
always #18.5185 clk = ~clk;
wire [5:0] led_n;
wire clk_p, clk_n;
wire [2:0] d_p, d_n;
wire uart_tx, uart_rx, got_valid;
wire [7:0] got;
reg send = 0;
monitor_top dut(.clk(clk), .s1(1'b0), .s2(1'b0), .led_n(led_n), .uart_tx(uart_tx), .uart_rx(uart_rx), .sd_clk(), .sd_cmd(), .sd_dat0(1'b1),
  .sd_dat3(), .rgb_led(), .tmds_clk_p(clk_p), .tmds_clk_n(clk_n), .tmds_d_p(d_p), .tmds_d_n(d_n));
defparam dut.monitor.CLOCK = 100;           // the program runs faster than on the board
defparam dut.monitor.LINK_CLKS_PER_BIT = 4;
defparam dut.monitor.LINK_TIMEOUT = 1000;
serial #(.BIT_CLKS (4)) pc(.clk(clk), .rx(uart_tx), .rx_data(got), .rx_valid(got_valid), .tx(uart_rx),
  .tx_data("C"), .tx_start(send), .tx_idle());
wire in_frame, done;
reg clk_on = 0;                             // the screen looks only at the last frame
hdmi_screen screen(.clk_p(clk_p && clk_on), .clk_n(clk_n || !clk_on), .d_p(d_p), .d_n(d_n),
  .in_frame(in_frame), .done(done));

integer errors = 0, more, out = 0, link = 0, bytes = 0, stop = 10, arrived = 0;
monitor_log log(clk, out);
wire [9:0] line = dut.video_core_0.u_timing.vcount;
reg bad_time = 0;
always @(posedge clk) begin
  if (dut.monitor.copy) arrived <= arrived + dut.monitor.step;
  // Rows 0 to 29 may change only while the picture reads rows 30 and 31.
  if (dut.text_write && (line < 480 || line > 511)) bad_time = 1;
end

initial begin
  out = $fopen("screens.txt", "w");
  more = $value$plusargs("stop=%d", stop);
  @(negedge dut.monitor.reset);
  wait (!dut.reset_pix);
  dut.video_core_0.u_timing.vcount = 100;   // no vertical blank before the stop
  @(negedge clk) dut.monitor.cpu.delay_loop = 3;
  @(negedge clk) dut.monitor.cpu.delay_loop = 3;
  repeat (4) @(negedge clk);
  dut.monitor.cpu.delay_loop = 3;
  wait (arrived == stop);
  force dut.monitor.control.due = 0;
  dut.video_core_0.u_timing.vcount = 478;
  @(posedge dut.monitor.painting);
  @(negedge dut.monitor.painting);
  @(negedge clk_p) clk_on = 1;
  wait (done);
  $fclose(out);
  out = 0;
  link = $fopen("link.hex", "w");
  @(posedge dut.monitor.painting);
  @(negedge clk) send = 1;
  @(negedge clk) send = 0;
  while (bytes < 4801) @(posedge clk) if (got_valid) begin
    $fwrite(link, "%h\n", got);
    bytes = bytes + 1;
  end
  $fclose(link);
  screen.finish(errors);
  if (bad_time) $display("FAIL: time of the painter");
  if (errors == 0 && !bad_time) $display("tb_monitor_pins: ALL TESTS PASSED");
  else $display("tb_monitor_pins: FAILED");
  $finish;
end
initial begin #60000000; $display("FAIL: timeout"); $finish; end
endmodule
