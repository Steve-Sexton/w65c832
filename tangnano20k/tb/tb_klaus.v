// Self-checking harness for Klaus Dormann's 6502/65C02 test suites (and
// Bruce Clark's decimal test) on the W65C832 core in 6502 emulation mode.
//
// The CPU file is compiled unchanged; tb/flat_memory_bus.v replaces the board
// memory map with a flat 64 KB RAM (same timing as rtl/ram.v). The harness
// skips the 12000-step power-up delay and sets PC to +start= before the first
// opcode fetch.
//
// Plusargs (hex values):
//   +image=<file>    $readmemh image, 65536 bytes
//   +start=0400      start PC
//   +success=3469    PASS when the CPU traps (JMP * / branch to self) here
//   +done=024B       PASS/FAIL when an opcode is fetched here: mem[+errvar]==0
//   +errvar=000B     error variable for +done
//   +tc=0200         address of the suite's test_case byte (reported on FAIL)
//   +maxinstr=N      instruction limit (decimal, default 100000000)
//   +name=<text>     label for the result line
//
// Result line: "RESULT <name>: PASS ..." or "RESULT <name>: FAIL ...".
// A trap is two consecutive opcode fetches from the same address. A hang is
// no opcode fetch for 20000 clocks (decode with no next state, STATE_ERROR,
// STATE_HALTED). On FAIL the last 24 instructions are printed.
`timescale 1ns/1ps
`ifdef VERILATOR
module tb_klaus(input clk);             // fast_klaus.cpp makes the clock: faster than a delay
`else
module tb_klaus;

reg clk = 0;
always #18.518 clk = ~clk;
`endif

reg button_reset = 0;
// ADAPT: this core calls the CPU step enable cpu_enable (the sibling: cpu_ce).
wire cpu_ce = dut.cpu_enable;

// Interrupt lines. Tied to 0 unless built with -DKLAUS_INT (6502_interrupt_test).
`ifdef KLAUS_INT
// Feedback register at I_port $BFFC: bit 0 = IRQ, bit 1 = NMI, 1 = asserted
// (I_drive = 1, no DDR). ext_irq is the "tie the IRQ input low by hand" step of
// the manual WAI tests.
reg ext_irq = 0;
wire irq_line = dut.memory_bus_0.mem[16'hBFFC][0] | ext_irq;
wire nmi_line = dut.memory_bus_0.mem[16'hBFFC][1];
`else
wire irq_line = 1'b0, nmi_line = 1'b0;
`endif

w65c832 dut (
  .raw_clk(clk),
  .sd_card_do(1'b1),
  .button_reset(button_reset),
  .button_halt(1'b1),
  .button_program_select(1'b1),
  .button_0(1'b0),
  .spi_miso_0(1'b1),
  .spi_miso_1(1'b1),
  .uart_rx_0(1'b1),
  .irq(irq_line), .nmi(nmi_line)
);


localparam ST_FETCH_OP_0 = 2;

reg [8*64-1:0] name;
reg [15:0] start_pc, success_pc, done_pc, errvar, tc_addr;
reg use_success = 0, use_done = 0, use_tc = 0;
integer maxinstr;

integer cycle = 0;
integer instr = 0;
integer last_fetch_cycle = 0;
reg started = 0;
reg finished = 0;
reg [23:0] fetch_addr, prev_fetch_addr;
reg have_prev = 0;
integer opcount [0:255];
integer k;

// Trace ring of the last instructions (state at the opcode fetch, i.e. after
// the previous instruction completed).
localparam TR = 24;
reg [23:0] tr_pc [0:TR-1];
reg [7:0]  tr_op [0:TR-1];
reg [31:0] tr_a [0:TR-1], tr_x [0:TR-1], tr_y [0:TR-1];
reg [10:0] tr_p [0:TR-1];
reg [15:0] tr_s [0:TR-1];
integer tr_n = 0;

function [7:0] rd(input [15:0] a);
  rd = dut.memory_bus_0.mem[a];
endfunction

task show_regs;
  begin
    $display("  regs: A=%02x X=%02x Y=%02x P=%02x (NV-BDIZC %b) SP=%04x E16/E8=%b%b PBR=%02x DBR=%02x D=%04x state=%0d",
             dut.reg_a[7:0], dut.reg_x[7:0], dut.reg_y[7:0], dut.flags[7:0], dut.flags[7:0],
             dut.sp, dut.flags[9], dut.flags[8], dut.pbr, dut.dbr, dut.dr, dut.state);
    if (dut.reg_a[31:8] != 0 || dut.reg_x[31:8] != 0 || dut.reg_y[31:8] != 0)
      $display("  wide: A=%08x X=%08x Y=%08x", dut.reg_a, dut.reg_x, dut.reg_y);
  end
endtask

task show_trace;
  integer j, idx, n;
  begin
    n = tr_n < TR ? tr_n : TR;
    $display("  last %0d instructions (registers before each one):", n);
    for (j = n; j >= 1; j = j - 1) begin
      idx = (tr_n - j) % TR;
      $display("    %06x: %02x %02x %02x   A=%02x X=%02x Y=%02x P=%02x S=%04x",
               tr_pc[idx], tr_op[idx], rd(tr_pc[idx][15:0] + 16'd1), rd(tr_pc[idx][15:0] + 16'd2),
               tr_a[idx][7:0], tr_x[idx][7:0], tr_y[idx][7:0], tr_p[idx][7:0], tr_s[idx]);
    end
  end
endtask

task finish_run(input pass, input [8*160-1:0] why);
  real t;
  begin
    if (!finished) begin
      finished = 1;
      t = $realtime / 1.0e9;
      if (pass)
        $display("RESULT %0s: PASS %0s (%0d instructions, %0d clocks, %0.3f s simulated)",
                 name, why, instr, cycle, t);
      else begin
        $display("RESULT %0s: FAIL %0s (%0d instructions, %0d clocks)", name, why, instr, cycle);
        if (use_tc) $display("  test_case = %02x (byte at %04x)", rd(tc_addr), tc_addr);
        show_regs;
        show_trace;
      end
      $display("  bank!=0 accesses: %0d", dut.memory_bus_0.high_bank_accesses);
`ifdef KLAUS_INT
      int_summary;
`endif
      $fflush;
      $finish;
    end
  end
endtask

initial begin
  for (k = 0; k < 256; k = k + 1) opcount[k] = 0;
  if (!$value$plusargs("name=%s", name)) name = "tb_klaus";
  if (!$value$plusargs("start=%h", start_pc)) start_pc = 16'h0400;
  use_success = $value$plusargs("success=%h", success_pc);
  use_done = $value$plusargs("done=%h", done_pc);
  if (!$value$plusargs("errvar=%h", errvar)) errvar = 16'h000b;
  use_tc = $value$plusargs("tc=%h", tc_addr);
  if (!$value$plusargs("maxinstr=%d", maxinstr)) maxinstr = 100000000;
end

always @(posedge clk) cycle <= cycle + 1;
always @(posedge clk) if (cycle == 7) button_reset = 1;

// Skip the power-up delay loop and set the start PC.
always @(negedge clk) if (!started && button_reset) begin
  if (dut.state == 1 && dut.delay_loop > 2) dut.delay_loop = 0;
  if (dut.state == ST_FETCH_OP_0) begin
    dut.pc = start_pc;
    started = 1;
    last_fetch_cycle = cycle;
  end
end

// Opcode fetch monitor: sampled before the cpu_ce edge that executes
// STATE_FETCH_OP_0, so the registers hold the previous instruction's results.
always @(posedge clk) if (started && !finished && cpu_ce && dut.state == ST_FETCH_OP_0) begin
  fetch_addr = { dut.pbr, dut.pc };
  last_fetch_cycle = cycle;
  tr_pc[tr_n % TR] = fetch_addr;
  tr_op[tr_n % TR] = rd(dut.pc);
  tr_a[tr_n % TR] = dut.reg_a; tr_x[tr_n % TR] = dut.reg_x; tr_y[tr_n % TR] = dut.reg_y;
  tr_p[tr_n % TR] = dut.flags; tr_s[tr_n % TR] = dut.sp;
  tr_n = tr_n + 1;
  opcount[rd(dut.pc)] = opcount[rd(dut.pc)] + 1;

  if (use_done && fetch_addr == {8'h00, done_pc}) begin
    if (rd(errvar) == 0) finish_run(1, "reached done address with error variable = 0");
    else begin
      $display("  error variable at %04x = %02x", errvar, rd(errvar));
      finish_run(0, "reached done address with error variable != 0");
    end
  end else if (have_prev && fetch_addr == prev_fetch_addr) begin
    if (use_success && fetch_addr == {8'h00, success_pc})
      finish_run(1, "at success trap");
    else begin
      $display("  trap at PC=%06x", fetch_addr);
      finish_run(0, "trap (jump/branch to self)");
    end
  end
  prev_fetch_addr = fetch_addr;
  have_prev = 1;
  instr = instr + 1;
  if (instr >= maxinstr) finish_run(0, "instruction limit reached");
end

// Hang detector.
always @(posedge clk) if (started && !finished && cycle - last_fetch_cycle > 20000) begin
  $display("  no opcode fetch for 20000 clocks: CPU hung in state %0d, instruction %02x fetched at %06x",
           dut.state, dut.instruction, prev_fetch_addr);
  finish_run(0, "hang");
end

`ifdef KLAUS_INT
//   +irqh=, +nmih=   handler addresses (entries are counted and printed)
//   +wai=1 +ackpc=   raise IRQ once the CPU has sat in WAI for 200 clocks; drop it
//                    after the opcode fetch at ackpc
//   +halt=<addr>     PASS when the CPU stops fetching after the STP at this address
reg [15:0] irqh = 0, nmih = 0, ackpc = 0, halt_pc = 0;
integer n_irq = 0, n_nmi = 0, wai_on = 0, halt_on = 0, waited = 0;
reg ack_seen = 0;
initial begin
  if (!$value$plusargs("irqh=%h", irqh)) irqh = 0;
  if (!$value$plusargs("nmih=%h", nmih)) nmih = 0;
  if (!$value$plusargs("wai=%d", wai_on)) wai_on = 0;
  if (!$value$plusargs("ackpc=%h", ackpc)) ackpc = 0;
  halt_on = $value$plusargs("halt=%h", halt_pc);
end
always @(posedge clk) if (started && !finished) begin
  if (dut.cpu_enable && dut.state == ST_FETCH_OP_0) begin
    if (dut.pc == irqh) n_irq = n_irq + 1;
    if (dut.pc == nmih) n_nmi = n_nmi + 1;
    if (ext_irq && dut.pc == ackpc) ack_seen = 1;
  end
  if (wai_on == 1 && dut.instruction == 8'hcb && cycle - last_fetch_cycle == 200) begin
    ext_irq <= 1;
    waited = 1;
    wai_on = 0;
    $display("  CPU waited in WAI for 200 clocks: IRQ raised by the bench");
  end
  if (dut.memory_bus_0.mem[16'hBFFC][7]) finish_run(0, "diag stop bit written to I_port");
  if (halt_on && cycle - last_fetch_cycle == 19000 && prev_fetch_addr == {8'h00, halt_pc})
    finish_run(1, "CPU stopped at STP");
end
always @(negedge clk) if (ack_seen) begin ext_irq <= 0; ack_seen <= 0; end
task int_summary;
  $display("  IRQ/BRK handler entries: %0d, NMI handler entries: %0d, bench IRQ in WAI: %0d", n_irq, n_nmi, waited);
endtask
`endif

// Progress.
always @(posedge clk) if (started && !finished && cycle % 50000000 == 0 && cycle > 0) begin
  $display("  ... %0d M clocks, %0d instructions, PC=%04x test_case=%02x",
           cycle / 1000000, instr, dut.pc, use_tc ? rd(tc_addr) : 8'h00);
  $fflush;
end

endmodule
