// tb_spi: src/spi.v. SPI mode 0, MSB first, with a slave model: it shows bit 7
// before the first rising SCLK and moves to the next bit 1 ns after each
// falling edge. Every byte value both ways at every divisor.
// SCLK period: divisor 0 = 2 raw clocks, divisor d = 2^(d+2) raw clocks.
`timescale 1ns/1ps
module tb_spi;
reg clk = 0;
always #5 clk = ~clk;
reg [2:0] divisor = 0;
reg start = 0, miso = 0;
reg [7:0] data_tx = 0;
wire [7:0] data_rx;
wire busy, sclk, mosi;

spi dut (.raw_clk(clk), .divisor(divisor), .start(start), .data_tx(data_tx), .data_rx(data_rx),
         .busy(busy), .sclk(sclk), .mosi(mosi), .miso(miso));

// src/spi.v gives div_count and sclk no start value; the FPGA starts them at 0.
initial begin dut.div_count = 0; dut.sclk = 0; end   // (without it, x -> 0 counts as an SCLK edge)

integer errors = 0, checks = 0;
task check(input cond, input [8*100-1:0] what);
  begin
    checks = checks + 1;
    if (cond) $display("PASS: %0s", what);
    else begin $display("FAIL: %0s", what); errors = errors + 1; end
  end
endtask

reg [7:0] slave_out, slave_in;
integer rises, falls;
time t_rise, t_fall;
integer per_bad, duty_bad, mosi_bad, half;
reg active = 0;

always @(posedge sclk) if (active) begin
  slave_in = { slave_in[6:0], mosi };
  if (rises > 0 && $time - t_rise != 20 * half) per_bad = per_bad + 1;
  if (rises > 0 && $time - t_fall != 10 * half) duty_bad = duty_bad + 1;
  t_rise = $time; rises = rises + 1;
end
always @(negedge sclk) if (active) begin
  if ($time - t_rise != 10 * half) duty_bad = duty_bad + 1;
  t_fall = $time; falls = falls + 1;
  if (falls < 8) miso <= #1 slave_out[7 - falls];
end
// MOSI must not move while SCLK is high.
always @(mosi) if (active) begin #1; if (sclk === 1'b1) mosi_bad = mosi_bad + 1; end

integer d, n, guard, bad_tx, bad_rx, bad_edges, bad_busy, bad_idle;
reg [8*100-1:0] label;

initial begin
  repeat (20) @(negedge clk);
  for (d = 0; d < 8; d = d + 1) begin
    divisor = d;
    half = (d == 0) ? 1 : (2 << d);            // SCLK half period in raw clocks
    repeat (600) @(negedge clk);
    bad_tx = 0; bad_rx = 0; bad_edges = 0; bad_busy = 0; bad_idle = 0;
    per_bad = 0; duty_bad = 0; mosi_bad = 0;
    for (n = 0; n < 256; n = n + 1) begin
      data_tx = n[7:0]; slave_out = 8'hff ^ (n[7:0] * 8'd29); slave_in = 8'hxx;
      miso = slave_out[7]; rises = 0; falls = 0; active = 1;
      start = 1; guard = 0;
      while (busy !== 1'b1 && guard < 1200) begin @(negedge clk); guard = guard + 1; end
      start = 0; guard = 0;
      while (busy === 1'b1 && guard < 20000) begin @(negedge clk); guard = guard + 1; end
      if (busy !== 1'b0) bad_busy = bad_busy + 1;
      if (slave_in !== n[7:0]) bad_tx = bad_tx + 1;
      if (data_rx !== slave_out) bad_rx = bad_rx + 1;
      if (rises != 8 || falls != 8) bad_edges = bad_edges + 1;
      repeat (2 * half) @(negedge clk);
      if (sclk !== 1'b0 || mosi !== 1'b0 || busy !== 1'b0) bad_idle = bad_idle + 1;
      active = 0;
    end
    $sformat(label, "divisor %0d: all 256 bytes out on MOSI, MSB first, sampled on rising SCLK", d);
    check(bad_tx == 0, label);
    $sformat(label, "divisor %0d: all 256 bytes in from MISO, valid when busy falls", d);
    check(bad_rx == 0, label);
    $sformat(label, "divisor %0d: 8 SCLK pulses per byte, period and duty as expected", d);
    check(bad_edges == 0 && per_bad == 0 && duty_bad == 0, label);
    $sformat(label, "divisor %0d: MOSI stable while SCLK high, busy ends, lines idle low", d);
    check(mosi_bad == 0 && bad_busy == 0 && bad_idle == 0, label);
    if (bad_tx + bad_rx + bad_edges + per_bad + duty_bad + mosi_bad + bad_busy + bad_idle != 0)
      $display("INFO: divisor %0d: tx %0d rx %0d edges %0d period %0d duty %0d mosi %0d busy %0d idle %0d",
               d, bad_tx, bad_rx, bad_edges, per_bad, duty_bad, mosi_bad, bad_busy, bad_idle);
  end
  if (errors == 0) $display("tb_spi: ALL TESTS PASSED (%0d checks)", checks);
  else $display("tb_spi: %0d FAILED (%0d checks)", errors, checks);
  $finish;
end
endmodule
