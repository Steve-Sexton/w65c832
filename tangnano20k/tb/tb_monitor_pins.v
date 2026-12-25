// The whole monitor design, from the 27 MHz clock to the HDMI pins. The program runs
// until instruction +stop=<n>. Then the screen must show the registers that the core has
// at this time. hdmi_screen.v writes the frame to frame.hex, and this bench writes the
// events to screens.txt, as tb_monitor.v does. run_monitor_tb.py compares them.
`timescale 1ns/1ps
module tb_monitor_pins;
reg clk = 0;
always #18.5185 clk = ~clk;
wire [5:0] led_n;
wire clk_p, clk_n;
wire [2:0] d_p, d_n;
monitor_top dut(.clk(clk), .led_n(led_n), .uart_tx(), .uart_rx(1'b1), .sd_clk(), .sd_cmd(), .sd_dat0(1'b1),
  .sd_dat3(), .rgb_led(), .tmds_clk_p(clk_p), .tmds_clk_n(clk_n), .tmds_d_p(d_p), .tmds_d_n(d_n));
defparam dut.monitor.CLOCK = 100;           // the program runs faster than on the board
wire in_frame, done;
reg clk_on = 0;                             // the screen looks only at the last frame
hdmi_screen screen(.clk_p(clk_p && clk_on), .clk_n(clk_n || !clk_on), .d_p(d_p), .d_n(d_n),
  .in_frame(in_frame), .done(done));

integer errors = 0, more, out, stop = 10, arrived = 0, cpu_steps = 0;
wire reset = !dut.power_up[7];
wire step = dut.monitor.cpu.cpu_enable && !dut.monitor.cpu.mem_bus_halted && !reset;
wire [9:0] line = dut.video_core_0.u_timing.vcount;
reg bad_time = 0;
always @(posedge clk) if (!reset) begin
  if (dut.monitor.cpu.cpu_enable && dut.monitor.cpu.state >= 2) cpu_steps <= cpu_steps + 1;
  if (step && dut.monitor.cpu.state == 2)
    $fwrite(out, "S %0d %h%h\n", dut.monitor.cpu.nmi_pending ? 2 : dut.monitor.cpu.interrupt_request ? 1 : 0,
            dut.monitor.cpu.pbr, dut.monitor.cpu.pc);
  if (step && dut.monitor.cpu.state == 3) $fwrite(out, "O %h\n", dut.monitor.cpu.mem_read);
  if (step && dut.monitor.cpu.mem_write_enable)
    $fwrite(out, "W %h %h\n", dut.monitor.cpu.mem_address, dut.monitor.cpu.mem_write);
  if (dut.monitor.copy) begin
    $fwrite(out, "P %b %h %h %h %h %h %h %h %h %h %0d %h %0d\n", dut.monitor.step, dut.monitor.cpu.reg_a,
            dut.monitor.cpu.reg_x, dut.monitor.cpu.reg_y, dut.monitor.cpu.sp, dut.monitor.cpu.dr,
            dut.monitor.cpu.pc, dut.monitor.cpu.pbr, dut.monitor.cpu.dbr, dut.monitor.cpu.flags[9:0],
            dut.monitor.cpu.state, dut.monitor.cpu.instruction, cpu_steps);
    arrived <= arrived + dut.monitor.step;
  end
  // Rows 0 to 29 may change only while the picture reads rows 30 and 31.
  if (dut.text_write && (line < 480 || line > 511)) bad_time = 1;
end

initial begin
  out = $fopen("screens.txt", "w");
  more = $value$plusargs("stop=%d", stop);
  @(negedge reset);
  wait (!dut.reset_pix);
  dut.video_core_0.u_timing.vcount = 100;   // no vertical blank before the stop
  @(negedge clk) dut.monitor.cpu.delay_loop = 3;
  @(negedge clk) dut.monitor.cpu.delay_loop = 3;
  repeat (4) @(negedge clk);
  dut.monitor.cpu.delay_loop = 3;
  wait (arrived == stop);
  force dut.monitor.run.due = 0;
  dut.video_core_0.u_timing.vcount = 478;
  @(posedge dut.monitor.painting);
  @(negedge dut.monitor.painting);
  @(negedge clk_p) clk_on = 1;
  wait (done);
  $fclose(out);
  screen.finish(errors);
  if (bad_time) $display("FAIL: time of the painter");
  if (errors == 0 && !bad_time) $display("tb_monitor_pins: ALL TESTS PASSED");
  else $display("tb_monitor_pins: FAILED");
  $finish;
end
initial begin #60000000; $display("FAIL: timeout"); $finish; end
endmodule
