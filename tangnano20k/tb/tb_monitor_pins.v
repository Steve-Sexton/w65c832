// The whole monitor design, from the 27 MHz clock to the HDMI pins. The program runs
// until instruction +stop=<n>. Then the screen must show the registers that the core has
// at this time. hdmi_screen.v writes the frame to frame.hex, and monitor_log.v the events
// to screens.txt. Then the PC reads the screen (command C) while the painter works again:
// link.hex. run_monitor_tb.py and run_lcd_tb.py compare them.
//   +page2     page 2, with the picture of the color LCD from lcd_<part>_<byte>.hex. In the
//              middle of the frame comes the key P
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
defparam dut.monitor.UART_CLKS_PER_BIT = 8;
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
reg bad_time = 0, page2 = 0;
genvar g;
generate
  for (g = 0; g < 6; g = g + 1) begin : picture
    initial #1 if ($test$plusargs("page2"))   // after the zeros of lcd_ssd1331.v
      $readmemh({ "lcd_", 8'd48 + g[7:0] / 8'd2, "_", 8'd48 + g[7:0] % 8'd2, ".hex" },
                dut.color_lcd.parts[g / 2].bytes[g % 2 * 8].ram_0.memory);
  end
endgenerate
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
  page2 = $test$plusargs("page2");
  if (page2) force dut.monitor.page = 1;
  wait (arrived == stop);
  force dut.monitor.control.due = 0;
  repeat (page2 ? 5000 : 0) @(negedge clk);           // the last text of the program
  // Page 2 comes to the screen at the next vertical blank after the painter.
  repeat (page2 ? 2 : 1) begin
    dut.video_core_0.u_timing.vcount = 478;
    @(posedge dut.monitor.painting);
    @(negedge clk) while (dut.monitor.painting) @(negedge clk);
  end
  @(negedge clk_p) clk_on = 1;
  if (page2) begin
    wait (in_frame);
    wait (line == 240);
    force dut.monitor.page = 0;
    #1 wait (line == 400);
    force dut.monitor.page = 1;
  end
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
