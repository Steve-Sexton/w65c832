// What the I flag does to a waiting IRQ over several instructions. This runs on
// the specification: one clock = one instruction or one interrupt entry, any
// opcode, any registers. fv_insn.v and lemmas 9 and 13 of fv_step.v prove that
// the core does each of these steps in this way.
module fv_irq (input clk);
(* anyconst *) wire [2:0] f_rule;

(* anyseq *) wire irq, nmi;                    // a request waits at this boundary
(* anyseq *) wire [71:0] rd;
(* anyseq *) wire [31:0] a, x, y;
(* anyseq *) wire [15:0] d, pc, s;
(* anyseq *) wire [7:0] dbr, pbr;
reg [7:0] p;                                   // carried from step to step, any start
reg e16, e8, mask;

wire [1:0] kind = nmi ? 2'd2 : (irq && !mask) ? 2'd1 : 2'd0;
wire [7:0] op = rd[7:0];
wire [7:0] n_p;
wire n_e16, n_e8, n_mask;
wire [2:0] nw;
wire [31:0] wd;
spec65832 spec (.kind(kind), .e16(e16), .e8(e8), .p(p), .a(a), .x_raw(x), .y_raw(y), .s(s), .d(d), .pc(pc),
  .dbr(dbr), .pbr(pbr), .rd(rd), .o_p(n_p), .o_e16(n_e16), .o_e8(n_e8), .o_mask(n_mask), .nw(nw), .wd(wd));
wire [7:0] pushed_p = wd >> (8 * (nw - 1));    // P is pushed last

wire cop_brk = kind == 0 && (op == 8'h00 || op == 8'h02);
wire rti = kind == 0 && op == 8'h40;

// step 0, 1, 2
reg [1:0] t = 0;
reg [1:0] k0, k1;
reg [7:0] op0, p0, p1;
reg irq0, brk1, rti1;
reg served;                                    // an entry was made and I was not cleared since
always @(posedge clk) begin
  if (t != 3) t <= t + 1;
  p <= n_p; e16 <= n_e16; e8 <= n_e8; mask <= n_mask;
  if (t == 0) begin k0 <= kind; op0 <= op; p0 <= p; irq0 <= irq; end
  if (t == 1) begin k1 <= kind; p1 <= p; brk1 <= cop_brk; rti1 <= rti; end
  if (kind != 0 || cop_brk) served <= 1;
  else if (!n_p[2]) served <= 0;
end

reg hyp, con;
always @* begin
  hyp = 0; con = 0;
  case (f_rule)
    // IRQ waits all the time, no NMI. I goes 1 -> 0 at step 0. Then step 1 is an
    // instruction and step 2 the entry. (BRK, COP and an RTI that pulls I = 1
    // mask the IRQ again at once.)
    0: begin
         hyp = irq0 && k0 == 0 && (op0 == 8'h58 || op0 == 8'h28 || op0 == 8'hc2) && p0[2] && !p1[2] &&
               irq1 && k1 != 2 && !brk1 && !(rti1 && p[2]) && irq && !nmi;
         con = k1 == 0 && kind == 1;
       end
    // I goes 0 -> 1 at step 1 and an IRQ waits after it.
    1: begin
         hyp = k1 == 0 && (op1 == 8'h78 || op1 == 8'he2 || op1 == 8'h28) && !p1[2] && p[2] && irq && !nmi;
         con = kind == 1 && pushed_p[2];
       end
    2: begin hyp = rti1 && !p[2] && irq && !nmi; con = kind == 1; end
    // Induction: true for any step if it was true for the step before.
    3: begin hyp = served1; con = !served || (kind != 1 && p[2] && mask); end
    default: ;
  endcase
end
reg irq1, served1;
reg [7:0] op1;
always @(posedge clk) if (t == 1) begin irq1 <= irq; op1 <= op; served1 <= !served || (p[2] && mask); end

always @* if (t == 0) assume (!(e16 && e8) || p[5:4] == 2'b11);
always @* if (t == 2) assume (hyp);
always @* if (t == 2) begin
  a_result: assert (con);
end
endmodule
