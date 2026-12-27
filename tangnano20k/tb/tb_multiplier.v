// tb_multiplier: the multiplier, src/peripherals.v with the define MULTIPLIER. The bench reads
// and writes 0x8020 to 0x802F as a CPU does. run_cpu_tests.py makes the file with the operands
// and the right products (Python): edge values with each other, then random ones.
//   - Operands in pieces of 1, 2 and 4 bytes, low byte first (store) and high byte first
//     (the write of a read-modify-write).
//   - The product is read as soon as a CPU can do it, in pieces of 1, 2 and 4 bytes.
//   - With the define MULTIPLIER_BLOCK: at each read of the product, a and b have not changed for the
//     two clocks before product took its value. The simulation has no delay there, and nextpnr does not
//     check this path, so only this check sees a path with one clock.
// ACCESS = 2: an access lasts two clocks and one clock without an access follows (the CPU
// in src). ACCESS = 1: one clock, and the next access follows at once. Then the bench reads the
// opcode and one address byte of the next instruction before it reads the product.
`timescale 1ns/1ps
module tb_multiplier;
parameter ACCESS = 2;
parameter COUNT = 1;                    // lines in the file

reg clk = 0;
always #5 clk = ~clk;
reg enable = 0, we = 0, reset = 0;
reg [5:0] address = 0;
reg [7:0] din = 0;
wire [7:0] dout;

peripherals #(.UART_CLKS_PER_BIT(16)) dut (
  .enable(enable), .address(address), .data_in(din), .data_out(dout), .write_enable(we),
  .clk(clk), .raw_clk(clk), .button_0(1'b1), .spi_miso_0(1'b1), .spi_miso_1(1'b1),
  .uart_rx_0(1'b1), .load_count(8'h00), .reset(reset));

reg watch = 1;
`ifdef MULTIPLIER_BLOCK
// The operands of the last clocks. product now is the one of now_1.
reg [63:0] now_1 = 0, now_2 = 0;
integer reads = 0, too_early = 0;
always @(posedge clk) begin
  if (enable && !we && address[5:3] == 3'b101 && !reset && watch) begin
    reads = reads + 1;
    if (now_1 !== now_2 || dut.multiplier_0.product !== { 32'd0, now_1[63:32] } * now_1[31:0]) too_early = too_early + 1;
  end
  now_1 <= { dut.multiplier_0.a, dut.multiplier_0.b };
  now_2 <= now_1;
end
`endif

integer errors = 0, checks = 0;
task check(input cond, input [8*100-1:0] what);
  begin
    checks = checks + 1;
    if (cond) $display("PASS: %0s", what);
    else begin $display("FAIL: %0s", what); errors = errors + 1; end
  end
endtask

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
reg [7:0] byte_in;
task fetch;                             // the CPU reads its next instruction, at another address
  if (ACCESS == 1) begin address = 6'h38; enable = 0; repeat (2) @(negedge clk); end
endtask

// size bytes at a: low byte first, or high byte first.
integer n;
task store(input [5:0] a, input [31:0] v, input integer size, input high_first);
  for (n = 0; n < size; n = n + 1)
    if (high_first) wr(a + size - 1 - n, v[8 * (size - 1 - n) +: 8]); else wr(a + n, v[8 * n +: 8]);
endtask
// count bytes at a, in instructions of size bytes. At first: no other access before it.
reg [63:0] got;
integer m;
task load(input [5:0] a, input integer count, input integer size);
  begin
    got = 0;
    for (m = 0; m < count; m = m + 1) begin
      if (m % size == 0) fetch;
      rd(a + m, byte_in); got[8 * m +: 8] = byte_in;
    end
  end
endtask
task operand(input [5:0] a, input [31:0] v, input integer size, input high_first);
  integer k;
  for (k = 0; k < 4; k = k + size) store(a + k, v >> 8 * k, size, high_first);
endtask

reg [127:0] vectors [0:COUNT-1];
reg [31:0] a, b, old_a, old_b;
reg [63:0] p, want;
integer i, k, bad, bad_back, size;
reg [7:0] c;

initial begin
  $readmemh("multiplier.txt", vectors);
  repeat (4) @(negedge clk);
  load(6'h20, 8, 4); want = got; load(6'h28, 8, 4);
  check(want === 0 && got === 0, "after power-up the operands and the product are 0");

  // ---- each vector, with each size and order ----
  bad = 0; bad_back = 0;
  for (i = 0; i < COUNT; i = i + 1) begin
    { a, b, p } = vectors[i];
    size = 1 << i % 3;
    if (i / 3 & 1) begin operand(6'h24, b, size, i / 6 & 1); operand(6'h20, a, size, i / 12 & 1); end
    else begin operand(6'h20, a, size, i / 6 & 1); operand(6'h24, b, size, i / 12 & 1); end
    load(6'h28, 8, 1 << i / 24 % 3);
    if (got !== p) begin
      bad = bad + 1;
      if (bad < 4) $display("INFO: %h x %h = %h, not %h", a, b, got, p);
    end
    if (i % 8 == 0) begin load(6'h20, 8, 4); if (got !== { b, a }) bad_back = bad_back + 1; end
  end
  check(bad == 0, "the product is right for all operands, sizes and orders");
  check(bad_back == 0, "the operands read back");
  $display("INFO: %0d multiplications", COUNT);

  // ---- one byte changes, and a read-modify-write ----
  bad = 0;
  for (i = 0; i < 400; i = i + 1) begin
    c = $random >> 7; k = i & 7;
    { b, a } = { b, a } & ~(64'hff << 8 * k) | { 56'd0, c } << 8 * k;
    wr(6'h20 + k, c); load(6'h28, 8, 4);
    if (got !== { 32'd0, a } * b) bad = bad + 1;
  end
  check(bad == 0, "the product follows each single byte");
  bad = 0;
  for (i = 0; i < 40; i = i + 1) begin          // asl of 32 bits: read low first, write high first
    load(6'h20, 4, 4); a = got << 1; store(6'h20, a, 4, 1);
    load(6'h28, 8, 4); if (got !== { 32'd0, a } * b) bad = bad + 1;
    if (a == 0) begin a = 32'hdeadbeef; store(6'h20, a, 4, 0); end
  end
  check(bad == 0, "a read-modify-write of an operand");

  // ---- a read that comes too early does no harm ----
  bad = 0; watch = 0;
  for (i = 0; i < 64; i = i + 1) begin
    a = $random; b = $random; store(6'h20, a, 4, 0); store(6'h24, b, 4, 0);
    if (ACCESS == 1) begin repeat (i & 3) rd(6'h28 + i / 4 % 8, byte_in); end
    load(6'h28, 8, 4); if (got !== { 32'd0, a } * b) bad = bad + 1;
  end
  check(bad == 0, "a read in the clocks after a write changes nothing");
  watch = 1;

  // ---- an interrupt between any two bytes: save the operands, multiply, restore ----
  bad = 0;
  for (i = 0; i < 48; i = i + 1) begin
    a = $random; b = $random; want = { 32'd0, a } * b;
    store(6'h20, a, 4, 0); store(6'h24, b, 4, 0); fetch; p = 0;
    for (k = 0; k <= 8; k = k + 1) begin
      if (k == i % 9) begin
        load(6'h20, 8, 4); { old_b, old_a } = got;
        store(6'h20, 32'h01234567 * i, 4, 0); store(6'h24, 32'hfedcba98 + i, 4, 0);
        load(6'h28, 8, 4); if (got !== { 32'd0, 32'h01234567 * i } * (32'hfedcba98 + i)) bad = bad + 1;
        store(6'h24, old_b, 4, 0); store(6'h20, old_a, 4, 0); fetch;
      end
      if (k < 8) begin rd(6'h28 + k, byte_in); p[8 * k +: 8] = byte_in; end
    end
    if (p !== want) bad = bad + 1;
  end
  check(bad == 0, "a handler that restores the operands also restores the product");

  // ---- other addresses ----
  a = 32'h89abcdef; b = 32'hfedcba97; store(6'h20, a, 4, 0); store(6'h24, b, 4, 0); bad = 0;
  for (i = 0; i < 64; i = i + 1) if (i < 32 || i > 39) begin
    wr(i, 8'h5a);
    load(6'h20, 8, 4); if (got !== { b, a }) bad = bad + 1;
    load(6'h28, 8, 4); if (got !== { 32'd0, a } * b) bad = bad + 1;
  end
  check(bad == 0, "a write to another address, or to the product, changes nothing");
  wr(6'h08, 8'hc3); load(6'h28, 8, 4); rd(6'h08, byte_in);
  check(byte_in === 8'hc3, "the other registers still read back");

  // ---- reset ----
  reset = 1; repeat (3) @(negedge clk); reset = 0; @(negedge clk);
  load(6'h20, 8, 4); want = got; load(6'h28, 8, 4);
  check(want === 0 && got === 0, "a reset sets the operands to 0");

`ifdef MULTIPLIER_BLOCK
  check(reads > 0 && too_early == 0, "the path through the multiplier block has two clocks before each read");
`endif

  if (errors == 0) $display("tb_multiplier: ALL TESTS PASSED (%0d checks)", checks);
  else $display("tb_multiplier: %0d FAILED (%0d checks)", errors, checks);
  $finish;
end
initial begin #60_000_000; $display("FAIL: timeout"); $finish; end
endmodule
