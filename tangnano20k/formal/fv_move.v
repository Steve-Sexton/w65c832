// MVN and MVP, proved by induction on the number of bytes already moved, so for
// every count from 1 byte to 4 GB.
//
//   f_part = 0  entry: from STATE_FETCH_OP_0 to the loop head
//               (STATE_MOVE_BLOCK_2). Nothing is moved, A, X, Y are kept.
//   f_part = 1  one byte: the loop head with k bytes done (any k <= count - 1)
//               -> the byte is copied, and k + 1 bytes are done at
//                  the loop head again            (f_case = 0)
//                  the next opcode, move complete (f_case = 1, only at k = A0)
//                  this opcode, interrupt waiting (f_case = 2)
//
// With DEBUG_PORT, dbg_stop = 1 ends the move after a byte in the same way as an
// interrupt, so it is one more reason for case 2.
//
// After case 2 the RTI starts the instruction again, with A, X, Y as they are:
// the entry proof shows that the rest of the same move follows.
// k grows by 1 for each byte and stops at A0, so the instruction ends after
// exactly A0 + 1 bytes.
module fv_move (input clk, input irq, input nmi, input stop);

(* anyconst *) wire [7:0] f_op;
(* anyconst *) wire f_part;
(* anyconst *) wire [1:0] f_case;
(* anyconst *) wire f_e16, f_e8, f_m, f_x;

w65c832 dut (
  .raw_clk(clk), .irq(irq), .nmi(nmi),
`ifdef DEBUG_PORT
  .dbg_stop(stop), .dbg_mem_address(24'd0), .dbg_mem_data_in(8'd0), .dbg_mem_write(1'b0),
`endif
  .button_reset(1'b1), .button_halt(1'b1), .button_program_select(1'b1), .button_0(1'b1),
  .sd_card_do(1'b0), .spi_miso_0(1'b0), .spi_miso_1(1'b0), .uart_rx_0(1'b1)
);

(* hierconn *) wire [5:0]  \dut.state ;
(* hierconn *) wire [7:0]  \dut.instruction ;
(* hierconn *) wire [7:0]  \dut.block_source ;
(* hierconn *) wire [31:0] \dut.reg_a ;
(* hierconn *) wire [31:0] \dut.reg_x ;
(* hierconn *) wire [31:0] \dut.reg_y ;
(* hierconn *) wire [15:0] \dut.sp ;
(* hierconn *) wire [15:0] \dut.dr ;
(* hierconn *) wire [15:0] \dut.pc ;
(* hierconn *) wire [7:0]  \dut.pbr ;
(* hierconn *) wire [7:0]  \dut.dbr ;
(* hierconn *) wire [10:0] \dut.flags ;
(* hierconn *) wire        \dut.nmi_pending ;
(* hierconn *) wire        \dut.irq_masked ;
(* hierconn *) wire        \dut.mem_bus_enable ;
(* hierconn *) wire        \dut.mem_write_enable ;
(* hierconn *) wire        \dut.mem_bus_reset ;
(* hierconn *) wire [23:0] \dut.mem_address ;
(* hierconn *) wire [7:0]  \dut.mem_write ;
(* hierconn *) wire [7:0]  \dut.mem_read ;

localparam S_FETCH = 6'd2, S_LOOP = 6'd48;

reg first = 1;
always @(posedge clk) first <= 0;

// Registers when the instruction started, k = bytes done.
(* anyconst *) wire [31:0] a0, x0, y0, k;
(* anyconst *) wire [15:0] i_s, i_d, i_pc;       // i_pc = address of the opcode
(* anyconst *) wire [7:0]  i_dbr, i_pbr, i_p, i_src, i_dst;

wire emu = f_e16 && f_e8;
wire x8 = emu || f_x;
wire x32 = !x8 && !f_e16;                        // the one-byte form (R20)
wire a32 = x32 && !f_m && f_e8;                  // the count is all of A
wire up = f_op == 8'h54;                         // MVN
wire [15:0] len = x32 ? 16'd1 : 16'd3;

function [31:0] step(input [31:0] v, input [31:0] n);
  reg [31:0] t;
  begin
    t = up ? v + n : v - n;
    step = x8 ? { 24'd0, t[7:0] } : x32 ? t : { v[31:16], t[15:0] };
  end
endfunction
function [31:0] count(input [31:0] v, input [31:0] n);
  reg [31:0] t;
  begin
    t = v - n;
    count = a32 ? t : { v[31:16], t[15:0] };
  end
endfunction

wire inv = (!emu || (i_p[5:4] == 2'b11 && i_s[15:8] == 8'h01)) &&
           (!(f_e16 && !f_e8) || (\dut.reg_x [31:16] == 0 && \dut.reg_y [31:16] == 0)) &&
           !\dut.mem_bus_enable && !\dut.mem_write_enable && !\dut.mem_bus_reset ;
wire same = \dut.sp == i_s && \dut.dr == i_d && \dut.pbr == i_pbr &&
            \dut.flags [9:0] == { f_e16, f_e8, i_p };
// The loop head with n bytes done.
function head_regs(input [31:0] n);
  head_regs = \dut.reg_a == count(a0, n) && \dut.reg_x == step(x0, n) && \dut.reg_y == step(y0, n);
endfunction
wire banks = x32 ? \dut.dbr == i_dbr : \dut.dbr == i_dst && \dut.block_source == i_src;

always @* if (first) begin
  assume (inv && same);
  assume (i_p[5] == f_m && i_p[4] == f_x);
  if (f_part == 0) begin
    assume (\dut.state == S_FETCH);
    assume (\dut.reg_a == a0 && \dut.reg_x == x0 && \dut.reg_y == y0);
    assume (\dut.dbr == i_dbr && \dut.pc == i_pc);
    assume (!\dut.nmi_pending && !(irq && !\dut.irq_masked ));
  end else begin
    assume (\dut.irq_masked == i_p[2]);      // the entry proves it
    assume (\dut.state == S_LOOP && \dut.instruction == f_op);
    assume (head_regs(k) && banks && \dut.pc == i_pc + len);
    assume (k <= (a32 ? a0 : { 16'd0, a0[15:0] }));
  end
end

// ---- bus log ----
reg [2:0]  nr = 0;
reg [1:0]  nw = 0;
reg [95:0] ra = 0;
reg [31:0] rd = 0;
reg [23:0] wa = 0;
reg [7:0]  wd = 0;
reg        order = 0;              // the write came after the read
wire rd_now = \dut.mem_bus_enable && !\dut.mem_write_enable ;
wire wr_now = \dut.mem_bus_enable && \dut.mem_write_enable ;
reg [2:0] t = 0;
reg irq_seen = 0;                  // an interrupt waits in the last step of the byte
reg early = 0;
always @(posedge clk) begin
  t <= t + 1;
  irq_seen <= \dut.nmi_pending || (irq && !i_p[2])      // I from before the MVN or MVP
`ifdef DEBUG_PORT
              || stop
`endif
              ;
  if (!first && (\dut.state == S_FETCH || \dut.state == S_LOOP)) early <= 1;
  if (rd_now && nr != 4) begin
    ra[24 * nr +: 24] <= \dut.mem_address ;
    rd[8 * nr +: 8] <= \dut.mem_read ;
  end
  if (rd_now) nr <= nr + 1;
  if (wr_now) begin nw <= nw + 1; wa <= \dut.mem_address ; wd <= \dut.mem_write ; order <= nr == 1; end
end
always @* if (f_part == 0 && nr == 0 && rd_now) assume (\dut.mem_read == f_op);

// ---- end of the entry ----
wire [15:0] pc1 = i_pc + 16'd1, pc2 = i_pc + 16'd2;
wire [31:0] x_in = x8 ? { 24'd0, x0[7:0] } : x0;
wire [31:0] y_in = x8 ? { 24'd0, y0[7:0] } : y0;
wire entry_ok =
  \dut.state == S_LOOP && !early && inv && same && \dut.instruction == f_op &&
  \dut.reg_a == a0 && \dut.reg_x == x_in && \dut.reg_y == y_in &&
  \dut.irq_masked == i_p[2] && \dut.pc == i_pc + len && nw == 0 &&
  (x32 ? nr == 1 && ra == { 72'd0, i_pbr, i_pc } && \dut.dbr == i_dbr
       : nr == 3 && ra == { 24'd0, i_pbr, pc2, i_pbr, pc1, i_pbr, i_pc } &&
         \dut.dbr == rd[15:8] && \dut.block_source == rd[23:16]);

// ---- end of one byte ----
wire [31:0] xk = step(x0, k), yk = step(y0, k);
wire last = k == (a32 ? a0 : { 16'd0, a0[15:0] });
wire [1:0] g_case = last ? 2'd1 : irq_seen ? 2'd2 : 2'd0;
wire byte_ok =
  !early && inv && same && \dut.irq_masked == i_p[2] && head_regs(k + 1) && banks &&
  nr == 1 && nw == 1 && order &&
  ra == { 72'd0, x32 ? xk[23:0] : { i_src, xk[15:0] } } &&
  wa == (x32 ? yk[23:0] : { i_dst, yk[15:0] }) && wd == rd[7:0] &&
  (g_case == 0 ? \dut.state == S_LOOP && \dut.pc == i_pc + len && \dut.instruction == f_op :
   g_case == 1 ? \dut.state == S_FETCH && \dut.pc == i_pc + len :
                 \dut.state == S_FETCH && \dut.pc == i_pc);

always @* if (f_part == 1 && t == 4) assume (f_case == g_case);   // --presat: each case can happen
always @* begin
  a_result: assert (f_part ? byte_ok : entry_ok);
end

endmodule
