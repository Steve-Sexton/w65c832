// Runs asm/irqtest.asm (build/irqtest.txt) on the CPU test build for a short
// range of delays: +mode=0..3 +kind=0..3 +first=n +last=n (run_board_tb.py).
// For kind 3 the range must have an interrupt before and one after a 42 FB.
`timescale 1ns/1ps
module tb_irqtest;
reg clk = 0;
always #18.518 clk = ~clk;
reg rx = 1;
wire tx;
wire [5:0] led_n;
cputest_top dut(.clk(clk), .led_n(led_n), .uart_tx(tx), .uart_rx(rx));
reg [7:0] code [0:64511];
reg [7:0] m [0:65535];
integer i, mode, kind, first, last;
reg done = 0;
task send(input [7:0] d); integer b; begin
  rx = 0; #1000; for (b = 0; b < 8; b = b + 1) begin rx = d[b]; #1000; end rx = 1; #1000;
end endtask
// The test RAM is 32 blocks: play the CPU bus into a copy to read the results.
always @(posedge clk)
  if (dut.w65c832_0.mem_write_enable) m[dut.w65c832_0.mem_address[15:0]] = dut.w65c832_0.mem_write;
genvar g;
generate
  for (g = 0; g < 32; g = g + 1) begin : fill
    integer k;
    initial begin
      #30000;
      for (k = 0; k < 2048; k = k + 1)
        dut.w65c832_0.memory_bus_0.ram_0.blocks[g].ram_2k.memory[k] = m[g * 2048 + k];
    end
  end
endgenerate
initial begin
  for (i = 0; i < 65536; i = i + 1) m[i] = 0;
  $readmemh("build/irqtest.txt", code);
  for (i = 0; i < 64512; i = i + 1) m[i + 1024] = code[i];
  if (!$value$plusargs("mode=%d", mode)) mode = 0;
  if (!$value$plusargs("kind=%d", kind)) kind = 0;
  if (!$value$plusargs("first=%d", first)) first = 0;
  if (!$value$plusargs("last=%d", last)) last = 4;
  m[16'h0403] = mode; m[16'h0404] = kind;
  { m[16'h0406], m[16'h0405] } = last[15:0];
  { m[16'h0410], m[16'h040f] } = first[15:0];
  #50000;
  send("P"); send(1); #20000; send("G"); send(8'h00); send(8'h04);
  while (!done) begin
    @(posedge clk);
    if (dut.w65c832_0.state == 2 && dut.w65c832_0.pc[15:8] < 8'h10 && m[dut.w65c832_0.pc] == 8'h4c &&
        { m[dut.w65c832_0.pc + 16'd2], m[dut.w65c832_0.pc + 16'd1] } == dut.w65c832_0.pc) done = 1;
  end
  $display("mode %0d kind %0d delays %0d to %0d: errors %0d first %0d code %0d inside %0d wai %0d, before 42 FB %0d, after %0d", mode, kind,
    first, last, { m[16'h0408], m[16'h0407] }, { m[16'h040a], m[16'h0409] }, m[16'h040b],
    { m[16'h040d], m[16'h040c] }, m[16'h040e], m[16'h0411], m[16'h0413]);
  if ({ m[16'h0408], m[16'h0407] } == 0 && m[16'h040e] == 0 &&
      { m[16'h040d], m[16'h040c] } == (kind == 2 ? 0 : last - first + 1) &&
      (kind != 3 || (m[16'h0411] != 0 && m[16'h0413] != 0)))
    $display("tb_irqtest: ALL TESTS PASSED");
  else $display("tb_irqtest: FAILED");
  $finish;
end
initial begin #40000000; $display("FAIL: timeout"); $display("tb_irqtest: FAILED"); $finish; end
endmodule
