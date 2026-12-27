// W65C832 FPGA Soft Processor
// License: MIT
//
// Multiplier: 32 x 32 bits give 64 bits, no sign. peripherals.v uses it when the define
// MULTIPLIER is set.
//
//   register  0 to 3    operand A, low byte first, read and write
//             4 to 7    operand B, low byte first, read and write
//             8 to 15   product, low byte first, read only
//
// There is no start and no busy bit. The product always follows the operands: a write in
// clock n is in the product from clock n + 3 on. So a read of the product must not begin
// before the third clock after the one in which the write began. A bus with two clocks for
// an access and one clock after it always does this.
//
// There are two versions with the same rule:
//   without a define     made of LUTs. For all FPGAs. The tools check its time
//   MULTIPLIER_BLOCK     one multiplier block of the Gowin FPGA (MULT36X36). About 1,900 LUTs less.
//                        nextpnr does not check the time from a and b through the block to product.
//                        A read that obeys the rule above gives this path two clocks: 29.6 ns at
//                        67.5 MHz. On the board one clock was enough (docs/testing.md, dsptest)
module multiplier
(
  input            clk,
  input            reset,         // sets the operands to 0
  input            write,
  input      [3:0] address,
  input      [7:0] data_in,
  output     [7:0] data_out       // of address, in the same clock
);

reg [31:0] a = 0;
reg [31:0] b = 0;

always @(posedge clk)
  if (reset) begin
    a <= 0;
    b <= 0;
  end else if (write)
    case (address)
      0: a[7:0]   <= data_in;
      1: a[15:8]  <= data_in;
      2: a[23:16] <= data_in;
      3: a[31:24] <= data_in;
      4: b[7:0]   <= data_in;
      5: b[15:8]  <= data_in;
      6: b[23:16] <= data_in;
      7: b[31:24] <= data_in;
    endcase

`ifdef MULTIPLIER_BLOCK

// Only a, b and product are at this path, and no other logic. In the clock after a write product
// can have any value. One clock later it takes the right one, still before the first read.
reg [63:0] product = 0;
always @(posedge clk) product <= a * b;

`else

// a times 2, 4 and 8 bits. Each sum has room for its largest value.
function [33:0] times_2(input [31:0] a, input [1:0] b);
  times_2 = { 2'd0, b[0] ? a : 32'd0 } + { 1'd0, b[1] ? a : 32'd0, 1'd0 };
endfunction

function [35:0] times_4(input [31:0] a, input [3:0] b);
  times_4 = { 2'd0, times_2(a, b[1:0]) } + { times_2(a, b[3:2]), 2'd0 };
endfunction

function [39:0] times_8(input [31:0] a, input [7:0] b);
  times_8 = { 4'd0, times_4(a, b[3:0]) } + { times_4(a, b[7:4]), 4'd0 };
endfunction

// First a times each byte of b, then the sum of the four.
reg [39:0] part_0 = 0;
reg [39:0] part_1 = 0;
reg [39:0] part_2 = 0;
reg [39:0] part_3 = 0;
reg [63:0] product = 0;

always @(posedge clk) begin
  part_0 <= times_8(a, b[7:0]);
  part_1 <= times_8(a, b[15:8]);
  part_2 <= times_8(a, b[23:16]);
  part_3 <= times_8(a, b[31:24]);
  product <= { 24'd0, part_0 } + { 16'd0, part_1, 8'd0 } + { 8'd0, part_2, 16'd0 } + { part_3, 24'd0 };
end

`endif

wire [31:0] word = address[3] ? (address[2] ? product[63:32] : product[31:0]) : address[2] ? b : a;
assign data_out = address[1] ? (address[0] ? word[31:24] : word[23:16]) : address[0] ? word[15:8] : word[7:0];

endmodule
