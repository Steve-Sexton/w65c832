// Does a stop change the program (dbg_stop of the core)? Core A never stops. Core B gets
// stops. Both run tb_hold.asm and get one interrupt at the same place, one run for each
// instruction of the program:
//   +kind=0  IRQ from the start of instruction "at"
//   +kind=1  NMI edge inside instruction "at"
//   +kind=2  NMI: core B gets the edge while it is held before instruction "at". Core A
//            has the NMI already waiting there
//   +kind=3  IRQ: core B gets it while it is held before instruction "at"
//   +stops=0 single steps, 1 long stops, 2 a random stop at each clock
// These must be equal: all writes in order, all registers at the end, and the number of
// instructions.
`timescale 1ns/1ps
module one_core(
  input clk, input reset_n, input stop, input [15:0] at, input [1:0] kind, input is_b,
  output done
);
wire [229:0] dbg;
reg irq = 0, nmi = 0;
reg [3:0] late = 0;               // core B stays held, and the request comes in this time
// The CPU can start in the clock in which it arrives. So the hold and the requests from
// the start of an instruction must be there in the same clock.
wire here;                        // it arrives before instruction "at"
wire irq_here = here && (kind == 0 || (kind == 3 && !is_b));
always @(negedge clk) if (here && kind == 2 && !is_b) cpu.nmi_pending = 1;
w65c832 #(.ROM_FILE ("build/program")) cpu(
  .raw_clk(clk), .button_reset(reset_n), .button_halt(1'b1), .button_program_select(1'b1),
  .button_0(1'b1), .sd_card_do(1'b1), .spi_miso_0(1'b1), .spi_miso_1(1'b1), .uart_rx_0(1'b1),
  .irq(irq || irq_here), .nmi(nmi), .dbg_stop(stop || late != 0 || (here && kind[1] && is_b)), .dbg(dbg),
  .dbg_mem_address(24'd0), .dbg_mem_data_in(8'd0), .dbg_mem_write(1'b0)
);

wire fetch = cpu.state == 2 && !cpu.mem_bus_reset;
reg fetch_last = 0;
// A block move that was cut starts again at the same opcode: not a new instruction.
reg [23:0] last_address = 0;
reg last_move = 0;
wire again = last_move && last_address == { cpu.pbr, cpu.pc };
wire arrives = fetch && !fetch_last && !again;
reg [15:0] count = 0;             // instructions and interrupt entries
assign here = arrives && count + 1 == at && reset_n;
reg [31:0] writes [0:4095];
integer n_writes = 0, clocks_held = 0;
assign done = cpu.state == 63;
always @(posedge clk) begin
  fetch_last <= fetch;
  if (fetch && (stop || late != 0)) clocks_held <= clocks_held + 1;
  if (!reset_n) begin
    count <= 0; n_writes <= 0; irq <= 0; nmi <= 0; late <= 0; last_move <= 0; fetch_last <= 0;
  end else begin
    if (arrives) count <= count + 1;
    if (irq_here) irq <= 1;
    if (late != 0) late <= late - 1;
    if (here && kind[1] && is_b) late <= 9;
    if (late == 4) begin if (kind == 2) nmi <= 1; else irq <= 1; end
    if (kind == 1 && cpu.cpu_enable && cpu.state == 3 && count == at) nmi <= 1;
    if (cpu.cpu_enable && fetch) begin
      last_address <= { cpu.pbr, cpu.pc };
      last_move <= 0;
      if (cpu.interrupt_request && !cpu.nmi_pending) irq <= 0;
    end
    if (cpu.cpu_enable && cpu.state == 4 && (cpu.instruction == 8'h54 || cpu.instruction == 8'h44)) last_move <= 1;
    if (cpu.cpu_enable && cpu.mem_write_enable) begin
      writes[n_writes] <= { cpu.mem_address, cpu.mem_write };
      n_writes <= n_writes + 1;
    end
  end
end
wire [169:0] registers = { cpu.nmi_pending, cpu.flags[9:0], cpu.dbr, cpu.pbr, cpu.pc, cpu.dr, cpu.sp,
                           cpu.reg_y, cpu.reg_x, cpu.reg_a };
endmodule

module tb_hold;
reg clk = 0, reset_n = 0, stop = 1;
always #1 clk = ~clk;
reg [15:0] at = 0;
integer kind = 0, stops = 0, runs = 70;     // the program has 62 instructions and entries
wire done_a, done_b;
one_core a(clk, reset_n, 1'b0, at, kind[1:0], 1'b0, done_a);
one_core b(clk, reset_n, stop, at, kind[1:0], 1'b1, done_b);

integer errors = 0, i, k, seed;
reg [31:0] r;
always @(posedge clk) begin
  r = $random(seed);
  stop <= stops == 2 ? r[4] : r[3:0] != 0;
  // Single steps: go for the clocks to the next CPU step, then stop again.
  if (stops == 0) stop <= !(b.fetch && r[1:0] == 0);
end

initial begin
  i = $value$plusargs("kind=%d", kind);
  i = $value$plusargs("stops=%d", stops);
  seed = 4 * stops + kind;
  for (i = 0; i < runs && errors < 3; i = i + 1) begin
    at = i;
    reset_n = 0;
    repeat (6) @(posedge clk);
    reset_n = 1;
    // Skip most of the wait after reset.
    repeat (2) begin
      repeat (5) @(negedge clk);
      a.cpu.delay_loop = 3;
      b.cpu.delay_loop = 3;
    end
    fork : both
      begin wait (done_a && done_b); disable both; end
      begin repeat (20000) @(posedge clk); errors = errors + 1; $display("FAIL: timeout, at %0d", i); disable both; end
    join
    repeat (4) @(posedge clk);
    if (a.n_writes != b.n_writes || a.count != b.count) begin
      errors = errors + 1;
      if (errors < 5) $display("FAIL: at %0d: writes %0d and %0d, instructions %0d and %0d",
                               i, a.n_writes, b.n_writes, a.count, b.count);
    end else for (k = 0; k < a.n_writes; k = k + 1)
      if (a.writes[k] !== b.writes[k]) begin
        errors = errors + 1;
        if (errors < 5) $display("FAIL: at %0d: write %0d is %h and %h", i, k, a.writes[k], b.writes[k]);
        k = a.n_writes;
      end
    if (a.registers !== b.registers) begin
      errors = errors + 1;
      if (errors < 5) $display("FAIL: at %0d: registers", i);
    end
  end
  if (errors == 0 && (a.count < 60 || a.n_writes < 40 || b.clocks_held < 1000)) begin
    errors = errors + 1;
    $display("FAIL: only %0d instructions, %0d writes, %0d clocks held", a.count, a.n_writes, b.clocks_held);
  end
  if (errors == 0) $display("tb_hold: ALL TESTS PASSED"); else $display("tb_hold: FAILED (%0d)", errors);
  $finish;
end
endmodule
