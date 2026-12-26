// Two copies of the core, a and b, in the same state. Both make the same CPU step, but with a
// different way through the bus access before it. The registers must be equal after the step.
// So a wait clock and a bus halt change nothing but the time. The state is ANY state of the
// core, so this holds for each step of each program.
//
// "The same step" means: the same registers, irq, nmi, buttons and the same byte in mem_read.
// The two copies can have different values of waited and bus_fast. Before the step, b also has its
// own irq, nmi, buttons, bus_halt and mem_read.
//
// f_rule selects the statement. run.py makes regs.vh: main_a and main_b hold all registers
// of the main state machine. Not compared: waited, and count (only for debug LEDs).
module fv_wait (input clk, input irq_a, input nmi_a, input irq_b, input nmi_b,
                input [2:0] button_a, input [2:0] button_b);

(* anyconst *) wire [2:0] f_rule;

w65c832 a (
  .raw_clk(clk), .irq(irq_a), .nmi(nmi_a),
  .button_reset(button_a[0]), .button_halt(button_a[1]), .button_program_select(button_a[2]), .button_0(1'b1),
  .sd_card_do(1'b0), .spi_miso_0(1'b0), .spi_miso_1(1'b0), .uart_rx_0(1'b1)
);
w65c832 b (
  .raw_clk(clk), .irq(irq_b), .nmi(nmi_b),
  .button_reset(button_b[0]), .button_halt(button_b[1]), .button_program_select(button_b[2]), .button_0(1'b1),
  .sd_card_do(1'b0), .spi_miso_0(1'b0), .spi_miso_1(1'b0), .uart_rx_0(1'b1)
);

`include "regs.vh"
(* hierconn *) wire       \a.waited ;
(* hierconn *) wire       \b.waited ;
(* hierconn *) wire       \a.cpu_enable ;
(* hierconn *) wire       \b.cpu_enable ;
(* hierconn *) wire       \a.nmi_last ;
(* hierconn *) wire       \b.nmi_last ;
(* hierconn *) wire       \a.nmi_pending ;
(* hierconn *) wire       \b.nmi_pending ;
(* hierconn *) wire       \a.mem_bus_halted ;
(* hierconn *) wire       \b.mem_bus_halted ;
(* hierconn *) wire       \a.mem_bus_fast ;
(* hierconn *) wire       \b.mem_bus_fast ;
(* hierconn *) wire [7:0] \a.mem_read ;
(* hierconn *) wire [7:0] \b.mem_read ;

// All registers but waited, and all other values that a step can use.
wire [MAIN_BITS+1:0] regs_a = { main_a, \a.nmi_last , \a.nmi_pending };
wire [MAIN_BITS+1:0] regs_b = { main_b, \b.nmi_last , \b.nmi_pending };
wire [12:0] in_a = { irq_a, nmi_a, button_a, \a.mem_read };
wire [12:0] in_b = { irq_b, nmi_b, button_b, \b.mem_read };

// A clock that changes the CPU. In a bus halt only a button does.
wire step_a = \a.cpu_enable && (!\a.mem_bus_halted || button_a[1:0] != 2'b11);
wire step_b = \b.cpu_enable && (!\b.mem_bus_halted || button_b[1:0] != 2'b11);

reg [2:0] n = 0;
reg [MAIN_BITS+1:0] before, after;                        // rule 2: the registers of a before and after its step
reg [12:0] in;
always @(posedge clk) begin
  if (n != 7) n <= n + 1;
  if (n == 0) begin before <= regs_a; in <= in_a; end
  if (n == 1) after <= regs_a;
end

always @* case (f_rule)
  // a: an access to RAM or ROM, with no wait clock. b: the step after the wait clock.
  0: if (n == 0) begin
       assume (regs_a == regs_b && in_a == in_b && \a.mem_bus_enable && step_a && step_b);
       assume (\a.mem_bus_fast && !\a.waited && !\b.mem_bus_fast && \b.waited );
     end
  // Any two steps, also with the bus idle: waited and bus_fast have no influence.
  1: if (n == 0) assume (regs_a == regs_b && in_a == in_b && step_a && step_b);
  // a makes its step at clock 0. b starts with the same registers. It waits, has a clock with
  // bus_halt, waits again and makes the step at clock 3.
  2: begin
       if (n == 0) begin
         assume (main_a == main_b && \a.mem_bus_enable && \a.mem_bus_fast && step_a);
         assume (!\b.waited && !\b.mem_bus_fast && !step_b);
       end
       if (n == 1) assume (\b.mem_bus_halted && !step_b);
       if (n == 2) assume (!\b.mem_bus_fast && !step_b);
       if (n == 3) assume (step_b && in_b == in && regs_b[1:0] == before[1:0]);
     end
  default: assume (0);
endcase

always @* if (n == (f_rule == 2 ? 4 : 1)) begin
  a_result: assert (regs_b == (f_rule == 2 ? after : regs_a));
end

endmodule
