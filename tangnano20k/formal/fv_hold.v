// The debug port of the core (DEBUG_PORT), on the core as it is: one raw_clk for
// each CPU step, one more in a slow bus access, and a memory bus that can stall.
// dbg_stop = 1 holds the CPU before an instruction. Every statement is about one or
// a few raw_clk from ANY state of the core, so it holds for a stop of any length.
//
// f_rule selects the statement. run.py makes regs.vh: the wire "main" holds all
// registers of the main state machine.
module fv_hold (input clk, input irq, input nmi, input stop,
                input button_reset, input button_halt, input button_program_select);

(* anyconst *) wire [3:0] f_rule;

wire [229:0] dbg;
wire mem_busy;
w65c832 dut (
  .raw_clk(clk), .irq(irq), .nmi(nmi), .dbg_stop(stop), .dbg(dbg), .dbg_mem_busy(mem_busy),
  .dbg_mem_address(24'd0), .dbg_mem_data_in(8'd0), .dbg_mem_write(1'b0),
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
(* hierconn *) wire       \dut.early_write ;
(* hierconn *) wire [7:0] \dut.mem_read ;

localparam S_RESET = 6'd0, S_FETCH = 6'd2;

wire hold = stop && \dut.state == S_FETCH && button_reset;
wire idle = !\dut.mem_bus_enable && !\dut.mem_write_enable ;

// The previous clock.
reg [1:0] n = 0;
reg [MAIN_BITS-1:0] p_main;
reg p_hold, p_stop, p_rst, pp_rst, p_nmi, pp_nmi, p_pend, p_bus_reset, p_idle;
always @(posedge clk) begin
  if (n != 3) n <= n + 1;
  p_main <= main; p_hold <= hold; p_stop <= stop;
  p_rst <= !button_reset; pp_rst <= p_rst; p_nmi <= nmi; pp_nmi <= p_nmi;
  p_pend <= \dut.nmi_pending ; p_bus_reset <= \dut.mem_bus_reset ; p_idle <= idle;
end

reg hyp, con;
always @* begin
  hyp = 1; con = 0;
  case (f_rule)
    // ---- while the CPU is held ----
    0: begin hyp = p_hold; con = main == p_main; end           // no register changes
    1: begin hyp = hold; con = !\dut.cpu_enable ; end
    2: begin hyp = p_hold && p_idle; con = idle; end           // the bus stays idle
    3: begin hyp = p_hold && !p_bus_reset && p_nmi && !pp_nmi; con = \dut.nmi_pending ; end
    4: begin hyp = p_hold && !p_bus_reset && p_pend; con = \dut.nmi_pending ; end
    5: begin hyp = p_hold && p_idle && !hold; con = \dut.cpu_enable ; end   // it goes on at once
    6: begin hyp = p_rst && pp_rst; con = \dut.state == S_RESET; end   // with stop 0 or 1
    // ---- everywhere else dbg_stop does not touch the clock of the CPU ----
    7: begin hyp = !hold; con = \dut.cpu_enable == (!\dut.mem_bus_enable || \dut.waited || \dut.mem_bus_fast ); end
    // ---- dbg shows the registers ----
    8: con = dbg == { \dut.mem_bus_halted , \dut.mem_write_enable , \dut.mem_bus_enable , \dut.cpu_enable ,
                      \dut.nmi_pending , \dut.irq_masked , \dut.state , \dut.instruction , \dut.mem_read ,
                      \dut.mem_write , \dut.mem_address , \dut.flags [9:0], \dut.dbr , \dut.pbr , \dut.pc ,
                      \dut.dr , \dut.sp , \dut.reg_y , \dut.reg_x , \dut.reg_a };
    // ---- the early signals ----
    9: begin hyp = hold; con = !\dut.early_write && \dut.early_address == \dut.mem_address ; end   // RAM sees nothing new
    10: con = mem_busy == \dut.early_write ;
    default: con = 0;
  endcase
end

always @* if (n == 2) assume (hyp);                       // --presat: the case can happen
always @* if (n == 2) begin
  a_result: assert (con);
end

endmodule
