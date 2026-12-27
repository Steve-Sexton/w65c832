// multiplier: the operands read back, and the product is that of the operands two clocks
// before. fv_peripherals.vh proves that a read of the product comes late enough for that.
//
// The product here is the sum of A times each byte of B, in its place. That times_8 of the
// source is A times a byte is proven in fv_times_8.vh, once for all four. The simulation compares
// with the operator * of the simulator.
//
// With MULTIPLIER_BLOCK the product is that of the operands one clock before, by the operator * of
// the source. The FPGA needs two clocks for it: fv_peripherals.vh proves that the operands are
// the same in both clocks before a read of the product.
reg [31:0] f_a = 0, f_b = 0;                // the operands that were written
reg [31:0] f_a1 = 0, f_b1 = 0;              // the operands one clock before
reg [31:0] f_a2 = 0, f_b2 = 0;              // two clocks before
wire [4:0] f_bit = { address[1:0], 3'd0 };
always @(posedge clk) begin
  if (reset) begin f_a <= 0; f_b <= 0; end
  else if (write && !address[3]) begin
    if (address[2]) f_b[f_bit +: 8] <= data_in; else f_a[f_bit +: 8] <= data_in;
  end
  { f_a1, f_b1, f_a2, f_b2 } <= { a, b, f_a1, f_b1 };
end

function [63:0] f_sum(input [39:0] p0, input [39:0] p1, input [39:0] p2, input [39:0] p3);
  f_sum = { 24'd0, p0 } + { 16'd0, p1, 8'd0 } + { 8'd0, p2, 16'd0 } + { p3, 24'd0 };
endfunction
`ifdef MULTIPLIER_BLOCK
wire [63:0] f_product = { 32'd0, f_a1 } * { 32'd0, f_b1 };
`elsif FV_SIM
wire [63:0] f_product = { 32'd0, f_a2 } * { 32'd0, f_b2 };
`else
wire [63:0] f_product = f_sum(times_8(f_a2, f_b2[7:0]), times_8(f_a2, f_b2[15:8]),
                              times_8(f_a2, f_b2[23:16]), times_8(f_a2, f_b2[31:24]));
`endif
wire [31:0] f_word = address[2] ? f_product[63:32] : f_product[31:0];
wire [31:0] f_operand = address[2] ? f_b : f_a;

`ALWAYS(clk) begin
  // ---- properties ----
  if (!address[3]) `PROVE(P_mul_operands_read_back, data_out == f_operand[f_bit +: 8])
  if (address[3]) `PROVE(P_mul_product, data_out == f_word[f_bit +: 8])
  `COVER(mul_large_product, address[3] && f_product[63:60] == 4'hf)
  `COVER(mul_reset, reset && f_product != 0)
  `COVER(mul_write_after_change, a != f_a1 && write && !address[3])
  // ---- relations for the induction ----
  `LINK(L_mul_operands, a == f_a && b == f_b)
`ifdef MULTIPLIER_BLOCK
`elsif FV_SIM
`else
  `LINK(L_mul_parts, part_0 == times_8(f_a1, f_b1[7:0]) && part_1 == times_8(f_a1, f_b1[15:8]) &&
                     part_2 == times_8(f_a1, f_b1[23:16]) && part_3 == times_8(f_a1, f_b1[31:24]))
`endif
  `LINK(L_mul_sum, product == f_product)
end

// for fv_peripherals.vh
wire [63:0] s_product = product, s_operands = { f_b2, f_a2 }, s_operands_1 = { f_b1, f_a1 }, s_operands_0 = { b, a };
