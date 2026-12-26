// The rest of the proof, on the core as it is: one raw_clk for each CPU step, one
// more in a bus access that is not fast, and a memory bus that can stall for any time. Every
// statement is about one raw_clk from ANY state of the core, so it holds for runs
// of any length.
//
// f_lemma selects the statement. run.py makes regs.vh: the wire "main" holds
// all registers of the main state machine, taken from src/w65c832.v.
module fv_step (input clk, input irq, input nmi,
                input button_reset, input button_halt, input button_program_select);

(* anyconst *) wire [4:0] f_lemma;

w65c832 dut (
  .raw_clk(clk), .irq(irq), .nmi(nmi),
  .button_reset(button_reset), .button_halt(button_halt),
  .button_program_select(button_program_select), .button_0(1'b1),
  .sd_card_do(1'b0), .spi_miso_0(1'b0), .spi_miso_1(1'b0), .uart_rx_0(1'b1)
);

`include "regs.vh"
(* hierconn *) wire       \dut.waited ;
(* hierconn *) wire       \dut.cpu_enable ;
(* hierconn *) wire       \dut.nmi_pending ;
(* hierconn *) wire       \dut.mem_bus_halted ;
(* hierconn *) wire       \dut.mem_bus_fast ;
(* hierconn *) wire [23:0] \dut.early_address ;
(* hierconn *) wire [7:0] \dut.early_data_in ;
(* hierconn *) wire       \dut.early_write ;

localparam S_RESET = 6'd0, S_DELAY = 6'd1, S_FETCH = 6'd2, S_FETCH1 = 6'd3, S_DECODE = 6'd4,
           S_PUSH = 6'd33, S_HALTED = 6'd63;

wire [127:0] arch = { \dut.reg_a , \dut.reg_x , \dut.reg_y , \dut.sp , \dut.dr };
wire [31:0]  arch2 = { \dut.pc , \dut.pbr , \dut.dbr };
wire idle = !\dut.mem_bus_enable && !\dut.mem_write_enable ;
wire emu = \dut.flags [9:8] == 2'b11;
wire inv = (!emu || (\dut.flags [5:4] == 2'b11 && \dut.sp [15:8] == 8'h01)) &&
           (\dut.flags [9:8] != 2'b10 || (\dut.reg_x [31:16] == 0 && \dut.reg_y [31:16] == 0)) && idle && !\dut.mem_bus_reset ;

// The previous clock.
reg [1:0] n = 0;
reg [MAIN_BITS-1:0] p_main;
reg [127:0] p_arch;
reg [31:0]  p_arch2;
reg [10:0]  p_flags;
reg [5:0]   p_state;
reg [7:0]   p_instruction;
reg [14:0]  p_delay;
reg p_ce, p_halted, p_rst, p_halt, p_sel, p_irq, p_nmi, pp_nmi, p_pend, p_bus_reset, p_idle, p_inv, p_dly, p_masked;
reg p_enable, p_write;
reg [23:0] p_address;
reg p_early_write;
reg [23:0] p_early_address;
reg [7:0]  p_early_data;
always @(posedge clk) begin
  if (n != 3) n <= n + 1;
  p_main <= main; p_arch <= arch; p_arch2 <= arch2; p_flags <= \dut.flags ;
  p_state <= \dut.state ; p_instruction <= \dut.instruction ; p_delay <= \dut.delay_loop ;
  p_ce <= \dut.cpu_enable ; p_halted <= \dut.mem_bus_halted ;
  p_rst <= !button_reset; p_halt <= !button_halt; p_sel <= button_program_select;
  p_irq <= irq; p_nmi <= nmi; pp_nmi <= p_nmi; p_pend <= \dut.nmi_pending ;
  p_bus_reset <= \dut.mem_bus_reset ; p_idle <= idle; p_inv <= inv; p_dly <= dly_inv; p_masked <= \dut.irq_masked ;
  p_enable <= \dut.mem_bus_enable ; p_write <= \dut.mem_write_enable ; p_address <= \dut.mem_address ;
  p_early_write <= \dut.early_write ; p_early_address <= \dut.early_address ; p_early_data <= \dut.early_data_in ;
end
wire go = p_ce && !p_rst && !p_halt && !p_halted;         // a CPU step was made
wire kept = main == p_main;
wire arch_kept = arch == p_arch && arch2 == p_arch2 && \dut.irq_masked == p_masked;

// What the program sees after reset.
wire reset_regs = \dut.reg_a == 0 && \dut.reg_x == 0 && \dut.reg_y == 0 && \dut.dr == 0 &&
                  \dut.irq_masked && \dut.dbr == 0 && \dut.pbr == 0 && \dut.sp == 16'h01ff && \dut.flags [9:0] == 10'b11_0011_0100;
wire dly_inv = reset_regs && idle && \dut.mem_bus_reset && \dut.delay_loop <= 12000;

// The interrupt entry, seen from outside: PUSH_0 with an IRQ or NMI vector.
wire entry = go && p_state == S_FETCH && \dut.state == S_PUSH && \dut.instruction == 8'h00;
wire [11:0] page = p_flags[9:8] == 2'b11 ? 12'hfff : p_flags[9] ? 12'hffe : 12'hffd;
wire nmi_taken = entry && \dut.ea == { 8'd0, page, 4'ha };
wire irq_taken = entry && \dut.ea == { 8'd0, page, 4'he };
wire edge_ = p_nmi && !pp_nmi;
wire drop = p_rst || p_bus_reset;                         // reset drops a waiting NMI

// hyp = the case that the lemma is about, con = what must be true then.
reg hyp, con;
always @* begin
  hyp = 1; con = 0;
  case (f_lemma)
    // ---- clock and stall: one CPU step = one enabled clock without a stall ----
    0: begin hyp = !p_ce; con = kept; end
    // A step on each raw_clk. But a step that started a slow access waits one raw_clk, not more.
    1: con = \dut.cpu_enable == (p_rst || !\dut.mem_bus_enable || !p_ce || \dut.mem_bus_fast );
    2: begin hyp = p_halted && !p_rst && !p_halt; con = kept; end
    // ---- reset ----
    3: begin hyp = p_rst && p_ce; con = \dut.state == S_RESET; end
    4: begin hyp = go && p_state == S_RESET;
             con = \dut.state == S_DELAY && dly_inv && \dut.delay_loop == 12000; end
    5: begin hyp = go && p_state == S_DELAY && p_dly && p_delay != 0;
             con = \dut.state == S_DELAY && dly_inv && \dut.delay_loop == p_delay - 1; end
    6: begin hyp = go && p_state == S_DELAY && p_dly && p_delay == 0;
             con = \dut.state == S_FETCH && reset_regs && inv &&
                   \dut.pc == (p_sel ? 16'h4000 : 16'hc000); end
    // ---- NMI: an edge on any raw_clk is kept until it is taken ----
    7: begin hyp = edge_ && !drop; con = \dut.nmi_pending ; end
    8: begin hyp = p_pend && !drop; con = \dut.nmi_pending || nmi_taken; end
    9: begin hyp = p_pend && go && p_state == S_FETCH; con = nmi_taken; end   // next boundary, NMI first
    10: begin hyp = \dut.nmi_pending && !p_pend; con = edge_; end             // no NMI without an edge
    11: begin hyp = nmi_taken && !edge_; con = p_pend && !\dut.nmi_pending ; end  // taken once
    12: begin hyp = drop; con = !\dut.nmi_pending ; end
    // ---- IRQ: level, only when not masked ----
    13: begin hyp = go && p_state == S_FETCH && !p_pend;
              con = (p_irq && !p_masked) ? irq_taken : !entry && \dut.state == S_FETCH1; end
    // ---- WAI ----
    14: begin hyp = go && p_state == S_DECODE && p_instruction == 8'hcb && p_idle && !p_irq && !p_pend;
              con = \dut.state == S_DECODE && \dut.instruction == 8'hcb && arch_kept && \dut.flags == p_flags && idle; end
    15: begin hyp = go && p_state == S_DECODE && p_instruction == 8'hcb && p_idle && (p_irq || p_pend);
              con = \dut.state == S_FETCH && arch_kept && \dut.flags == p_flags && idle; end
    // ---- STP, and the halt button: only reset ends it ----
    16: begin hyp = p_ce && !p_rst && p_state == S_HALTED && p_inv;
              con = \dut.state == S_HALTED && arch_kept && \dut.flags == p_flags && inv; end
    17: begin hyp = p_ce && !p_rst && p_halt; con = \dut.state == S_HALTED && arch_kept; end
    18: begin hyp = p_rst; con = \dut.waited && \dut.cpu_enable ; end  // from any value, also with no power-up value
    // ---- the wait clock: a slow part gets one clock edge with the address of the access ----
    19: begin hyp = \dut.cpu_enable && \dut.mem_bus_enable && !\dut.mem_bus_fast ;
              con = !p_ce && p_enable && \dut.mem_address == p_address && \dut.mem_write_enable == p_write; end
    // ---- the early signals: RAM and ROM get the access on the edge that starts it ----
    20: con = \dut.mem_address == p_early_address && \dut.mem_write == p_early_data;
    21: con = p_early_write == (\dut.mem_write_enable && !p_write) && (!p_early_write || \dut.mem_bus_enable );
    22: begin hyp = !button_reset || !button_halt; con = !\dut.early_write ; end
    default: con = 0;
  endcase
end

always @* if (n == 2) assume (hyp);                       // --presat: the case can happen
always @* if (n == 2) begin
  a_result: assert (con);
end

endmodule
