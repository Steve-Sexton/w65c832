// One instruction, or one IRQ/NMI entry, from any legal state at
// STATE_FETCH_OP_0 to the next STATE_FETCH_OP_0.
//
// The bus model says that all addresses are fast, so one clock is one CPU step, as
// for a program in RAM or ROM. The result is also right with wait clocks and bus halts:
// fv_step.v proves that they change no register, and fv_wait.v that the step after them is the
// same as without them, if it reads the same byte. For each task run.py replaces the f_*
// constants by numbers, and gives the state and the mode flags as start values.
module fv_insn (input clk, input irq, input nmi);

(* hierconn *) wire [7:0] \dut.memory_bus_0.f_op ;
(* hierconn *) wire \dut.memory_bus_0.f_fixed ;
wire [7:0] f_op = \dut.memory_bus_0.f_op ;        // the first byte that the core reads
(* anyconst *) wire [1:0] f_kind;       // 0 = instruction, 1 = IRQ, 2 = NMI
(* anyconst *) wire f_e16, f_e8, f_m, f_x;
(* anyconst *) wire [5:0] f_depth;      // CPU steps of the instruction

reg first = 1;
always @(posedge clk) first <= 0;

// What the core has to take at this boundary: NMI first, IRQ only if it is not
// masked (irq_masked = I with the delay of CLI, SEI, PLP, REP and SEP).
// f_kind = 1: irq = 1 (and irq_masked = 0, below). f_kind = 0: irq = 0, or
// irq = 1 and masked. After the first clock irq and nmi are free.
(* hierconn *) wire \dut.irq_masked ;
(* hierconn *) wire [10:0] \dut.flags ;
wire irq_in = !first ? irq : f_kind == 1 ? 1'b1 : f_kind == 0 ? irq && \dut.irq_masked : irq;

w65c832 dut (
  .raw_clk(clk), .irq(irq_in), .nmi(nmi),
  .button_reset(1'b1), .button_halt(1'b1), .button_program_select(1'b1), .button_0(1'b1),
  .sd_card_do(1'b0), .spi_miso_0(1'b0), .spi_miso_1(1'b0), .uart_rx_0(1'b1)
);

// Signals of the core, connected by "flatten" (attribute hierconn).
(* hierconn *) wire [5:0]  \dut.state ;
(* hierconn *) wire [31:0] \dut.reg_a ;
(* hierconn *) wire [31:0] \dut.reg_x ;
(* hierconn *) wire [31:0] \dut.reg_y ;
(* hierconn *) wire [15:0] \dut.sp ;
(* hierconn *) wire [15:0] \dut.dr ;
(* hierconn *) wire [15:0] \dut.pc ;
(* hierconn *) wire [7:0]  \dut.pbr ;
(* hierconn *) wire [7:0]  \dut.dbr ;
(* hierconn *) wire        \dut.nmi_pending ;
(* hierconn *) wire        \dut.mem_bus_enable ;
(* hierconn *) wire        \dut.mem_write_enable ;
(* hierconn *) wire        \dut.mem_bus_reset ;
(* hierconn *) wire [23:0] \dut.mem_address ;
(* hierconn *) wire [7:0]  \dut.mem_write ;
(* hierconn *) wire [7:0]  \dut.mem_read ;
(* hierconn *) wire        \dut.mem_bus_halted ;

localparam S_FETCH = 6'd2, S_DECODE = 6'd4, S_HALTED = 6'd63;

// ---- the state before the instruction ----
reg [31:0] q_a, q_x, q_y;
reg [15:0] q_s, q_d, q_pc;
reg [7:0]  q_dbr, q_pbr, q_p;
always @(posedge clk) if (first) begin
  q_a <= \dut.reg_a ; q_x <= \dut.reg_x ; q_y <= \dut.reg_y ;
  q_s <= \dut.sp ; q_d <= \dut.dr ; q_pc <= \dut.pc ;
  q_dbr <= \dut.dbr ; q_pbr <= \dut.pbr ; q_p <= \dut.flags [7:0];
end

// The invariant of STATE_FETCH_OP_0: emulation mode has M = X = 1 and S in
// page 1, 65816 mode has X[31:16] = Y[31:16] = 0, and the bus is idle. Every task proves it again at its end
// (bit 13 of cmp), and fv_step.v proves that reset makes it true. Nothing is
// assumed about irq_masked and I: all four pairs are possible (CLI, SEI).
wire inv = (!(\dut.flags [9] && \dut.flags [8]) ||
            (\dut.flags [5:4] == 2'b11 && \dut.sp [15:8] == 8'h01)) &&
           (\dut.flags [9:8] != 2'b10 || (\dut.reg_x [31:16] == 0 && \dut.reg_y [31:16] == 0)) &&
           !\dut.mem_bus_enable && !\dut.mem_write_enable && !\dut.mem_bus_reset ;

always @* if (first) begin
  assume (\dut.state == S_FETCH);
  assume (inv);
  assume (\dut.flags [9:8] == { f_e16, f_e8 } && \dut.flags [5:4] == { f_m, f_x });
  assume (\dut.memory_bus_0.f_fixed == (f_kind == 0));
  assume (\dut.nmi_pending == (f_kind == 2));
  if (f_kind == 1) assume (!\dut.irq_masked );
end

// ---- the bus log ----
reg [3:0]   nr = 0;
reg [2:0]   nw = 0;
reg [215:0] ra = 0;
reg [71:0]  rd = 0;
reg [95:0]  wa = 0;
reg [31:0]  wd = 0;
reg [3:0]   nr_w = 0;              // reads done when the first write came
reg         mixed = 0;             // a write came after a read that came after a write
reg         over = 0;              // more accesses than the log can hold
wire rd_now = \dut.mem_bus_enable && !\dut.mem_write_enable ;
wire wr_now = \dut.mem_bus_enable && \dut.mem_write_enable ;

always @(posedge clk) begin
  if (rd_now) begin
    if (nr == 9) over <= 1;
    else begin
      ra[24 * nr +: 24] <= \dut.mem_address ;
      rd[8 * nr +: 8] <= \dut.mem_read ;
      nr <= nr + 1;
    end
  end
  if (wr_now) begin
    if (nw == 4) over <= 1;
    else begin
      wa[24 * nw +: 24] <= \dut.mem_address ;
      wd[8 * nw +: 8] <= \dut.mem_write ;
      nw <= nw + 1;
    end
    if (nw == 0) nr_w <= nr;
    else if (nr_w != nr) mixed <= 1;
  end
end

// ---- the specification ----
wire [3:0] s_nr, s_nrb;
wire [215:0] s_ra;
wire [2:0] s_nw;
wire [95:0] s_wa;
wire [31:0] s_wd, s_a, s_x, s_y;
wire s_e16, s_e8, s_mask;
wire [7:0] s_p, s_dbr, s_pbr;
wire [15:0] s_s, s_d, s_pc;

spec65832 spec (
  .kind(f_kind), .e16(f_e16), .e8(f_e8), .p(q_p), .a(q_a), .x_raw(q_x), .y_raw(q_y),
  .s(q_s), .d(q_d), .pc(q_pc), .dbr(q_dbr), .pbr(q_pbr), .rd(rd),
  .nr(s_nr), .nrb(s_nrb), .ra(s_ra), .nw(s_nw), .wa(s_wa), .wd(s_wd),
  .o_e16(s_e16), .o_e8(s_e8), .o_p(s_p), .o_a(s_a), .o_x(s_x), .o_y(s_y),
  .o_s(s_s), .o_d(s_d), .o_pc(s_pc), .o_dbr(s_dbr), .o_pbr(s_pbr), .o_mask(s_mask)
);

// X and Y as the program sees them: with X = 1 the core clears bits 31:8 in
// STATE_FETCH_OP_0, and nothing reads them before that.
wire g_x8 = \dut.flags [4];
wire [31:0] g_x = g_x8 ? { 24'd0, \dut.reg_x [7:0] } : \dut.reg_x ;
wire [31:0] g_y = g_x8 ? { 24'd0, \dut.reg_y [7:0] } : \dut.reg_y ;

wire [14:0] cmp = {
  \dut.irq_masked != s_mask,                                        // 14
  over || mixed || !inv,                                           // 13
  nw != 0 && nr_w != s_nrb,                                        // 12 order of reads and writes
  nr != s_nr || ra != s_ra,                                        // 11 reads
  nw != s_nw || wa != s_wa || wd != s_wd,                          // 10 writes
  \dut.flags [9:8] != { s_e16, s_e8 },                             // 9
  \dut.flags [7:0] != s_p,                                         // 8
  \dut.reg_a != s_a, g_x != s_x, g_y != s_y,                       // 7 6 5
  \dut.sp != s_s, \dut.dr != s_d,                                  // 4 3
  \dut.pc != s_pc, \dut.dbr != s_dbr, \dut.pbr != s_pbr            // 2 1 0
};

// The core came back to STATE_FETCH_OP_0 (or was there, for WAI) before now.
reg early = 0;
reg woken = 0;
always @(posedge clk) begin
  if (!first && \dut.state == S_FETCH) early <= 1;
  if (\dut.state == S_DECODE && (irq_in || \dut.nmi_pending )) woken <= 1;
end

wire is_wai = f_kind == 0 && f_op == 8'hcb;
wire is_stp = f_kind == 0 && f_op == 8'hdb;
wire at_fetch = !first && \dut.state == S_FETCH && !early;

// WAI: up to the last step it waits in DECODE with nothing changed, or a
// request came and it was back at FETCH one step later, with nothing changed.
// Any waiting time: lemmas 14 and 15 of fv_step.v.
reg wai_good = 0;
always @(posedge clk) if (at_fetch) wai_good <= woken && cmp == 0;

wire ok = is_stp ? \dut.state == S_HALTED && !early && cmp == 0 :
          is_wai ? (early ? wai_good :
                    cmp == 0 && (woken ? at_fetch : \dut.state == S_DECODE)) :
                   at_fetch && cmp == 0;

// Checked at step f_depth, which run.py knows for each task: the proof also
// shows that the instruction takes exactly that number of steps.
reg [5:0] t = 0;
always @(posedge clk) t <= t + 1;
always @* begin
  a_result: assert (!(t == f_depth) || ok);
  // Must FAIL, or the assumptions of the task contradict each other.
  a_reach: assert (!(t == f_depth));
end

endmodule
