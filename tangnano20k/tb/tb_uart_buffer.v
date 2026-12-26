// tb_uart_buffer: the send buffer of the serial port, src/peripherals.v with the define
// UART_BUFFER. The bench writes to 0x800B and reads 0x800D as a CPU does, and takes the bytes
// from the pin.
//   - Each byte that is written while bit 0 of 0x800D is 0 comes out once, and in order.
//   - Bit 0 is 1 only while there is no room. Bit 2 is 1 until the last stop bit has ended.
// ACCESS = 2: an access lasts two clocks and one clock without an access follows (the CPU
// in src). ACCESS = 1: one clock, and the next access follows at once.
`timescale 1ns/1ps
module tb_uart_buffer;
parameter CPB = 16;
parameter ACCESS = 2;
localparam SIZE = `UART_BUFFER;
localparam FRAME = 10 * CPB;

reg clk = 0;
always #5 clk = ~clk;
reg enable = 0, we = 0, reset = 0;
reg [5:0] address = 0;
reg [7:0] din = 0;
wire [7:0] dout;
wire tx;

peripherals #(.UART_CLKS_PER_BIT(CPB)) dut (
  .enable(enable), .address(address), .data_in(din), .data_out(dout), .write_enable(we),
  .clk(clk), .raw_clk(clk), .button_0(1'b1), .spi_miso_0(1'b1), .spi_miso_1(1'b1),
  .uart_tx_0(tx), .uart_rx_0(1'b1), .load_count(8'h00), .reset(reset));

integer errors = 0, checks = 0;
task check(input cond, input [8*100-1:0] what);
  begin
    checks = checks + 1;
    if (cond) $display("PASS: %0s", what);
    else begin $display("FAIL: %0s", what); errors = errors + 1; end
  end
endtask

integer now = 0;
always @(posedge clk) now <= now + 1;

// ---- the bytes on the line ----
reg [7:0] got [0:65535];
integer got_n = 0, frame_bad = 0, line_end = 0, line_start = 0, longest_gap = 0, k;
reg [7:0] sh;
reg on_line = 0;
initial begin
  repeat (4) @(posedge clk);
  forever begin
    @(negedge clk);
    if (tx === 1'b0) begin
      on_line = 1;
      line_start = now;
      if (line_start - line_end > longest_gap) longest_gap = line_start - line_end;
      repeat (CPB / 2) @(negedge clk);
      if (tx !== 1'b0) frame_bad = frame_bad + 1;
      for (k = 0; k < 8; k = k + 1) begin repeat (CPB) @(negedge clk); sh[k] = tx; end
      repeat (CPB) @(negedge clk);
      if (tx !== 1'b1) frame_bad = frame_bad + 1;
      got[got_n] = sh; got_n = got_n + 1;
      repeat (CPB - CPB / 2 - 1) @(negedge clk);
      line_end = now + 1;                       // the stop bit ends after this clock
      on_line = 0;
    end
  end
end

// ---- the bus ----
task wr(input [5:0] a, input [7:0] v);
  begin
    address = a; din = v; we = 1; enable = 1;
    repeat (ACCESS) @(negedge clk);
    we = 0; enable = 0;
    if (ACCESS == 2) @(negedge clk);
  end
endtask
task rd(input [5:0] a, output [7:0] v);
  begin
    address = a; we = 0; enable = 1;
    repeat (ACCESS) @(negedge clk);
    v = dout; enable = 0;
    if (ACCESS == 2) @(negedge clk);
  end
endtask

// ---- what must come ----
reg [7:0] want [0:65535];
integer want_n = 0, i, n, guard, early, lost, seen_full, room_bad = 0, waiting, t;
reg [7:0] v;
task send(input [7:0] b);                       // the program knows that there is room
  begin wr(6'h0b, b); want[want_n] = b; want_n = want_n + 1; rd(6'h08, v); end
endtask
task send_wait(input [7:0] b);                  // a program that waits for bit 0 = 0
  begin
    waiting = want_n - got_n - on_line;         // bytes behind the one on the line
    rd(6'h0d, v);
    while (v[0] !== 1'b0) begin
      seen_full = seen_full + 1;
      waiting = want_n - got_n - on_line;       // one less when a byte left in this read
      if (waiting < SIZE - 1) room_bad = room_bad + 1;
      waiting = SIZE; rd(6'h0d, v);
    end
    if (waiting > SIZE) room_bad = room_bad + 1;
    send(b);
  end
endtask
task drain;                                     // wait for bit 2 = 0
  begin
    guard = 0;
    rd(6'h0d, v);
    while (v[2] !== 1'b0 && guard < 4 * FRAME * (SIZE + 4)) begin rd(6'h0d, v); guard = guard + 1; end
  end
endtask
function same(input dummy);
  begin
    same = got_n == want_n && frame_bad == 0;
    for (n = 0; n < want_n; n = n + 1) if (got[n] !== want[n]) same = 0;
  end
endfunction
task begin_test; begin drain; repeat (3 * CPB) @(negedge clk); got_n = 0; want_n = 0; frame_bad = 0; end endtask

initial begin
  repeat (20) @(negedge clk);
  rd(6'h0d, v); check(v === 8'h00, "0x800D reads 0 when nothing was sent");

  // ---- one byte ----
  begin_test; early = 0;
  send(8'ha5); rd(6'h0d, v);
  check(v === 8'h04, "after one byte: bit 2 is 1, and there is still room");
  while (got_n == 0) begin if (v !== 8'h04) early = early + 1; rd(6'h0d, v); end
  t = now; drain;
  check(early == 0 && now - t <= CPB, "bit 2 is 1 until the stop bit, and not longer");
  check(same(0), "one byte comes out");

  // ---- fill it without a look at bit 0: one byte is on the line, SIZE bytes wait ----
  begin_test;
  if (FRAME > 12 * (SIZE + 4)) begin         // else the line takes a byte in this time
    send(8'h00); repeat (6) @(negedge clk);
    for (i = 1; i <= SIZE; i = i + 1) begin
      rd(6'h0d, v); if (v !== 8'h04) early = early + 1;
      send(i * 7);
    end
    rd(6'h0d, v);
    check(early == 0 && v === 8'h05, "bit 0 is 1 after SIZE bytes behind the one on the line, not before");
    wr(6'h0b, 8'hee); rd(6'h08, v); wr(6'h0b, 8'hef);
    rd(6'h0d, v); check(v === 8'h05, "a byte that is written while bit 0 is 1 changes nothing");
    drain; check(same(0), "all bytes of the full buffer come out in order, the others do not");
  end

  // ---- a program that waits for bit 0 = 0, faster than the line ----
  begin_test; seen_full = 0; longest_gap = 0;
  send_wait(8'h55); while (!on_line) @(negedge clk);
  longest_gap = 0; t = line_start;
  for (i = 0; i < 2 * SIZE + 100; i = i + 1) send_wait($random >> 5);
  drain;
  check(seen_full > 0, "the program had to wait for room");
  check(same(0), "2 x SIZE + 101 random bytes come out in order");
  check(room_bad == 0, "bit 0 is 1 only while SIZE bytes wait");
  check(longest_gap <= 2, "no pause on the line while bytes wait");
  if (longest_gap > 2) $display("INFO: %0d clocks between two bytes", longest_gap);

  // ---- random times, often near empty ----
  begin_test; lost = 0;
  for (i = 0; i < 1500; i = i + 1) begin
    send_wait($random >> 3);
    case ($random & 7)
      0: repeat ({ $random } % (3 * FRAME)) @(negedge clk);
      1, 2: repeat ({ $random } % FRAME) @(negedge clk);
      3: drain;
      default: ;
    endcase
    rd(6'h0d, v);                               // bit 2 is 0 only when all bytes came out
    if (v[2] === 1'b0 && (on_line ? now < line_start + FRAME - 3 : got_n != want_n)) lost = lost + 1;
  end
  drain;
  check(same(0), "1500 bytes at random times come out in order");
  check(lost == 0, "bit 2 is 0 only after the last byte");

  // ---- a byte that is written while the last one leaves ----
  begin_test; lost = 0;
  for (i = -12; i <= 12; i = i + 1) begin
    send(8'h30 + i); while (!on_line) @(negedge clk);
    while (now < line_start + FRAME + i) @(negedge clk);
    send(8'hc0 + i);
    rd(6'h0d, v); if (v !== 8'h04) lost = lost + 1;
    drain; repeat (CPB) @(negedge clk);
    if (got_n != want_n) lost = lost + 1;
  end
  check(lost == 0 && same(0), "a byte written at each clock around the end of the last one is sent once");

  // ---- a write that lasts long, and two writes with one clock between them ----
  begin_test;
  address = 6'h0b; din = 8'h61; we = 1; enable = 1; repeat (3 * FRAME + 5) @(negedge clk);
  we = 0; enable = 0; want[0] = 8'h61; want_n = 1; @(negedge clk);
  wr(6'h0b, 8'h62); want[1] = 8'h62; @(negedge clk); wr(6'h0b, 8'h63); want[2] = 8'h63; want_n = 3;
  @(negedge clk);
  drain; check(same(0), "one byte for each write, also for a long one");
  // two writes at once: 0x800A, 0x800B and 0x800C, as a 32 bit store
  begin_test;
  wr(6'h0a, 8'h01); wr(6'h0b, 8'h64); want[0] = 8'h64; want_n = 1; wr(6'h0c, 8'h02); wr(6'h0d, 8'h03);
  drain; check(same(0), "a store over several registers sends one byte");

  // ---- reset: the bytes that wait go out ----
  begin_test;
  for (i = 0; i < 4 && i < SIZE; i = i + 1) send(8'h41 + i);
  reset = 1; repeat (FRAME) @(negedge clk); reset = 0;
  drain; check(same(0), "a reset of the CPU does not lose a byte");

  if (errors == 0) $display("tb_uart_buffer: ALL TESTS PASSED (%0d checks)", checks);
  else $display("tb_uart_buffer: %0d FAILED (%0d checks)", errors, checks);
  $finish;
end
initial begin #60_000_000; $display("FAIL: timeout"); $finish; end
endmodule
