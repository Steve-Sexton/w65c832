// tb_irq: CPU interrupt bench for T20 (phase A: irq/tb/tb_irq_cpu.v; moved here in phase B, run by
// w65c832/sim.ps1 on rtl/w65c832.v and by system/sim.ps1 with -DSYS_CPU on system/rtl/w65c832.v).
// Checks IRQ, NMI, WAI, RTI and interruptible MVN/MVP in every mode:
//   EMU   6502 emulation          E16=1 E8=1  A8  X8   vectors IRQ $FFFE NMI $FFFA (3-byte frame, B=0)
//   N816  65816 native            E16=1 E8=0  A16 X16  vectors IRQ $FFEE NMI $FFEA (4-byte frame)
//   X32   65832 native, E8 = 1    E16=0 E8=1  A32 X32  vectors IRQ $FFDE NMI $FFDA (4-byte frame)
//   X16   65832 native, E8 = 0    E16=0 E8=0  A16 X8   vectors IRQ $FFDE NMI $FFDA (4-byte frame)
// Scenarios per mode: IRQ, NMI (with I = 1), masked IRQ then CLI, WAI + IRQ (I = 0), WAI with I = 1
// (wakes, no vector), NMI inside the IRQ handler (nested), IRQ during MVN, IRQ during MVP, NMI edge
// (a held line gives one NMI), IRQ + NMI together (NMI first). Plus: reset reads the $FFFC vector with
// I = 1, and emulation BRK pushes B = 1 where IRQ pushes B = 0.
// T20 review N1 (reset/NMI): a one-clock NMI pulse at every clock from 3 clocks before S1 is released
// to past the first instruction. A pulse the core samples while S1 is held or while it is still in
// STATE_RESET / STATE_DELAY_LOOP (mem_bus_reset = 1) must be dropped: the first instruction is the
// reset entry and no NMI handler runs. A pulse after that (during the reset vector read) is a real
// NMI and is taken at the first boundary, through the emulation vector $FFFA.
//
// Method. The memory model below replaces memory_bus (as in tb_65832.v); it is 128 KB (banks 0 and 1)
// and drives the CPU's new interrupt lines from two "feedback" bytes in the direct page:
//   irq = mem[$0000F8] bit 0, nmi = mem[$0000FC] bit 0 (the program raises them with INC dp, the
//   handlers clear them with STZ dp; the bench sets them itself for WAI and MVN).
// Main code runs at $0400 in bank 0 (EMU) or bank 1 (native modes, so the stacked PBR is 1). The start
// state (mode, P, A, X, Y, S) is set hierarchically at the first opcode fetch after reset, as
// tb_klaus.v / tb_65832.v do. Every vector points to its own copy of the handler, so a wrong vector is
// seen as a wrong handler address; unused vectors point to a trap.
// At each handler entry the bench checks: handler address, the vector address read from $00FFxx, PBR = 0,
// I = 1, D = 0, the other P bits / E8 / E16 unchanged, S lowered by the frame size, and the stacked
// bytes (P, PCL, PCH[, PBR]) against the CPU state at the instruction boundary where the interrupt was
// taken (the last STATE_FETCH_OP_0 before the entry). At the end it checks A, X, Y, P, S, PBR, DBR, the
// handler counts and the boundary addresses (no skipped or repeated instruction).
//
// Interface (phase B): memory_bus has two outputs, irq and nmi (active high), connected to the core; the
// decision to take an interrupt is made in STATE_FETCH_OP_0. The hierarchical names used are in the
// `define block below.
// Bench hook (docs/kernal_design.md 5.5 item 12, phase B): hook_irq / hook_nmi in the memory model are
// OR-ed into the lines, so a bench can raise IRQ or NMI at any chosen clock. The sweep scenarios use it:
// per mode, a mixed program (loads, stores, ADC, JSR/RTS, PHA/PLA, INC abs, MVN) runs once without an
// interrupt (the reference), then once for every clock offset from its first opcode fetch to its end,
// with IRQ raised at that clock (held until the handler is entered) or a one-clock NMI pulse. Every run
// must enter the handler exactly once (with the entry checks above) and end with the reference
// registers and data bytes. The program "mode switches" goes through all modes with FB and 42 FB.
// Build: iverilog -g2012 -DTANG_NANO -DTANG_NANO_9K -I<rtl> -s tb_irq tb_irq.v <rtl>/w65c832.v
//        <rtl>/addressing_mode.v <rtl>/reg_mode.v   (add -DSYS_CPU for system/rtl/w65c832.v)
`timescale 1ns/1ps
`define CPU_STATE   dut.state
`define CPU_CE      dut.cpu_enable   // ADAPT: name (the sibling: cpu_ce)
`define CPU_PC      dut.pc
`define CPU_PBR     dut.pbr
`define CPU_DBR     dut.dbr
`define CPU_DR      dut.dr
`define CPU_SP      dut.sp
`define CPU_FLAGS   dut.flags
`define CPU_A       dut.reg_a
`define CPU_X       dut.reg_x
`define CPU_Y       dut.reg_y
`define CPU_DELAY   dut.delay_loop
`define ST_DELAY    1
`define ST_FETCH    2
`define MEM         dut.memory_bus_0.mem
module tb_irq;

reg clk = 0;
always #13.889 clk = ~clk;
reg button_reset = 0;

w65c832 dut (
  .raw_clk(clk), .sd_card_do(1'b1), .button_reset(button_reset), .button_halt(1'b1),
  .button_program_select(1'b1), .button_0(1'b1), .spi_miso_0(1'b1), .spi_miso_1(1'b1),
`ifdef SYS_CPU
  .vid_rdata(8'h00),
`endif
  // ADAPT: irq/nmi are inputs of this core (the sibling: outputs of its memory_bus). The memory
  // model below still makes them, so they are wired from it.
  .irq(dut.memory_bus_0.irq), .nmi(dut.memory_bus_0.nmi),
  .uart_rx_0(1'b1)
);

integer cycle = 0;
always @(posedge clk) cycle <= cycle + 1;

integer fails = 0, checks = 0, fails_before = 0;
reg [8*48-1:0] tname;
reg brk_mode = 0;                           // entry_check applies the BRK rules (B = 1, PC + 2)
task check;
  input [767:0] what;
  input cond;
  begin
    checks = checks + 1;
    if (!cond) begin $display("FAIL: %0s: %0s", tname, what); fails = fails + 1; end
  end
endtask

// ---------------------------------------------------------------- modes and layout
localparam M_EMU = 0, M_N816 = 1, M_X32 = 2, M_X16 = 3;
localparam K_IRQ = 0, K_NMI = 1, K_MASK = 2, K_WAI = 3, K_WAIM = 4, K_NEST = 5, K_MVN = 6, K_MVP = 7,
           K_EDGE = 8, K_BOTH = 9;
localparam [15:0] CODE = 16'h0400, TRAP = 16'h2F00, RESET_ENTRY = 16'h4000;   // ADAPT: this core starts at $4000 (no $FFFC vector read)
localparam [7:0]  FB_IRQ = 8'hF8, FB_NMI = 8'hFC, CNT_IRQ = 8'hE0, CNT_NMI = 8'hE4, CTL_NEST = 8'hD0, CTL_KEEP = 8'hD4;

function [15:0] h_irq(input integer m);   // handler address per mode (bank 0)
  h_irq = (m == M_EMU) ? 16'h2200 : (m == M_N816) ? 16'h2100 : 16'h2000;
endfunction
function [15:0] h_nmi(input integer m);
  h_nmi = (m == M_EMU) ? 16'h2500 : (m == M_N816) ? 16'h2400 : 16'h2300;
endfunction
function [15:0] v_irq(input integer m);
  v_irq = (m == M_EMU) ? 16'hFFFE : (m == M_N816) ? 16'hFFEE : 16'hFFDE;
endfunction
function [15:0] v_nmi(input integer m);
  v_nmi = (m == M_EMU) ? 16'hFFFA : (m == M_N816) ? 16'hFFEA : 16'hFFDA;
endfunction
function integer awidth(input integer m);  // bytes
  awidth = (m == M_EMU) ? 1 : (m == M_X32) ? 4 : 2;
endfunction
function integer xwidth(input integer m);
  xwidth = (m == M_EMU || m == M_X16) ? 1 : (m == M_X32) ? 4 : 2;
endfunction
function [31:0] wmask(input integer bytes);
  wmask = (bytes == 1) ? 32'hFF : (bytes == 2) ? 32'hFFFF : 32'hFFFFFFFF;
endfunction
function [7:0] mode_p(input integer m);    // M and X bits of the start P
  mode_p = (m == M_EMU) ? 8'h30 : (m == M_X16) ? 8'h10 : 8'h00;
endfunction
function [1:0] mode_e(input integer m);    // {E16, E8}
  mode_e = (m == M_EMU) ? 2'b11 : (m == M_N816) ? 2'b10 : (m == M_X32) ? 2'b01 : 2'b00;
endfunction

// ---------------------------------------------------------------- memory helpers
integer i;
task mem_clear; begin for (i = 0; i < 131072; i = i + 1) `MEM[i] = 8'h00; end endtask
reg [23:0] ap;                                         // assembly pointer
task org(input [23:0] a); ap = a; endtask
task b1(input [7:0] v); begin `MEM[ap[16:0]] = v; ap = ap + 1; end endtask
task b2(input [7:0] v0, input [7:0] v1); begin b1(v0); b1(v1); end endtask
task w16(input [15:0] a, input [15:0] v); begin `MEM[a] = v[7:0]; `MEM[a + 1] = v[15:8]; end endtask
function [7:0] rd(input [23:0] a); rd = `MEM[a[16:0]]; endfunction

task put_irq_handler(input [15:0] a);
  begin
    org({8'h00, a});
    b1(8'h48);                 // PHA
    b2(8'hA5, CTL_NEST);       // LDA ctl_nest
    b2(8'hF0, 8'h02);          // BEQ +2
    b2(8'hE6, FB_NMI);         // INC fb_nmi   (NMI inside the IRQ handler)
    b2(8'hE6, CNT_IRQ);        // INC cnt_irq
    b2(8'h64, FB_IRQ);         // STZ fb_irq   (clear the IRQ source)
    b1(8'h68);                 // PLA
    b1(8'h40);                 // RTI
  end
endtask
task put_nmi_handler(input [15:0] a);
  begin
    org({8'h00, a});
    b1(8'h48);                 // PHA
    b2(8'hE6, CNT_NMI);        // INC cnt_nmi
    b2(8'hA5, CTL_KEEP);       // LDA ctl_keep
    b2(8'hD0, 8'h02);          // BNE +2       (keep the NMI line high)
    b2(8'h64, FB_NMI);         // STZ fb_nmi
    b1(8'h68);                 // PLA
    b1(8'h40);                 // RTI
  end
endtask
task put_vectors;
  integer v;
  begin
    for (v = 32'hFFD0; v < 32'h10000; v = v + 2) w16(v[15:0], TRAP);
    w16(16'hFFDE, h_irq(M_X32)); w16(16'hFFDA, h_nmi(M_X32));
    w16(16'hFFEE, h_irq(M_N816)); w16(16'hFFEA, h_nmi(M_N816));
    w16(16'hFFFE, h_irq(M_EMU)); w16(16'hFFFA, h_nmi(M_EMU));
    w16(16'hFFFC, RESET_ENTRY);
    org({8'h00, TRAP}); b2(8'h80, 8'hFE);          // BRA *
    org({8'h00, RESET_ENTRY}); b2(8'h80, 8'hFE);   // BRA *
    put_irq_handler(16'h2000); put_irq_handler(16'h2100); put_irq_handler(16'h2200);
    put_nmi_handler(16'h2300); put_nmi_handler(16'h2400); put_nmi_handler(16'h2500);
  end
endtask

// ---------------------------------------------------------------- run control and event log
reg        running = 0, started = 0, override = 1;
reg [23:0] st_pc;  reg [1:0] st_e; reg [7:0] st_p; reg [15:0] st_sp; reg [31:0] st_a, st_x, st_y;
reg [23:0] done_pc; reg done = 0, trapped = 0;
integer    last_fetch_cycle = 0;
reg [7:0]  last_op = 0;
reg [23:0] last_vec = 0;                    // address of the last vector read (even byte)

// fetch boundary log (state before each STATE_FETCH_OP_0 clock)
reg [23:0] b_pc;  reg [10:0] b_flags; reg [15:0] b_sp; reg [31:0] b_y;
reg        have_b = 0;
reg [23:0] prev_fetch = 24'hFFFFFF;

// handler entries
integer    n_ent = 0;
reg [7:0]  ent_kind [0:15];                 // 0 = IRQ handler, 1 = NMI handler
reg [23:0] ent_ret  [0:15];                 // boundary PBR:PC (return address)
reg [31:0] ent_y    [0:15];
integer    wai_assert_cycle = -1;
integer    fetches = 0;

// expected-vector bookkeeping
integer    mode;
integer    kind;
// Programs that switch modes (scenario_switch): mode follows E16 and E8.
reg         mode_follows = 0;
reg [255:0] split_at = 0, want_on = 0;      // by address: the FB of a 42 FB; want_e applies
reg [1:0]   want_e [0:255];

// trigger helpers driven from the bench
reg        wai_trigger = 0;                 // assert IRQ 60 clocks into a WAI wait
reg [23:0] mv_trigger_addr = 24'hFFFFFF;    // assert IRQ when this byte is written
integer    mv_writes [0:31];
reg [23:0] mv_dst_lo = 0;
integer    mv_bytes_at_irq = -1;
integer    both_after = -1;                  // assert IRQ + NMI together at this fetch count

task entry_check(input integer k, input [15:0] haddr);
  reg [7:0] p_exp, p_got;
  reg [15:0] sp_exp, ra;
  integer frame;
  begin
    frame = (mode == M_EMU) ? 3 : 4;
    check("handler entry: a boundary fetch precedes the entry", have_b);
    // vector
    check("vector address read for this mode and kind",
          last_vec == {8'h00, (k == 1) ? v_nmi(mode) : v_irq(mode)});
    if (last_vec != {8'h00, (k == 1) ? v_nmi(mode) : v_irq(mode)})
      $display("  vector read %06x, expected %04x", last_vec, (k == 1) ? v_nmi(mode) : v_irq(mode));
    // registers at the entry
    check("PBR = 0 in the handler", `CPU_PBR == 8'h00);
    check("I = 1 in the handler", `CPU_FLAGS[2] == 1'b1);
    check("D = 0 in the handler", `CPU_FLAGS[3] == 1'b0);
    check("E16/E8 unchanged by the interrupt", `CPU_FLAGS[9:8] == b_flags[9:8]);
    check("N V M X Z C unchanged by the interrupt", (`CPU_FLAGS[7:0] & 8'hF3) == (b_flags[7:0] & 8'hF3));
    sp_exp = (mode == M_EMU) ? {8'h01, b_sp[7:0] - frame[7:0]} : b_sp - frame;
    check("S lowered by the frame size", `CPU_SP == sp_exp);
    if (`CPU_SP != sp_exp) $display("  S = %04x, expected %04x (boundary S %04x)", `CPU_SP, sp_exp, b_sp);
    // stacked bytes
    p_exp = (mode == M_EMU) ? (brk_mode ? (b_flags[7:0] | 8'h30) : ((b_flags[7:0] & 8'hEF) | 8'h20)) : b_flags[7:0];
    p_got = rd(stk(1));
    check("stacked P = P at the boundary (emulation: B = 0 for IRQ/NMI, 1 for BRK; bit 5 = 1)", p_got == p_exp);
    if (p_got != p_exp) $display("  stacked P %02x, expected %02x", p_got, p_exp);
    ra = { rd(stk(3)), rd(stk(2)) };
    check("stacked PC = the boundary PC (BRK: + 2)", ra == b_pc[15:0] + (brk_mode ? 16'd2 : 16'd0));
    if (ra != b_pc[15:0] + (brk_mode ? 16'd2 : 16'd0)) $display("  stacked PC %04x, boundary %04x", ra, b_pc[15:0]);
    if (mode != M_EMU) check("stacked PBR = the boundary PBR", rd(stk(4)) == b_pc[23:16]);
    if (n_ent < 16) begin ent_kind[n_ent] = k; ent_ret[n_ent] = b_pc; ent_y[n_ent] = b_y; end
    n_ent = n_ent + 1;
  end
endtask
function [23:0] stk(input integer k);        // stack byte S+k in the current mode
  stk = (mode == M_EMU) ? {16'h0001, `CPU_SP[7:0] + k[7:0]} : {8'h00, `CPU_SP + k[15:0]};
endfunction

integer hook_at = -1, start_cycle = 0, first_done = -1;   // bench hook (below)
integer delay_to = 0;                        // the power-up delay is cut to this many CPU states
// skip the power-up delay, then set the start state at the first opcode fetch
always @(negedge clk) if (running && !started && button_reset) begin
  if (`CPU_STATE == `ST_DELAY && `CPU_DELAY > delay_to + 2) `CPU_DELAY = delay_to;
  if (`CPU_STATE == `ST_FETCH) begin
    if (override) begin
      `CPU_PC = st_pc[15:0]; `CPU_PBR = st_pc[23:16]; `CPU_DBR = 8'h00; `CPU_DR = 16'h0000;
      `CPU_FLAGS = { 1'b0, st_e, st_p }; `CPU_SP = st_sp;
      `CPU_A = st_a; `CPU_X = st_x; `CPU_Y = st_y;
    end
    started = 1;
    last_fetch_cycle = cycle;
    start_cycle = cycle;
  end
end

// Bench hook: raise IRQ (held until the IRQ handler is entered) or a one-clock NMI pulse at clock
// hook_at after the first opcode fetch (start_cycle), at a falling edge.
reg     hook_kind = 0;                       // 0 = IRQ, 1 = NMI
integer rn_cycle = -1;                       // N1: one-clock NMI pulse set at the falling edge of this cycle
always @(negedge clk) begin
  if (dut.memory_bus_0.hook_nmi) dut.memory_bus_0.hook_nmi = 1'b0;   // NMI: one clock high
  if (rn_cycle >= 0 && cycle == rn_cycle) begin dut.memory_bus_0.hook_nmi = 1'b1; rn_cycle = -1; end
  if (running && started && !done && hook_at > 0 && cycle - start_cycle == hook_at) begin
    if (hook_kind) dut.memory_bus_0.hook_nmi = 1'b1; else dut.memory_bus_0.hook_irq = 1'b1;
    hook_at = -1;
  end
end

// vector reads
always @(posedge clk) if (running && dut.memory_bus_0.bus_enable && !dut.memory_bus_0.write_enable &&
                          dut.memory_bus_0.address[23:4] >= 20'h00FFD && dut.memory_bus_0.address[23:16] == 8'h00 &&
                          dut.memory_bus_0.address[0] == 1'b0)
  last_vec = dut.memory_bus_0.address;

// The bench raises the lines at a falling edge (poke_*), never at a rising edge where the CPU samples.
reg poke_irq = 0, poke_nmi = 0;
always @(negedge clk) begin
  if (poke_irq) begin `MEM[FB_IRQ] = 8'h01; poke_irq = 0; end
  if (poke_nmi) begin `MEM[FB_NMI] = 8'h01; poke_nmi = 0; end
end

// MVN/MVP: count writes into the destination window, raise IRQ at the trigger byte
always @(posedge clk) if (running && dut.memory_bus_0.write_enable && !dut.memory_bus_0.second) begin   // one time for each access
  if (dut.memory_bus_0.address >= mv_dst_lo && dut.memory_bus_0.address < mv_dst_lo + 32)
    mv_writes[dut.memory_bus_0.address - mv_dst_lo] = mv_writes[dut.memory_bus_0.address - mv_dst_lo] + 1;
  if (dut.memory_bus_0.address == mv_trigger_addr) begin
    poke_irq = 1;
    mv_trigger_addr = 24'hFFFFFF;
  end
end

// opcode fetch boundaries
always @(posedge clk) if (running && started && !done && `CPU_CE && `CPU_STATE == `ST_FETCH) begin : fetchmon
  reg [23:0] f;
  f = { `CPU_PBR, `CPU_PC };
  fetches = fetches + 1;
  if (mode_follows) begin
    mode = `CPU_FLAGS[9] ? (`CPU_FLAGS[8] ? M_EMU : M_N816) : (`CPU_FLAGS[8] ? M_X32 : M_X16);
    if (f[23:8] == CODE[15:8]) begin
      if (split_at[f[7:0]]) check("no instruction boundary between 42 and FB", 1'b0);
      if (want_on[f[7:0]]) check("the mode after FB or 42 FB", `CPU_FLAGS[9:8] == want_e[f[7:0]]);
    end
  end
  if (f == {8'h00, TRAP}) begin
    trapped = 1; done = 1;
    $display("FAIL: %0s: reached the unused-vector trap (wrong vector), last vector read %06x", tname, last_vec);
    fails = fails + 1;
  end else if (f == {8'h00, h_irq(mode)} || f == {8'h00, h_nmi(mode)}) begin
    if (f == {8'h00, h_irq(mode)}) dut.memory_bus_0.hook_irq = 1'b0;   // the handler "acknowledges" the hook
    entry_check(f == {8'h00, h_nmi(mode)} ? 1 : 0, f[15:0]);
    if (f == {8'h00, h_irq(mode)} && mv_bytes_at_irq < 0 && (kind == K_MVN || kind == K_MVP))
      mv_bytes_at_irq = mv_count(0);
  end else if (f == prev_fetch && f == done_pc && !dut.interrupt_request) begin
    done = 1;                               // (not if this boundary takes an interrupt instead)
  end else if (f[15:0] == h_irq(M_EMU) || f[15:0] == h_irq(M_N816) || f[15:0] == h_irq(M_X32) ||
               f[15:0] == h_nmi(M_EMU) || f[15:0] == h_nmi(M_N816) || f[15:0] == h_nmi(M_X32)) begin
    if (f[23:16] == 8'h00) begin
      $display("FAIL: %0s: entered another mode's handler at %06x (vector read %06x)", tname, f, last_vec);
      fails = fails + 1; trapped = 1; done = 1;
    end
  end
  if (f == done_pc && first_done < 0) first_done = cycle - start_cycle;
  b_pc = f; b_flags = `CPU_FLAGS; b_sp = `CPU_SP; b_y = `CPU_Y; have_b = 1;
  prev_fetch = f;
  last_fetch_cycle = cycle;
  last_op = rd(f);
  if (both_after >= 0 && fetches == both_after) begin poke_irq = 1; poke_nmi = 1; both_after = -1; end
end
function integer mv_count(input integer dummy);
  integer j, n;
  begin n = 0; for (j = 0; j < 32; j = j + 1) if (mv_writes[j] != 0) n = n + 1; mv_count = n; end
endfunction

// WAI: raise IRQ 60 clocks into the wait
always @(posedge clk) if (running && started && !done && wai_trigger && last_op == 8'hCB &&
                          cycle - last_fetch_cycle == 60) begin
  poke_irq = 1;
  wai_assert_cycle = cycle;
  wai_trigger = 0;
end

// ---------------------------------------------------------------- scenario runner
// N1: rn_on = 1 puts a one-clock NMI pulse (bench hook) on the line so that the core samples it high at
// rising edge rn_d after S1 is released (rn_d = 1: the first rising edge with S1 high; rn_d <= 0: while S1
// is still held). rn_btn / rn_state / rn_mbr record S1, the CPU state and mem_bus_reset at that edge.
// rn_started: the first opcode fetch state had already been reached (the sweep ends there).
reg     past_first_fetch = 0;          // ADAPT: see below
reg     rn_on = 0, rn_btn = 0, rn_mbr = 0, rn_seen = 0, rn_started = 0;
integer rn_d = 0, rn_state = -1;
always @(posedge clk) if (running && rn_on && !rn_seen && dut.memory_bus_0.hook_nmi) begin
  rn_seen = 1; rn_btn = button_reset; rn_state = `CPU_STATE; rn_mbr = dut.mem_bus_reset; rn_started = past_first_fetch;
end
// ADAPT: with no vector read there is no clock between the end of reset and the first opcode fetch
// state, so "started" would end the sweep before any after-reset pulse is checked. The sweep now ends
// at the first pulse sampled after the first opcode fetch step (checks more pulses, not fewer).
always @(negedge clk) past_first_fetch <= have_b;
task start_cpu;
  integer t0;
  begin
    button_reset = 0;
    repeat (6) @(posedge clk);
    started = 0; done = 0; trapped = 0; have_b = 0; prev_fetch = 24'hFFFFFF; n_ent = 0; fetches = 0;
    last_vec = 0; wai_assert_cycle = -1; mv_bytes_at_irq = -1; first_done = -1;
    dut.memory_bus_0.hook_irq = 1'b0; dut.memory_bus_0.hook_nmi = 1'b0;
    for (i = 0; i < 32; i = i + 1) mv_writes[i] = 0;
    running = 1; rn_seen = 0; rn_state = -1;
    @(negedge clk);
    if (rn_on && rn_d <= 1) begin
      rn_cycle = cycle + 1;                   // pulse from the next falling edge, S1 released 2 - rn_d edges later
      repeat (2 - rn_d) @(negedge clk);
    end
    button_reset = 1;
    if (rn_on && rn_d > 1) rn_cycle = cycle + rn_d - 1;
    t0 = cycle;
    while (!done && cycle - t0 < 400000 && !(started && cycle - last_fetch_cycle > 20000)) @(posedge clk);
    if (!done) begin
      $display("FAIL: %0s: no end (CPU state %0d, PC %02x:%04x, %0d clocks since the last fetch)",
               tname, `CPU_STATE, `CPU_PBR, `CPU_PC, cycle - last_fetch_cycle);
      fails = fails + 1;
    end
    running = 0;
  end
endtask

// expected end state helpers
reg [31:0] exp_y;
task end_check(input [31:0] a0, input [31:0] x0, input [31:0] yend, input [7:0] pend_exp, input [15:0] sp0,
               input [7:0] pbr0, input [7:0] dbr_exp);
  begin
    check("A restored", `CPU_A == a0);
    if (`CPU_A != a0) $display("  A = %08x, expected %08x", `CPU_A, a0);
    check("X as expected", `CPU_X == x0);
    if (`CPU_X != x0) $display("  X = %08x, expected %08x", `CPU_X, x0);
    check("Y as expected (no skipped or repeated INY)", `CPU_Y == yend);
    if (`CPU_Y != yend) $display("  Y = %08x, expected %08x", `CPU_Y, yend);
    check("P as expected after RTI", `CPU_FLAGS[7:0] == pend_exp);
    if (`CPU_FLAGS[7:0] != pend_exp) $display("  P = %02x, expected %02x", `CPU_FLAGS[7:0], pend_exp);
    check("E16/E8 kept", `CPU_FLAGS[9:8] == mode_e(mode));
    check("S restored", `CPU_SP == sp0);
    if (`CPU_SP != sp0) $display("  S = %04x, expected %04x", `CPU_SP, sp0);
    check("PBR restored", `CPU_PBR == pbr0);
    check("DBR as expected", `CPU_DBR == dbr_exp);
  end
endtask
function [7:0] nz(input [7:0] p, input [31:0] v, input integer bytes);
  reg [31:0] m;
  begin
    m = v & wmask(bytes);
    nz = (p & 8'h7D) | ((m == 0) ? 8'h02 : 8'h00) | ((bytes == 1 ? m[7] : bytes == 2 ? m[15] : m[31]) ? 8'h80 : 8'h00);
  end
endfunction

task scenario(input integer m, input integer k);
  reg [7:0] pbr0, p0, pfin;
  reg [23:0] base, trig_end, ret_lo, ret_hi, mvn_at;
  reg [31:0] a0, x0, y0, yfin, xfin, afin;
  reg [15:0] sp0;
  integer n_iny, xw, aw, nb, j, ok;
  begin
    mode = m; kind = k;
    $sformat(tname, "%0s/%0s", m == M_EMU ? "emu" : m == M_N816 ? "65816" : m == M_X32 ? "65832-E8=1" : "65832-E8=0",
             k == K_IRQ ? "irq" : k == K_NMI ? "nmi" : k == K_MASK ? "masked-irq" : k == K_WAI ? "wai+irq" :
             k == K_WAIM ? "wai-I=1" : k == K_NEST ? "nmi-in-irq" : k == K_MVN ? "irq-in-mvn" :
             k == K_MVP ? "irq-in-mvp" : k == K_EDGE ? "nmi-edge" : "irq+nmi");
    mem_clear; put_vectors;
    xw = xwidth(m); aw = awidth(m);
    pbr0 = (m == M_EMU) ? 8'h00 : 8'h01;
    base = {pbr0, CODE};
    sp0  = (m == M_EMU) ? 16'h01F0 : 16'h0EF0;
    a0   = 32'h89ABCDEF;
    x0   = 32'h12345678 & wmask(xw);
    y0   = 32'hFFFFFFFE & wmask(xw);               // INY wraps through 0: N and Z both exercised
    p0   = mode_p(m) | 8'hC9;                        // N V D C set, I clear, Z clear
    n_iny = 4;
    org(base);
    case (k)
      K_IRQ: begin
        b2(8'hE6, FB_IRQ); trig_end = ap;            // INC fb_irq
        for (j = 0; j < 4; j = j + 1) b1(8'hC8);     // INY x4
      end
      K_NMI: begin
        p0 = p0 | 8'h04;                             // I = 1: NMI is not masked
        b2(8'hE6, FB_NMI); trig_end = ap;
        for (j = 0; j < 4; j = j + 1) b1(8'hC8);
      end
      K_MASK: begin
        p0 = p0 | 8'h04;
        b2(8'hE6, FB_IRQ);
        for (j = 0; j < 4; j = j + 1) b1(8'hC8);
        b1(8'h58); trig_end = ap;                    // CLI: the IRQ is taken from here on
        b1(8'hC8); b1(8'hC8);
        n_iny = 6;
      end
      K_WAI: begin
        b1(8'hCB); trig_end = ap;                    // WAI
        for (j = 0; j < 4; j = j + 1) b1(8'hC8);
        wai_trigger = 1;
      end
      K_WAIM: begin
        p0 = p0 | 8'h04;
        b1(8'hCB); trig_end = ap;                    // WAI with I = 1: wakes, no vector
        b2(8'h64, FB_IRQ);                           // STZ fb_irq
        for (j = 0; j < 4; j = j + 1) b1(8'hC8);
        wai_trigger = 1;
      end
      K_NEST: begin
        `MEM[CTL_NEST] = 8'h01;
        b2(8'hE6, FB_IRQ); trig_end = ap;
        for (j = 0; j < 4; j = j + 1) b1(8'hC8);
      end
      K_MVN, K_MVP: begin
        // 32 bytes. 8-bit index: page 0 ($40 -> $80 / $5F -> $9F); wider: $3000 -> $3100
        mvn_at = ap;
        if (xw == 4) b1(k == K_MVN ? 8'h54 : 8'h44);                  // 65832 one-byte form
        else begin b1(k == K_MVN ? 8'h54 : 8'h44); b2(8'h00, 8'h00); end  // dst bank 0, src bank 0
        trig_end = ap;
        for (j = 0; j < 4; j = j + 1) b1(8'hC8);
      end
      K_EDGE: begin
        p0 = p0 | 8'h04;
        `MEM[CTL_KEEP] = 8'h01;                      // the NMI handler leaves the line high
        b2(8'hE6, FB_NMI); trig_end = ap;            // NMI 1
        b1(8'hC8); b1(8'hC8);                        // line still high: no second NMI
        b2(8'h64, FB_NMI);                           // STZ fb_nmi
        b2(8'hE6, FB_NMI);                           // NMI 2 (new edge)
        b1(8'hC8); b1(8'hC8);
      end
      K_BOTH: begin
        for (j = 0; j < 6; j = j + 1) b1(8'hC8);
        n_iny = 6;
        both_after = 3;                              // at the 3rd boundary: IRQ and NMI rise together
      end
    endcase
    done_pc = ap; b2(8'h80, 8'hFE);                  // BRA *
    // MVN/MVP data and registers
    if (k == K_MVN || k == K_MVP) begin
      if (xw == 1) begin
        for (j = 0; j < 32; j = j + 1) `MEM[8'h40 + j] = 8'hA0 ^ (j * 7);
        mv_dst_lo = 24'h000080;
        x0 = (k == K_MVN) ? 32'h40 : 32'h5F; y0 = (k == K_MVN) ? 32'h80 : 32'h9F;
      end else begin
        for (j = 0; j < 32; j = j + 1) `MEM[16'h3000 + j] = 8'hA0 ^ (j * 7);
        mv_dst_lo = 24'h003100;
        x0 = (k == K_MVN) ? 32'h3000 : 32'h301F; y0 = (k == K_MVN) ? 32'h3100 : 32'h311F;
      end
      a0 = (aw == 4) ? 32'd31 : (32'h89AB0000 | 32'd31);           // count - 1 (C, or all of A)
      if (aw == 1) a0 = 32'h89AB001F;                               // emulation: C = B:A = $001F
      // IRQ when the 8th destination byte is written (MVN: dst+7, MVP: dst_end-7)
      mv_trigger_addr = (k == K_MVN) ? mv_dst_lo + 7 : mv_dst_lo + 31 - 7;
    end
    st_pc = base; st_e = mode_e(m); st_p = p0; st_sp = sp0; st_a = a0; st_x = x0; st_y = y0;
    override = 1;
    start_cpu;

    // ---------------- end-state and sequence checks
    if (done && !trapped) begin
      case (k)
        K_MVN, K_MVP: begin
          ok = 1;
          for (j = 0; j < 32; j = j + 1)
            if (rd(mv_dst_lo + j) != (8'hA0 ^ (j * 7)) || mv_writes[j] != 1) ok = 0;
          check("block move: all 32 bytes copied, each written exactly once", ok);
          check("block move: the IRQ was taken mid-move (8..10 bytes done)", mv_bytes_at_irq >= 8 && mv_bytes_at_irq <= 10);
          if (!(mv_bytes_at_irq >= 8 && mv_bytes_at_irq <= 10)) $display("  bytes done at the IRQ: %0d", mv_bytes_at_irq);
          check("block move: one IRQ", rd(CNT_IRQ) == 1 && n_ent == 1);
          if (n_ent >= 1) check("block move: stacked PC = the MVN/MVP opcode", ent_ret[0] == mvn_at);
          xfin = (k == K_MVN) ? x0 + 32 : x0 - 32; yfin = (k == K_MVN) ? y0 + 32 + 4 : y0 - 32 + 4;
          xfin = xfin & wmask(xw); yfin = yfin & wmask(xw);
          afin = (aw == 4) ? 32'hFFFFFFFF : (a0 | 32'h0000FFFF);
          pfin = nz(p0, yfin, xw);
          end_check(afin, xfin, yfin, pfin, sp0, pbr0, 8'h00);
        end
        default: begin
          yfin = (y0 + n_iny) & wmask(xw);
          pfin = nz(p0, yfin, xw);
          if (k == K_MASK) pfin = pfin & 8'hFB;      // CLI
          end_check(a0, x0, yfin, pfin, sp0, pbr0, 8'h00);
        end
      endcase
      case (k)
        K_IRQ, K_MASK, K_WAI: begin
          check("one IRQ, no NMI", rd(CNT_IRQ) == 1 && rd(CNT_NMI) == 0 && n_ent == 1);
          if (n_ent >= 1) begin
            check("the IRQ handler was entered", ent_kind[0] == 0);
            // ADAPT: a CLI counts one instruction later on this core, so the masked-IRQ entry is
            // exactly after the instruction that follows CLI (the sibling: at CLI or one later).
            if (k == K_MASK)
              check("masked IRQ: taken exactly one instruction after CLI", ent_ret[0] == trig_end + 1);
            else
              check("taken at the first boundary after the trigger (or one later)",
                    ent_ret[0] == trig_end || ent_ret[0] == trig_end + 1);
            if (!(ent_ret[0] == trig_end || ent_ret[0] == trig_end + 1))
              $display("  boundary %06x, trigger ends at %06x", ent_ret[0], trig_end);
          end
          if (k == K_MASK && n_ent >= 1)
            check("masked IRQ: no interrupt before CLI (all 4 INY done)", ((ent_y[0] - y0) & wmask(xw)) >= 4);
          if (k == K_WAI) begin
            check("WAI: the IRQ was raised during the wait", wai_assert_cycle > 0);
            if (n_ent >= 1) check("WAI: stacked PC = the instruction after WAI", ent_ret[0] == trig_end);
          end
        end
        K_NMI: begin
          check("one NMI, no IRQ", rd(CNT_NMI) == 1 && rd(CNT_IRQ) == 0 && n_ent == 1);
          if (n_ent >= 1) begin
            check("the NMI handler was entered", ent_kind[0] == 1);
            check("NMI taken right after the trigger (or one later)", ent_ret[0] == trig_end || ent_ret[0] == trig_end + 1);
          end
        end
        K_WAIM: begin
          check("WAI with I = 1: the IRQ was raised during the wait", wai_assert_cycle > 0);
          check("WAI with I = 1: no handler entered", n_ent == 0 && rd(CNT_IRQ) == 0);
        end
        K_NEST: begin
          check("nested: one IRQ and one NMI", rd(CNT_IRQ) == 1 && rd(CNT_NMI) == 1 && n_ent == 2);
          if (n_ent >= 2) begin
            check("nested: IRQ first, then NMI", ent_kind[0] == 0 && ent_kind[1] == 1);
            check("nested: the NMI interrupted the IRQ handler (bank 0, after INC fb_nmi)",
                  ent_ret[1] == {8'h00, h_irq(m) + 16'd7} || ent_ret[1] == {8'h00, h_irq(m) + 16'd9});
            if (!(ent_ret[1] == {8'h00, h_irq(m) + 16'd7} || ent_ret[1] == {8'h00, h_irq(m) + 16'd9}))
              $display("  NMI boundary %06x", ent_ret[1]);
          end
        end
        K_EDGE: begin
          check("NMI edge: exactly two NMIs (a held line does not repeat)", rd(CNT_NMI) == 2 && n_ent == 2);
          check("NMI edge: no IRQ", rd(CNT_IRQ) == 0);
        end
        K_BOTH: begin
          check("IRQ + NMI together: both handled", rd(CNT_NMI) == 1 && rd(CNT_IRQ) == 1 && n_ent == 2);
          if (n_ent >= 2) begin
            check("IRQ + NMI together: NMI first", ent_kind[0] == 1 && ent_kind[1] == 0);
            check("IRQ + NMI together: the IRQ is taken right after the NMI's RTI (same return address)",
                  ent_ret[1] == ent_ret[0]);
          end
        end
        default: ;
      endcase
    end
    `MEM[CTL_NEST] = 0; `MEM[CTL_KEEP] = 0; wai_trigger = 0; mv_trigger_addr = 24'hFFFFFF; mv_dst_lo = 0;
    both_after = -1;
    $display("%0s: %0s", fails == fails_before ? "PASS" : "FAIL", tname);
    fails_before = fails;
  end
endtask
// reset: vector fetch from $FFFC, I = 1, emulation, M = X = 1, D = 0
task scenario_reset;
  begin
    tname = "reset";
    mode = M_EMU; kind = -1;
    mem_clear; put_vectors;
    done_pc = {8'h00, RESET_ENTRY};
    override = 0;
    start_cpu;
    override = 1;
    check("reset: first opcode fetch at $4000", done && !trapped && prev_fetch == {8'h00, RESET_ENTRY});
    if (prev_fetch != {8'h00, RESET_ENTRY}) $display("  first fetches at %06x", prev_fetch);
    check("reset: I = 1", `CPU_FLAGS[2] == 1'b1);
    check("reset: E16 = E8 = 1, M = X = 1, D = 0", `CPU_FLAGS[9:8] == 2'b11 && `CPU_FLAGS[5:4] == 2'b11 && `CPU_FLAGS[3] == 1'b0);
    check("reset: PBR = 0", `CPU_PBR == 8'h00);
    $display("%0s: %0s", fails == fails_before ? "PASS" : "FAIL", tname);
    fails_before = fails;
  end
endtask

// T20 review N1: an NMI edge while the core is in reset is dropped. The pulse is moved one clock at a time
// from 3 clocks before S1 is released to past the first instruction (power-up delay cut to 6 CPU states, so
// STATE_RESET + STATE_DELAY_LOOP last about 16 clocks). A pulse sampled with S1 low or in STATE_RESET /
// STATE_DELAY_LOOP: no NMI, the first boundaries are at the reset entry. A pulse sampled later (vector read
// in progress): exactly one NMI, through $FFFA, taken at the first boundary (entry_check), then back to the
// reset entry. Every class must occur in the sweep, which ends at the first pulse sampled at or after the
// first opcode fetch state.
task scenario_reset_nmi;
  integer d, n_in, n_inrst, n_after, bad, in_reset, f0, stop;
  begin
    tname = "reset-nmi";
    mode = M_EMU; kind = -1;
    n_in = 0; n_inrst = 0; n_after = 0; bad = 0;
    delay_to = 6; rn_on = 1;
    stop = 0;
    for (d = -3; d <= 100 && !stop; d = d + 1) begin
      mem_clear; put_vectors;
      done_pc = {8'h00, RESET_ENTRY};
      override = 0;
      rn_d = d;
      f0 = fails;
      start_cpu;
      in_reset = !rn_btn || rn_state == 0 || rn_state == `ST_DELAY;
      if (!rn_seen || rn_started) stop = 1;
      else begin
      if (!rn_btn) n_in = n_in + 1; else if (in_reset) n_inrst = n_inrst + 1; else n_after = n_after + 1;
      check("reset-nmi: the reset entry ($4000) is reached", done && !trapped);
      if (in_reset) begin
        check("reset-nmi: an NMI edge during reset is dropped (no NMI handler entry)", n_ent == 0 && rd(CNT_NMI) == 0);
      end else begin
        check("reset-nmi: an NMI edge after reset is taken once, at the first boundary",
              n_ent == 1 && ent_kind[0] == 1 && ent_ret[0] == {8'h00, RESET_ENTRY} && rd(CNT_NMI) == 1);
      end
      if (fails != f0) begin
        bad = bad + 1;
        $display("  pulse at edge %0d after S1 release: S1 %b, state %0d, mem_bus_reset %b -> %0d NMI entries, cnt_nmi %0d",
                 d, rn_btn, rn_state, rn_mbr, n_ent, rd(CNT_NMI));
      end
      end
    end
    check("reset-nmi: the sweep reached the first opcode fetch", stop);
    rn_on = 0; delay_to = 0; override = 1;
    check("reset-nmi: the sweep has pulses with S1 held, in STATE_RESET/DELAY_LOOP and after reset",
          n_in > 0 && n_inrst > 0 && n_after > 0);
    $display("%0s: %0s (%0d pulses with S1 held, %0d in STATE_RESET/DELAY_LOOP, %0d after reset, %0d bad)",
             fails == fails_before ? "PASS" : "FAIL", tname, n_in, n_inrst, n_after, bad);
    fails_before = fails;
  end
endtask

// emulation BRK: B = 1 on the stack, return address = BRK + 2, same vector and handler as IRQ
task scenario_brk;
  begin
    tname = "emu/brk-b-flag";
    mode = M_EMU; kind = -1;
    mem_clear; put_vectors;
    org(24'h000400); b2(8'h00, 8'hEA);                // BRK, signature byte
    b1(8'hC8);                                         // INY (the return lands here)
    done_pc = ap; b2(8'h80, 8'hFE);
    st_pc = 24'h000400; st_e = 2'b11; st_p = 8'h30; st_sp = 16'h01F0; st_a = 0; st_x = 0; st_y = 0;
    override = 1; brk_mode = 1;
    start_cpu;
    brk_mode = 0;
    check("BRK: the emulation IRQ/BRK handler entered once", n_ent == 1 && rd(CNT_IRQ) == 1);
    check("BRK: stacked P has B = 1 (checked at the entry; S was $01F0, P at $01EE)", (rd(24'h0001EE) & 8'h30) == 8'h30);
    check("BRK: Y = 1 after the return to BRK + 2", `CPU_Y == 1 && `CPU_SP == 16'h01F0);
    $display("%0s: %0s", fails == fails_before ? "PASS" : "FAIL", tname);
    fails_before = fails;
  end
endtask

// ---------------------------------------------------------------- I changes and the IRQ delay
// A change of I by CLI, SEI, PLP, REP or SEP counts for IRQ one instruction later; RTI at once.
// The bench raises IRQ (the hook) right after the boundary at hook_pc, held until the handler.
reg [23:0] hook_pc = 24'hFFFFFF;
reg        hook_req = 0;
always @(posedge clk) if (running && started && !done && `CPU_CE && `CPU_STATE == `ST_FETCH &&
                          { `CPU_PBR, `CPU_PC } == hook_pc) begin hook_req = 1; hook_pc = 24'hFFFFFF; end
always @(negedge clk) if (hook_req) begin dut.memory_bus_0.hook_irq = 1'b1; hook_req = 0; end

localparam D_CLI = 0, D_PLP = 1, D_REP = 2, D_SEI = 3, D_SEP = 4, D_PLPI = 5, D_CLISEI = 6, D_RTI = 7;
task scenario_delay(input integer m, input integer c);
  reg [23:0] base, want_ret;
  reg [7:0] pbr0, p0, pend, pushed;
  reg [31:0] a0, x0, y0, yfin;
  reg [15:0] sp0, sp_end, pa;
  integer xw, frame, want_iny, n_iny;
  begin
    mode = m; kind = -1;
    $sformat(tname, "%0s/delay-%0s", m == M_EMU ? "emu" : m == M_N816 ? "65816" : m == M_X32 ? "65832-E8=1" : "65832-E8=0",
             c == D_CLI ? "cli" : c == D_PLP ? "plp" : c == D_REP ? "rep" : c == D_SEI ? "sei" : c == D_SEP ? "sep" :
             c == D_PLPI ? "plp-sets-I" : c == D_CLISEI ? "cli-sei" : "rti");
    mem_clear; put_vectors;
    xw = xwidth(m); frame = (m == M_EMU) ? 3 : 4;
    pbr0 = (m == M_EMU) ? 8'h00 : 8'h01;
    base = {pbr0, CODE};
    sp0 = (m == M_EMU) ? 16'h01F0 : 16'h0EF0;
    a0 = 32'h89ABCDEF; x0 = 32'h12345678 & wmask(xw); y0 = 32'h10;
    p0 = mode_p(m); sp_end = sp0; n_iny = 2; want_iny = 0;
    org(base);
    b1(8'hEA);                                              // NOP (base)
    case (c)
      D_CLI:    begin p0 = p0 | 8'h04; pend = mode_p(m); b1(8'h58); b1(8'hC8); want_ret = ap; b1(8'hC8); want_iny = 1; end
      D_PLP:    begin p0 = p0 | 8'h04; pend = mode_p(m); `MEM[sp0 + 1] = mode_p(m); sp_end = sp0 + 1;
                  b1(8'h28); b1(8'hC8); want_ret = ap; b1(8'hC8); want_iny = 1; end
      D_REP:    begin p0 = p0 | 8'h04; pend = mode_p(m); b2(8'hC2, 8'h04); b1(8'hC8); want_ret = ap; b1(8'hC8); want_iny = 1; end
      D_SEI:    begin pend = mode_p(m) | 8'h04; b1(8'h78); want_ret = ap; b1(8'hC8); b1(8'hC8); end
      D_SEP:    begin pend = mode_p(m) | 8'h04; b2(8'hE2, 8'h04); want_ret = ap; b1(8'hC8); b1(8'hC8); end
      D_PLPI:   begin pend = mode_p(m) | 8'h04; `MEM[sp0 + 1] = mode_p(m) | 8'h04; sp_end = sp0 + 1;
                  b1(8'h28); want_ret = ap; b1(8'hC8); b1(8'hC8); end
      D_CLISEI: begin p0 = p0 | 8'h04; pend = mode_p(m) | 8'h04; b1(8'h58); b1(8'h78); want_ret = ap; b1(8'hC8); b1(8'hC8); end
      D_RTI:    begin
        p0 = p0 | 8'h04; pend = mode_p(m); n_iny = 2;
        b1(8'h40);                                          // RTI to $0500 with I = 0
        `MEM[sp0 + 1] = mode_p(m); `MEM[sp0 + 2] = 8'h00; `MEM[sp0 + 3] = 8'h05;
        if (m != M_EMU) `MEM[sp0 + 4] = pbr0;
        sp_end = sp0 + frame;
        org({pbr0, 16'h0500}); want_ret = ap; b1(8'hC8); b1(8'hC8);
      end
    endcase
    done_pc = ap; b2(8'h80, 8'hFE);
    // SEI / SEP / PLP that set I: raise IRQ during that instruction. Else: during the NOP, so it is
    // already waiting when the instruction runs.
    hook_pc = (c == D_SEI || c == D_SEP || c == D_PLPI) ? base + 1 : base;
    st_pc = base; st_e = mode_e(m); st_p = p0; st_sp = sp0; st_a = a0; st_x = x0; st_y = y0;
    override = 1;
    start_cpu;
    check("one IRQ, no NMI", done && !trapped && n_ent == 1 && rd(CNT_IRQ) == 1 && rd(CNT_NMI) == 0);
    if (n_ent >= 1) begin
      check("IRQ entry at exactly the expected instruction boundary", ent_ret[0] == want_ret);
      if (ent_ret[0] != want_ret) $display("  boundary %06x, expected %06x", ent_ret[0], want_ret);
      check("instructions run before the entry", ((ent_y[0] - y0) & wmask(xw)) == want_iny);
      pa = sp_end - (frame - 1);
      pushed = rd({8'h00, pa});
      check("I in the pushed P", pushed[2] == pend[2]);
      yfin = (y0 + n_iny) & wmask(xw);
      end_check(a0, x0, yfin, nz(pend, yfin, xw), sp_end, pbr0, 8'h00);
    end
    hook_pc = 24'hFFFFFF;
    $display("%0s: %0s", fails == fails_before ? "PASS" : "FAIL", tname);
    fails_before = fails;
  end
endtask

// ---------------------------------------------------------------- sweep (bench hook)
task bimm(input [7:0] op, input [31:0] v, input integer w);   // op #imm, w-byte operand
  integer q;
  begin b1(op); for (q = 0; q < w; q = q + 1) b1(v[8*q +: 8]); end
endtask
task sweep_data;                                              // data window $0060-$008F, counters
  integer q;
  begin
    for (q = 0; q < 48; q = q + 1) `MEM[16'h0060 + q] = (q * 13 + 5) & 8'hFF;
    `MEM[CNT_IRQ] = 0; `MEM[CNT_NMI] = 0; `MEM[FB_IRQ] = 0; `MEM[FB_NMI] = 0;
  end
endtask
reg [31:0] sw_a, sw_x, sw_y; reg [10:0] sw_p; reg [15:0] sw_s; reg [7:0] sw_pbr, sw_dbr;
reg [7:0]  sw_mem [0:47];
integer    sw_len, sw_runs, sw_bad;
reg [8*32-1:0] sw_name;
// The program in memory, first without an interrupt (the reference), then once
// for each clock from its first opcode fetch to its end.
task sweep_runs(input integer is_nmi);
  integer c, q, ok;
  begin
    // reference run: no interrupt
    $sformat(tname, "%0s-%0s-reference", sw_name, is_nmi ? "nmi" : "irq");
    sweep_data; hook_at = -1;
    start_cpu;
    check("sweep reference: ends at its BRA * without an interrupt", done && !trapped && n_ent == 0);
    sw_a = `CPU_A; sw_x = `CPU_X; sw_y = `CPU_Y; sw_p = `CPU_FLAGS; sw_s = `CPU_SP; sw_pbr = `CPU_PBR; sw_dbr = `CPU_DBR;
    for (q = 0; q < 48; q = q + 1) sw_mem[q] = `MEM[16'h0060 + q];
    sw_len = first_done;
    $display("%0s: %0s (%0d clocks to the end loop)", fails == fails_before ? "PASS" : "FAIL", tname, sw_len);
    fails_before = fails;
    // one run per clock offset
    $sformat(tname, "%0s-%0s", sw_name, is_nmi ? "nmi" : "irq");
    sw_bad = 0;
    for (c = 1; c <= sw_len; c = c + 1) begin
      sweep_data;
      hook_kind = is_nmi; hook_at = c;
      start_cpu;
      ok = done && !trapped && n_ent == 1 && (n_ent < 1 || ent_kind[0] == is_nmi) &&
           `MEM[is_nmi ? CNT_NMI : CNT_IRQ] == 1 && `MEM[is_nmi ? CNT_IRQ : CNT_NMI] == 0 &&
           `CPU_A == sw_a && `CPU_X == sw_x && `CPU_Y == sw_y && `CPU_FLAGS == sw_p && `CPU_SP == sw_s &&
           `CPU_PBR == sw_pbr && `CPU_DBR == sw_dbr;
      for (q = 0; q < 48; q = q + 1) if (`MEM[16'h0060 + q] != sw_mem[q]) ok = 0;
      check("sweep: one handler entry, end state and data as the reference", ok);
      if (!ok) begin
        sw_bad = sw_bad + 1;
        if (sw_bad <= 3)
          $display("  offset %0d: done %0d trapped %0d entries %0d cnt irq %0d nmi %0d; A %08x/%08x X %08x/%08x Y %08x/%08x P %03x/%03x S %04x/%04x",
                   c, done, trapped, n_ent, `MEM[CNT_IRQ], `MEM[CNT_NMI], `CPU_A, sw_a, `CPU_X, sw_x, `CPU_Y, sw_y,
                   `CPU_FLAGS, sw_p, `CPU_SP, sw_s);
      end
    end
    hook_at = -1;
    $display("%0s: %0s (%0d offsets, %0d bad)", fails == fails_before ? "PASS" : "FAIL", tname, sw_len, sw_bad);
    fails_before = fails;
  end
endtask

task scenario_sweep(input integer m, input integer is_nmi);
  reg [23:0] base, sub;
  reg [7:0] pbr0;
  integer xw, aw;
  begin
    mode = m; kind = -1;
    xw = xwidth(m); aw = awidth(m);
    pbr0 = (m == M_EMU) ? 8'h00 : 8'h01;
    base = {pbr0, CODE}; sub = {pbr0, CODE + 16'h0100};
    mem_clear; put_vectors;
    org(base);
    b1(8'hC8);                                      // INY
    bimm(8'hA9, 32'h0000005A, aw);                  // LDA #$5A
    b1(8'h8D); b2(8'h60, 8'h00);                    // STA $0060
    b1(8'hC8);                                      // INY
    b1(8'h18);                                      // CLC
    b2(8'h65, 8'h61);                               // ADC $61
    b1(8'h8D); b2(8'h64, 8'h00);                    // STA $0064
    b1(8'h20); b2(sub[7:0], sub[15:8]);             // JSR sub
    b1(8'h48);                                      // PHA
    b1(8'hEE); b2(8'h68, 8'h00);                    // INC $0068
    b1(8'h68);                                      // PLA
    bimm(8'hA2, 32'h70, xw); bimm(8'hA0, 32'h80, xw); bimm(8'hA9, 32'd3, aw);
    if (xw == 4) b1(8'h54); else begin b1(8'h54); b2(8'h00, 8'h00); end   // MVN: $0070-73 -> $0080-83
    b1(8'hC8); b1(8'hC8);                           // INY x2
    done_pc = ap; b2(8'h80, 8'hFE);                 // BRA *
    org(sub); b1(8'hC8); b1(8'hCE); b2(8'h69, 8'h00); b1(8'h60);   // INY, DEC $0069, RTS
    st_pc = base; st_e = mode_e(m); st_p = mode_p(m); st_sp = (m == M_EMU) ? 16'h01F0 : 16'h0EF0;
    st_a = 0; st_x = 0; st_y = 0;
    override = 1;
    $sformat(sw_name, "%0s/sweep", m == M_EMU ? "emu" : m == M_N816 ? "65816" : m == M_X32 ? "65832-E8=1" : "65832-E8=0");
    sweep_runs(is_nmi);
  end
endtask

// 42 FB (XFE) and FB (XCE) through all modes, with an interrupt at each clock.
// 42 FB is one instruction: the interrupt comes before the 42 or after the FB,
// and it uses the vector of the mode at that boundary. fetchmon checks that no
// boundary is at an FB byte (split_at).
task bxfe;
  begin b1(8'h42); split_at[ap[7:0]] = 1; b1(8'hFB); end
endtask
task mode_is(input [1:0] e);                    // the mode that this address must run in
  begin want_e[ap[7:0]] = e; want_on[ap[7:0]] = 1; end
endtask
task scenario_switch(input integer is_nmi);
  begin
    mode = M_EMU; kind = -1;
    mem_clear; put_vectors;
    split_at = 0; want_on = 0;
    org({8'h00, CODE});
    mode_is(2'b11); b1(8'h18); b1(8'hB8); bxfe;                   // CLC, CLV, XFE
    mode_is(2'b00); b1(8'hC8); b1(8'h38); b1(8'hB8); bxfe;        // INY, SEC, CLV, XFE
    mode_is(2'b01); b2(8'hC2, 8'h30); bimm(8'hA9, 32'h12345678, 4); b1(8'hC8);   // REP #$30, LDA #, INY
    b1(8'h18); b2(8'hE2, 8'h40); bxfe;                            // CLC, SEP #$40, XFE
    mode_is(2'b10); b1(8'hC8); b1(8'h18); b1(8'hB8); b1(8'hFB);      // INY, CLC, CLV, XCE
    mode_is(2'b10); b2(8'h42, 8'hEA); b1(8'h38); b1(8'hFB);          // WDM #$EA, SEC, XCE
    mode_is(2'b11); b1(8'hC8); b1(8'h18); b1(8'hFB);                 // INY, CLC, XCE
    mode_is(2'b10); b1(8'h38); b1(8'hB8); bxfe;                   // SEC, CLV, XFE
    mode_is(2'b01); b1(8'hC8); b1(8'h38); b2(8'hE2, 8'h40); bxfe; // INY, SEC, SEP #$40, XFE
    mode_is(2'b11); b1(8'hC8); b1(8'h38); b2(8'hE2, 8'h40); bxfe; // INY, SEC, SEP #$40, XFE: stays
    mode_is(2'b11); b1(8'hC8); b2(8'h42, 8'h00);                  // INY, WDM #0
    done_pc = ap; b2(8'h80, 8'hFE);                               // BRA *
    st_pc = {8'h00, CODE}; st_e = mode_e(M_EMU); st_p = mode_p(M_EMU); st_sp = 16'h01F0;
    st_a = 0; st_x = 0; st_y = 0;
    override = 1; mode_follows = 1; sw_name = "mode switches";
    sweep_runs(is_nmi);
    check("mode switches: Y = 7, A = $12345678, 6502 emulation at the end",
          sw_y == 7 && sw_a == 32'h12345678 && sw_p[9:8] == 2'b11 && sw_s == 16'h01F0);
    mode_follows = 0; split_at = 0; want_on = 0;
  end
endtask

// X and Y have 32 bits, then the program goes to 65816 mode, moves 6 bytes and
// goes back. The 65816 handler saves X and Y as 16 bits and uses 8 bits in
// between. Bits 31:16 are 0 all the time in 65816 mode, so the result does not
// depend on the time of the interrupt.
task scenario_xy(input integer is_nmi);
  begin
    mode = M_X32; kind = -1;
    mem_clear; put_vectors;
    split_at = 0; want_on = 0;
    org({8'h00, is_nmi ? h_nmi(M_N816) : h_irq(M_N816)});
    b2(8'hC2, 8'h30); b1(8'h48); b1(8'hDA); b1(8'h5A);            // REP #$30, PHA, PHX, PHY
    b2(8'hE2, 8'h30);                                             // SEP #$30
    b2(8'hE6, is_nmi ? CNT_NMI : CNT_IRQ);                        // INC the counter
    b2(8'h64, is_nmi ? FB_NMI : FB_IRQ);                          // STZ the source
    b2(8'hC2, 8'h30); b1(8'h7A); b1(8'hFA); b1(8'h68); b1(8'h40); // REP #$30, PLY, PLX, PLA, RTI
    org({8'h00, CODE});
    bimm(8'hA2, 32'h12341000, 4); bimm(8'hA0, 32'h56783000, 4);   // LDX #, LDY #
    b1(8'h18); b2(8'hE2, 8'h40); bxfe;                            // CLC, SEP #$40, XFE
    mode_is(2'b10); bimm(8'hA9, 32'd5, 2);                        // LDA #5
    b1(8'h54); b2(8'h00, 8'h00);                                  // MVN
    b1(8'h38); b1(8'hB8); bxfe;                                   // SEC, CLV, XFE
    mode_is(2'b01); b1(8'hC8);                                    // INY
    done_pc = ap; b2(8'h80, 8'hFE);                               // BRA *
    st_pc = {8'h00, CODE}; st_e = mode_e(M_X32); st_p = mode_p(M_X32); st_sp = 16'h0EF0;
    st_a = 0; st_x = 0; st_y = 0;
    override = 1; mode_follows = 1; sw_name = "X and Y through 65816 mode";
    sweep_runs(is_nmi);
    check("X = $00001006, Y = $00003007 at the end", sw_x == 32'h00001006 && sw_y == 32'h00003007);
    mode_follows = 0; split_at = 0; want_on = 0;
  end
endtask

integer mm, kk;
initial begin
  repeat (4) @(posedge clk);
  scenario_reset;
  scenario_reset_nmi;
  for (mm = 0; mm < 4; mm = mm + 1)
    for (kk = 0; kk <= K_BOTH; kk = kk + 1)
      scenario(mm, kk);
  scenario_brk;
  for (mm = 0; mm < 4; mm = mm + 1)
    for (kk = D_CLI; kk <= D_RTI; kk = kk + 1)
      scenario_delay(mm, kk);
  for (mm = 0; mm < 4; mm = mm + 1) begin
    scenario_sweep(mm, 0);
    scenario_sweep(mm, 1);
  end
  scenario_switch(0);
  scenario_switch(1);
  scenario_xy(0);
  scenario_xy(1);
  if (fails == 0) $display("tb_irq: ALL TESTS PASSED (%0d checks)", checks);
  else $display("tb_irq: %0d FAILED (%0d checks)", fails, checks);
  $finish;
end

initial begin #2_000_000_000; $display("FAIL: global timeout"); $display("tb_irq: TIMEOUT"); $finish; end
endmodule

// ======================================================================
// memory_bus model: 128 KB RAM (banks 0 and 1, address[16:0]) with the T20 interrupt outputs.
// Same timing as w65c832/tb/flat_memory_bus.v (rtl/ram.v): registered read on every raw_clk edge.
// ======================================================================
module memory_bus
#(parameter ROM_FILE = "unused",
`ifdef SYS_CPU
  parameter ROM_AW = 12,
`endif
  parameter UART_CLKS_PER_BIT = 1250)
(
  input [23:0] address,
  input  [7:0] data_in,
  output [7:0] data_out,
  input  bus_enable,
  input  write_enable,
  output bus_halt,
  input [23:0] early_address,
  input  [7:0] early_data_in,
  input  early_write,
  output bus_fast,
  input  clk,
  input  raw_clk,
  output speaker_p,
  output speaker_m,
`ifdef TANG_NANO_9K
  output [7:0] port0,
`endif
  output ioport_0,
  output ioport_1,
  output ioport_2,
  output ioport_3,
  output ioport_4,
  input  button_0,
  output spi_clk_0,
  output spi_mosi_0,
  input  spi_miso_0,
  output spi_cs_1,
  output spi_clk_1,
  output spi_mosi_1,
  input  spi_miso_1,
  output uart_tx_0,
  input  uart_rx_0,
  output sd_card_di,
  input  sd_card_do,
  output sd_card_clk,
  output sd_card_cs,
`ifdef SYS_CPU
  input  cpu_ce,
  output vid_en,
  output vid_we,
  output [14:0] vid_addr,
  output [7:0]  vid_wdata,
  input  [7:0]  vid_rdata,
  input         vblank,      // T20: the system copy's vblank input (unused here)
  input         ps2_clk,     // T31: the system copy's PS/2 inputs (unused here)
  input         ps2_data,
`endif
  input  reset,
  output irq,          // T20
  output nmi           // T20
);
reg [7:0] mem [0:131071];
assign bus_halt = 1'b0;
assign speaker_p = 0, speaker_m = 0;
`ifdef TANG_NANO_9K
assign port0 = 8'h00;
`endif
assign ioport_0 = 0, ioport_1 = 0, ioport_2 = 0, ioport_3 = 0, ioport_4 = 0;
assign spi_clk_0 = 0, spi_mosi_0 = 0, spi_cs_1 = 1, spi_clk_1 = 0, spi_mosi_1 = 0;
assign uart_tx_0 = 1;
assign sd_card_di = 1, sd_card_clk = 0, sd_card_cs = 1;
`ifdef SYS_CPU
assign vid_en = 0, vid_we = 0, vid_addr = 0, vid_wdata = 0;
`endif
reg hook_irq = 1'b0, hook_nmi = 1'b0;   // bench hook (tb_irq drives them)
assign irq = mem[17'h000F8][0] | hook_irq;
assign nmi = mem[17'h000FC][0] | hook_nmi;
integer bad_bank = 0;
// Fast addresses are as RAM and ROM on the chip: the edge that starts an access has the early
// address and does the write, and the data is there in the first clock. Slow addresses are as
// the I/O registers: they see an access in its first clock, and the data is there in the next
// one. In each other clock data_out is a wrong byte, so a CPU that takes data too early fails.
// An address with an odd number of 1 bits is slow.
reg       second = 0;              // not the first clock of an access
reg [7:0] fast_data = 0, slow_data = 0;
assign bus_fast = !(^address);
assign data_out = !bus_enable || write_enable || !(bus_fast || second) ? ~fast_data :
                  bus_fast ? fast_data : slow_data;
always @(posedge raw_clk) begin
  second <= bus_enable;
  if (early_write && !(^early_address)) mem[early_address[16:0]] <= early_data_in;
  else if (bus_enable && write_enable && !bus_fast && !second) mem[address[16:0]] <= data_in;
  if (!early_write) fast_data <= mem[early_address[16:0]];
  slow_data <= mem[address[16:0]];
  if ((bus_enable || write_enable) && !second && address[23:17] != 0) begin
    if (bad_bank < 5) $display("FAIL: memory model: access outside banks 0-1 at %06x", address);
    bad_bank = bad_bank + 1;
  end
end
endmodule
