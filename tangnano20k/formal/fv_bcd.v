// The decimal rules of spec65832.v against plain arithmetic. For valid BCD
// operands (and for no others) a decimal sum has a value:
//   ADC: a + m + C       = result + 10^digits * carry
//   SBC: a - m - (1 - C) = result - 10^digits * borrow, C = no borrow
// and the result is valid BCD. The check is the school method: one equation for
// each digit, with a carry of 0 or 1 to the next. The weighted sum of these
// equations is the statement above.
module fv_bcd (input clk);
(* anyconst *) wire f_e16, f_e8;               // M = 0: 16 bits or 32 bits; emulation: 8 bits
(* anyconst *) wire f_sub;
(* anyconst *) wire [31:0] a, m;
(* anyconst *) wire c;

wire [2:0] w = f_e16 && f_e8 ? 1 : f_e8 ? 4 : 2;
wire [7:0] op = f_sub ? 8'he9 : 8'h69;
wire [7:0] p = { 2'b00, {2{f_e16 && f_e8}}, 3'b100, c };
wire [31:0] r;
wire [7:0] o_p;
spec65832 spec (.kind(2'd0), .e16(f_e16), .e8(f_e8), .p(p), .a(a), .x_raw(0), .y_raw(0), .s(16'h01ff), .d(0),
  .pc(0), .dbr(0), .pbr(0), .rd({ 32'd0, m, op }), .o_a(r), .o_p(o_p));

function [3:0] dig(input [31:0] v, input integer i);
  dig = v >> (4 * i);
endfunction

integer i;
reg valid, good;
reg cy;                                        // decimal carry or borrow into digit i
reg [5:0] t;
always @* begin
  valid = 1; good = 1;
  cy = f_sub ? !c : c;
  for (i = 0; i < 8; i = i + 1)
    if (i < 2 * w) begin
      if (dig(a, i) > 9 || dig(m, i) > 9) valid = 0;
      if (dig(r, i) > 9) good = 0;
      // digit equation: a_i +- m_i +- cy = r_i +- 10 * cy'
      if (!f_sub) begin
        t = dig(a, i) + dig(m, i) + cy;
        cy = t > 9;
        if (dig(r, i) + (cy ? 6'd10 : 6'd0) != t) good = 0;
      end else begin
        t = dig(m, i) + cy;
        cy = dig(a, i) < t;
        if (dig(r, i) + t != dig(a, i) + (cy ? 6'd10 : 6'd0)) good = 0;
      end
    end
  if (o_p[0] != (f_sub ? !cy : cy)) good = 0;
end
always @* begin
  assume (valid);
  a_result: assert (good);
end
endmodule
