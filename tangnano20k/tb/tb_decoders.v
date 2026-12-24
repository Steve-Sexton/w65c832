// tb_decoders: src/reg_mode.v (all 16 inputs) and src/addressing_mode.v (all
// 256 opcodes) against tables written from README.md.
//
// addressing_mode: the README gives, for each cc, a table of bbb -> addressing
// mode. Blank rows are "none". For cc = 10 the README's source page
// (llx.com/Neil/a2/opcodes.html) adds: STX and LDX use zp,Y in place of zp,X,
// and LDX uses abs,Y in place of abs,X. extra_bytes is checked for the modes
// that take an address from the instruction (operand bytes: direct page and
// stack 1, absolute 2, long 3, as the README byte counts say). The README gives
// no operand count for immediate, accumulator and blank rows: not checked.
// The mode code numbers come from src/addressing_mode.vinc.
`timescale 1ns/1ps
module tb_decoders;
integer errors = 0, checks = 0;
task check(input cond, input [8*100-1:0] what);
  begin
    checks = checks + 1;
    if (cond) $display("PASS: %0s", what);
    else begin $display("FAIL: %0s", what); errors = errors + 1; end
  end
endtask

localparam NONE = 7, IMM = 1, ZP = 2, ABS = 2, INDX = 3, INDY = 4, ZPX = 5, ABSX = 5, ABSY = 6, ACC = 7,
           SR = 9, SRIY = 10, DPI = 12, LONGI = 12, LONGIY = 4;

reg e16, e8, m, x;
wire [2:0] size_m, size_x;
reg_mode rm (.e16(e16), .e8(e8), .m(m), .x(x), .size_m(size_m), .size_x(size_x));

reg [7:0] op;
wire [3:0] mode;
wire [2:0] extra;
addressing_mode am (.cc(op[1:0]), .bbb(op[4:2]), .aaa(op[7:5]), .mode(mode), .extra_bytes(extra));

// README table: { A bytes, X/Y bytes } for { E16, E8, M, X }.
function [5:0] sizes(input [3:0] s);
  case (s)
    4'b0000: sizes = { 3'd2, 3'd4 };
    4'b0001: sizes = { 3'd2, 3'd1 };
    4'b0010: sizes = { 3'd1, 3'd4 };
    4'b0011: sizes = { 3'd1, 3'd1 };
    4'b0100: sizes = { 3'd4, 3'd4 };
    4'b0101: sizes = { 3'd4, 3'd1 };
    4'b0110: sizes = { 3'd1, 3'd4 };
    4'b0111: sizes = { 3'd1, 3'd1 };
    4'b1000: sizes = { 3'd2, 3'd2 };
    4'b1001: sizes = { 3'd2, 3'd1 };
    4'b1010: sizes = { 3'd1, 3'd2 };
    4'b1011: sizes = { 3'd1, 3'd1 };
    default: sizes = { 3'd1, 3'd1 };          // 1 1 x x: W65C02 emulation, 8 / 8
  endcase
endfunction

reg [3:0] want_mode;
integer want_extra;                            // -1 = README gives none
task expect_of(input [7:0] o);
  reg [1:0] cc; reg [2:0] bbb, aaa;
  begin
    { aaa, bbb, cc } = o;
    want_extra = -1;
    case (cc)
      2'b00: case (bbb)
        0: want_mode = IMM;
        1: begin want_mode = ZP; want_extra = 1; end
        3: begin want_mode = ABS; want_extra = 2; end
        // TRB zp ($14) and TRB abs ($1C), STZ abs ($9C) are listed by name, not indexed
        5: begin want_mode = (aaa == 0) ? ZP : ZPX; want_extra = 1; end
        7: begin want_mode = (aaa == 0 || aaa == 4) ? ABS : ABSX; want_extra = 2; end
        default: want_mode = NONE;
      endcase
      2'b01: case (bbb)
        0: begin want_mode = INDX; want_extra = 1; end
        1: begin want_mode = ZP; want_extra = 1; end
        2: want_mode = IMM;
        3: begin want_mode = ABS; want_extra = 2; end
        4: begin want_mode = INDY; want_extra = 1; end
        5: begin want_mode = ZPX; want_extra = 1; end
        6: begin want_mode = ABSY; want_extra = 2; end
        7: begin want_mode = ABSX; want_extra = 2; end
      endcase
      2'b10: case (bbb)
        0: want_mode = IMM;
        1: begin want_mode = ZP; want_extra = 1; end
        2: want_mode = ACC;
        3: begin want_mode = ABS; want_extra = 2; end
        4: begin want_mode = DPI; want_extra = 1; end
        5: begin want_mode = (aaa == 4 || aaa == 5) ? ABSY : ZPX; want_extra = 1; end   // STX/LDX zp,Y
        7: begin want_mode = (aaa == 5) ? ABSY : ABSX; want_extra = 2; end              // LDX abs,Y
        default: want_mode = NONE;
      endcase
      2'b11: case (bbb)
        0: begin want_mode = SR; want_extra = 1; end
        1: begin want_mode = LONGI; want_extra = 1; end
        3: begin want_mode = ABS; want_extra = 3; end
        4: begin want_mode = SRIY; want_extra = 1; end
        5: begin want_mode = LONGIY; want_extra = 1; end
        7: begin want_mode = ABSX; want_extra = 3; end
        default: want_mode = NONE;
      endcase
    endcase
  end
endtask

integer i, bad, bad_mode, bad_extra, c, bb;
reg [8*100-1:0] label;

initial begin
  bad = 0;
  for (i = 0; i < 16; i = i + 1) begin
    { e16, e8, m, x } = i; #1;
    if ({ size_m, size_x } !== sizes(i)) begin
      bad = bad + 1;
      $display("INFO: E16 E8 M X = %b: A %0d X %0d bytes", i[3:0], size_m, size_x);
    end
  end
  check(bad == 0, "reg_mode: all 16 E16/E8/M/X inputs give the README sizes");

  for (c = 0; c < 4; c = c + 1) begin
    for (bb = 0; bb < 8; bb = bb + 1) begin
      bad_mode = 0; bad_extra = 0;
      for (i = 0; i < 8; i = i + 1) begin
        op = { i[2:0], bb[2:0], c[1:0] }; #1;
        expect_of(op);
        if (mode !== want_mode) begin
          bad_mode = bad_mode + 1;
          $display("INFO: opcode %02x: mode %0d, README %0d", op, mode, want_mode);
        end
        if (want_extra >= 0 && extra !== want_extra) begin
          bad_extra = bad_extra + 1;
          $display("INFO: opcode %02x: extra_bytes %0d, README %0d", op, extra, want_extra);
        end
      end
      $sformat(label, "addressing_mode: cc=%0d bbb=%0d mode, all 8 aaa", c, bb);
      check(bad_mode == 0, label);
      $sformat(label, "addressing_mode: cc=%0d bbb=%0d extra_bytes, all 8 aaa", c, bb);
      check(bad_extra == 0, label);
    end
  end
  if (errors == 0) $display("tb_decoders: ALL TESTS PASSED (%0d checks)", checks);
  else $display("tb_decoders: %0d FAILED (%0d checks)", errors, checks);
  $finish;
end
endmodule
