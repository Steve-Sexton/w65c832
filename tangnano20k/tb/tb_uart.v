// tb_uart: src/uart.v at CLKS_PER_BIT = CPB (iverilog -Ptb_uart.CPB=n).
// Line format 8N1, LSB first. The sender is timed in ns, so a baud error is real.
// FAIL labels are fixed text; numbers are on INFO lines.
`timescale 1ns/1ps
module tb_uart;
parameter CPB = 1250;

reg clk = 0;
always #5 clk = ~clk;
reg [7:0] tx_data = 0;
reg tx_strobe = 0, rx_ready_clear = 0, rx_pin = 1;
wire tx_busy, tx_pin, rx_ready;
wire [7:0] rx_data;

uart #(.CLKS_PER_BIT(CPB)) dut (
  .raw_clk(clk), .tx_data(tx_data), .tx_strobe(tx_strobe), .tx_busy(tx_busy), .tx_pin(tx_pin),
  .rx_data(rx_data), .rx_ready(rx_ready), .rx_ready_clear(rx_ready_clear), .rx_pin(rx_pin));

integer errors = 0, checks = 0;
task check(input cond, input [8*100-1:0] what);
  begin
    checks = checks + 1;
    if (cond) $display("PASS: %0s", what);
    else begin $display("FAIL: %0s", what); errors = errors + 1; end
  end
endtask

// Receiver side of the bench: take every byte and clear rx_ready.
reg auto_take = 1;
reg [7:0] got [0:4095];
integer got_n = 0;
always @(negedge clk) begin
  if (rx_ready_clear) rx_ready_clear <= 0;
  else if (auto_take && rx_ready === 1'b1) begin got[got_n] = rx_data; got_n = got_n + 1; rx_ready_clear <= 1; end
end

// Send one frame. err = relative error of the bit time (+ = slower sender).
task send(input [7:0] b, input real err, input stop);
  real bt; integer i;
  begin
    bt = CPB * 10.0 * (1.0 + err);
    rx_pin = 0; #(bt);
    for (i = 0; i < 8; i = i + 1) begin rx_pin = b[i]; #(bt); end
    rx_pin = stop; #(bt);
    rx_pin = 1;
  end
endtask
task idle(input integer clocks); begin rx_pin = 1; repeat (clocks) @(negedge clk); end endtask
function [7:0] pat(input integer i); pat = i[7:0] ^ i[11:4] ^ 8'h5a; endfunction

// n frames, "gap" idle clocks between them. ok = all bytes arrive in order, no extra byte.
integer first_bad;
task stream(input integer n, input real err, input integer gap, output ok);
  integer i;
  begin
    idle(3 * CPB); got_n = 0;
    @(negedge clk) #2;
    for (i = 0; i < n; i = i + 1) begin
      send(pat(i), err, 1'b1);
      if (gap > 0) #(gap * 10.0);
    end
    idle(12 * CPB);
    first_bad = -1;
    for (i = 0; i < n; i = i + 1)
      if (first_bad < 0 && (i >= got_n || got[i] !== pat(i))) first_bad = i;
    ok = first_bad < 0 && got_n == n;
    if (!ok) $display("INFO: stream of %0d frames, error %0.1f%%, gap %0d: %0d bytes arrived, first wrong or missing = frame %0d",
                      n, err * 100.0, gap, got_n, first_bad);
  end
endtask

// TX: check the pin on every clock of the frame.
integer tx_bad = 0, busy_bad = 0, len_bad = 0;
task tx_byte(input [7:0] b);
  integer c, guard, bitn; reg exp;
  begin
    tx_data = b; tx_strobe = 1;
    guard = 0;
    while (tx_busy !== 1'b1 && guard < 10) begin @(negedge clk); guard = guard + 1; end
    tx_strobe = 0;
    guard = 0;
    while (tx_pin !== 1'b0 && guard < 10) begin @(negedge clk); guard = guard + 1; end
    for (c = 0; c < 10 * CPB; c = c + 1) begin
      bitn = c / CPB;
      exp = (bitn == 0) ? 1'b0 : (bitn == 9) ? 1'b1 : b[bitn - 1];
      if (tx_pin !== exp) tx_bad = tx_bad + 1;
      if (c < 10 * CPB - 1 && tx_busy !== 1'b1) busy_bad = busy_bad + 1;
      @(negedge clk);
    end
    guard = 0;
    while (tx_busy !== 1'b0 && guard < 4) begin if (tx_pin !== 1'b1) tx_bad = tx_bad + 1; @(negedge clk); guard = guard + 1; end
    if (tx_busy !== 1'b0) len_bad = len_bad + 1;
  end
endtask

integer i, k, lim_slow, lim_fast, n_long;
reg ok;
reg [7:0] held;

initial begin
  repeat (20) @(negedge clk);
  $display("INFO: CLKS_PER_BIT = %0d", CPB);

  // ---- transmit: every byte value, each sent as soon as the one before ends ----
  check(tx_pin === 1'b1 && tx_busy === 1'b0, "tx: idle line is high and not busy");
  for (i = 0; i < 256; i = i + 1) tx_byte(i[7:0]);
  check(tx_bad == 0, "tx: all 256 bytes back to back, every clock of every bit correct (8N1, LSB first)");
  check(busy_bad == 0 && len_bad == 0, "tx: busy from start bit to the end of the stop bit");
  if (tx_bad + busy_bad + len_bad != 0) $display("INFO: tx_bad %0d busy_bad %0d len_bad %0d", tx_bad, busy_bad, len_bad);
  // a strobe during a frame must not change it
  tx_bad = 0;
  fork
    tx_byte(8'h3c);
    begin repeat (3 * CPB) @(negedge clk); tx_data = 8'hff; tx_strobe = 1; @(negedge clk); tx_strobe = 0; end
  join
  repeat (2 * CPB) @(negedge clk);
  check(tx_bad == 0 && tx_busy === 1'b0 && tx_pin === 1'b1, "tx: a strobe while busy is ignored");

  // ---- receive: every byte value ----
  idle(3 * CPB); got_n = 0;
  @(negedge clk) #2;
  for (i = 0; i < 256; i = i + 1) begin send(i[7:0], 0.0, 1'b1); #(CPB * 10.0); end
  idle(12 * CPB);
  k = 0; for (i = 0; i < 256; i = i + 1) if (got[i] !== i[7:0]) k = k + 1;
  check(got_n == 256 && k == 0, "rx: all 256 byte values, one idle bit between frames");

  // ---- baud error, isolated frames ----
  stream(256, 0.02, CPB, ok);  check(ok, "rx: sender 2% slow, idle bit between frames");
  stream(256, -0.02, CPB, ok); check(ok, "rx: sender 2% fast, idle bit between frames");
  lim_slow = 0; lim_fast = 0; ok = 1;
  for (i = 1; i <= 16 && ok; i = i + 1) begin stream(8, i * 0.005, 2 * CPB, ok); if (ok) lim_slow = i; end
  ok = 1;
  for (i = 1; i <= 16 && ok; i = i + 1) begin stream(8, -i * 0.005, 2 * CPB, ok); if (ok) lim_fast = i; end
  $display("INFO: tolerance with idle gaps: sender slow up to %0.1f%%, fast up to %0.1f%%", lim_slow * 0.5, lim_fast * 0.5);
  check(lim_slow >= 6 && lim_fast >= 6, "rx: tolerance at least 3% each way with idle gaps");

  // ---- back to back (no idle between frames) ----
  stream(16, 0.0, 0, ok);  check(ok, "rx: 16 frames back to back at the exact baud rate");
  n_long = CPB / 2 + 40;
  stream(n_long, 0.0, 0, ok);
  check(ok, "rx: long back to back stream (CPB/2 + 40 frames) at the exact baud rate");
  stream(64, 0.02, 0, ok); check(ok, "rx: 64 frames back to back, sender 2% slow");
  stream(64, -0.02, 0, ok); check(ok, "rx: 64 frames back to back, sender 2% fast");

  // ---- framing error, noise, ready flag ----
  idle(12 * CPB); got_n = 0;
  @(negedge clk) #2; send(8'h11, 0.0, 1'b1); idle(3 * CPB);
  held = rx_data;
  @(negedge clk) #2; send(8'h99, 0.0, 1'b0); idle(12 * CPB);
  check(got_n == 1 && rx_data === held, "rx: frame with a low stop bit is dropped, rx_data unchanged");
  @(negedge clk) #2; send(8'h42, 0.0, 1'b1); idle(3 * CPB);
  check(got_n == 2 && got[1] === 8'h42, "rx: next byte after a framing error is received");
  // the next byte without an idle gap, every value. At the exact baud rate a
  // receiver that is half a bit early can be right by luck, so 1% off too.
  ok = 1;
  for (k = 0; k < 768; k = k + 1) begin
    got_n = 0;
    send(8'h33, (k / 256 - 1) * 0.01, 1'b0); send(k[7:0], (k / 256 - 1) * 0.01, 1'b1); idle(2 * CPB);
    if (got_n != 1 || got[0] !== k[7:0]) ok = 0;
  end
  check(ok, "rx: a byte directly after a low stop bit is right, all 256 values, sender 1% fast, exact, 1% slow");
  got_n = 0; rx_pin = 0; @(negedge clk); idle(12 * CPB);
  check(got_n == 0, "rx: a 1 clock low pulse on the idle line gives no byte");
  got_n = 0; rx_pin = 0; repeat (CPB / 4) @(negedge clk); idle(12 * CPB);
  check(got_n == 0, "rx: a 1/4 bit low pulse on the idle line gives no byte");
  idle(12 * CPB); auto_take = 0;
  @(negedge clk) #2; send(8'ha5, 0.0, 1'b1); idle(3 * CPB);
  check(rx_ready === 1'b1 && rx_data === 8'ha5, "rx: rx_ready set with the byte and stays set");
  @(negedge clk) #1 rx_ready_clear = 1; repeat (3) @(negedge clk);
  check(rx_ready === 1'b0 && rx_data === 8'ha5, "rx: rx_ready_clear clears the flag, data stays");
  @(negedge clk) #2; send(8'h01, 0.0, 1'b1); idle(CPB); send(8'h02, 0.0, 1'b1); idle(3 * CPB);
  check(rx_ready === 1'b1 && rx_data === 8'h02, "rx: a second byte before a read replaces the first");

  if (errors == 0) $display("tb_uart: ALL TESTS PASSED (%0d checks)", checks);
  else $display("tb_uart: %0d FAILED (%0d checks)", errors, checks);
  $finish;
end
endmodule
