// tb_opcodes: targeted, self-checking opcode tests for the W65C832 core
// (tickets T14 and T19). One small hand-assembled program per behaviour,
// each labelled with the finding ID from review/compliance/findings.csv
// (F1-F29). The emulation-mode tests are the ones from
// review/compliance/tb/tb_opcodes.v (which stays as the record of the
// prototype); the native-mode tests (F2, F3, F6, F13, F17, F18, F19 16-bit,
// F28 TDC/TSC, F29 XCE) are new here. After the independent review of
// ba7f35e: F31 (TXS 8-bit X), F32 (abs,X/abs,Y bank = DBR), F33 (indirect
// pointers in bank 0), F34 (X = 1 clears the X/Y high bytes), F35 (reset
// clears N), F39 (MVN/MVP operand order: destination bank first, WDC),
// plus coverage: the data bank of every data addressing mode
// with DBR != 0 (from a 24-bit address trace), direct-page wrap with D != 0,
// native BRK/COP/RTI, 32-bit decimal SBC and bus stalls (bus_halt) during
// decimal ADC/SBC. After the second review (of 1fbfddb): F40 (MVN/MVP with
// 8-bit X/Y wrap in page 0), F41 (DBR applies in emulation mode, every DBR
// data mode) and F42 (65832 one-byte MVN/MVP: X/Y step as full registers
// across 64K banks, the count is A at its width). T42 (N1): BRK and COP use
// the vector of each mode (6502 emulation $FFFE/$FFF4, 65816 $FFE6/$FFE4,
// 65832 native $FFD6/$FFD4, W65C832 datasheet Table 6-2); every BRK/COP test
// points the other modes' vectors at a wrong-path loop.
//
// CPU wiring: tb/flat_memory_bus.v (flat 64 KB RAM, same module name and
// ports as rtl/memory_bus.v; bank bits are ignored for data but every access
// outside bank 0 is counted). Compiled with rtl/w65c832.v, addressing_mode.v
// and reg_mode.v. With -DSYS_CPU (system/sim.ps1) the same tests run on
// system/rtl/w65c832.v.
//
// For each test: clear RAM, poke the program at $0400 (and data), reset the
// CPU, start at $0400 and run until the program reaches its "JMP *" end trap,
// the CPU stops fetching opcodes (hang/halt), or a cycle limit. Then check
// registers and memory. Prints "PASS: <test>" / "FAIL: <test> ..." and
// "tb_opcodes: ALL TESTS PASSED" or "tb_opcodes: FAILED".
`timescale 1ns/1ps
module tb_opcodes;

reg clk = 0;
always #18.518 clk = ~clk;
reg button_reset = 0;
// ADAPT: this core calls the CPU step enable cpu_enable (the sibling: cpu_ce).
wire cpu_ce = dut.cpu_enable;

w65c832 dut (
  .raw_clk(clk), .sd_card_do(1'b1), .button_reset(button_reset), .button_halt(1'b1),
  .button_program_select(1'b1), .button_0(1'b0), .spi_miso_0(1'b1), .spi_miso_1(1'b1),
`ifdef SYS_CPU
  .vid_rdata(8'h00),
`endif
  .uart_rx_0(1'b1), .irq(1'b0), .nmi(1'b0)
);

integer errors = 0, tests = 0;
integer xv;
integer cycle = 0;
always @(posedge clk) cycle <= cycle + 1;

// ---------------- helpers ----------------
integer pp;                  // program pointer for emit()
integer k;

task poke(input [15:0] a, input [7:0] d);
  dut.memory_bus_0.mem[a] = d;
endtask

function [7:0] peek(input [15:0] a);
  peek = dut.memory_bus_0.mem[a];
endfunction

task emit(input [7:0] b);
  begin poke(pp[15:0], b); pp = pp + 1; end
endtask

task emit2(input [7:0] b0, input [7:0] b1);
  begin emit(b0); emit(b1); end
endtask

task emit3(input [7:0] b0, input [7:0] b1, input [7:0] b2);
  begin emit(b0); emit(b1); emit(b2); end
endtask

task emit5(input [7:0] b0, input [7:0] b1, input [7:0] b2, input [7:0] b3, input [7:0] b4);
  begin emit(b0); emit(b1); emit(b2); emit(b3); emit(b4); end
endtask

// Mode preambles (from reset = 6502 emulation, M = X = 1).
//   65816 native: CLC; XCE                      E16 = 1, E8 = 0
//   65832 native: CLC; XCE; CLV; XFE (42 FB)    E16 = 0, E8 = 1 (32-bit A
//                 possible with M = 0, 32-bit X/Y with X = 0). XCE leaves the
//                 old E8 = 1 in C.
task emit_native16;
  begin emit(8'h18); emit(8'hfb); end
endtask
task emit_native32;
  begin emit(8'h18); emit(8'hfb); emit(8'hb8); emit2(8'h42, 8'hfb); end
endtask

task clear_ram;
  for (k = 0; k < 65536; k = k + 1) dut.memory_bus_0.mem[k] = 8'h00;
endtask

// Ends the program with JMP * and returns the trap address in end_pc.
reg [15:0] end_pc;
task emit_end;
  begin end_pc = pp; emit(8'h4c); emit(pp[7:0] - 8'd1); emit(pp[15:8]); end
endtask

// Run status
localparam R_TRAP = 0, R_HANG = 1, R_TIMEOUT = 2;
integer run_result;
reg [23:0] last_fetch, fetch;
integer fetches, last_fetch_cycle;

// First pointer read of JMP (abs) / JMP (abs,X) / JML [abs] / JSR (abs,X):
// mem_address while the core is in STATE_JMP_ABS_3 (56).
reg [23:0] jmp_ptr;
reg jmp_ptr_seen = 0;
always @(posedge clk)
  if (cpu_ce && dut.state == 56 && !jmp_ptr_seen) begin
    jmp_ptr = dut.mem_address;
    jmp_ptr_seen = 1;
  end

// Data access trace (F31-F37 review): the full 24-bit mem_address of every
// operand/data read (STATE_FETCH_IMMEDIATE_1, 16), indirect pointer read
// (STATE_FETCH_INDIRECT_3, 8), data write (STATE_WRITEBACK_MEM_1, 28) and
// block move read (STATE_MOVE_BLOCK_3, 49) and write (STATE_MOVE_BLOCK_5, 51).
// flat_memory_bus ignores the bank for the data, so this is how the tests
// see which bank an access went to. Cleared by run.
reg [23:0] tr_addr [0:255];
reg [5:0]  tr_state [0:255];
integer tr_n = 0;
always @(posedge clk)
  if (cpu_ce && !dut.mem_bus_halted &&
      (dut.state == 16 || dut.state == 8 || dut.state == 28 || dut.state == 49 || dut.state == 51) &&
      tr_n < 256) begin
    tr_addr[tr_n] = dut.mem_address; tr_state[tr_n] = dut.state; tr_n = tr_n + 1;
  end
// An access in state st to address a was seen.
function seen(input [5:0] st, input [23:0] a);
  integer q;
  begin
    seen = 0;
    for (q = 0; q < tr_n; q = q + 1) if (tr_state[q] == st && tr_addr[q] == a) seen = 1;
  end
endfunction
// Seen at a, and no access in state st to the same 16-bit address in another bank.
function only(input [5:0] st, input [23:0] a);
  integer q;
  begin
    only = seen(st, a);
    for (q = 0; q < tr_n; q = q + 1)
      if (tr_state[q] == st && tr_addr[q][15:0] == a[15:0] && tr_addr[q][23:16] != a[23:16]) only = 0;
  end
endfunction
// Number of accesses in state st outside bank 0.
function integer high_in(input [5:0] st);
  integer q;
  begin
    high_in = 0;
    for (q = 0; q < tr_n; q = q + 1) if (tr_state[q] == st && tr_addr[q][23:16] != 8'h00) high_in = high_in + 1;
  end
endfunction

// Bus stall injection (F31-F37 review): with stall_en = 1, flat_memory_bus
// asserts bus_halt (mem_bus_halted) on pseudo-random clocks, so the
// CPU holds its state in the middle of instructions, including STATE_DECIMAL
// (57). stall_dec counts CPU clock enables spent halted in STATE_DECIMAL.
reg stall_en = 0;
reg [15:0] lfsr = 16'hace1;
integer stall_dec = 0, stall_all = 0;
always @(posedge clk) begin
  lfsr <= { lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10] };
  // ~50% of clocks, ~75% while the CPU is in STATE_DECIMAL
  dut.memory_bus_0.halt_req <= stall_en && (lfsr[0] || (dut.state == 57 && lfsr[1]));
  if (cpu_ce && dut.mem_bus_halted) begin
    stall_all = stall_all + 1;
    if (dut.state == 57) stall_dec = stall_dec + 1;
  end
end

// T46: bus log. One entry per bus cycle the CPU starts: the first clock with
// mem_bus_enable set (between two accesses it is always 0 for a clock);
// bl_we = mem_write_enable (0 = a read). Cleared by run after the reset vector
// fetch, so it holds the program's accesses only. Used by the T46 tests.
reg [15:0] bl_addr [0:4095];
reg        bl_we   [0:4095];
integer bl_n = 0;
reg bl_before = 0;
always @(posedge clk) begin
  if (bl_before === 1'b0 && dut.mem_bus_enable === 1'b1 && bl_n < 4096) begin
    bl_addr[bl_n] = dut.mem_address[15:0]; bl_we[bl_n] = dut.mem_write_enable; bl_n = bl_n + 1;
  end
  bl_before <= dut.mem_bus_enable;
end
// Reads / writes of the w bytes at a.
function integer bl_reads_in(input [15:0] a, input integer w);
  integer q;
  begin
    bl_reads_in = 0;
    for (q = 0; q < bl_n; q = q + 1)
      if (!bl_we[q] && bl_addr[q] >= a && bl_addr[q] < a + w) bl_reads_in = bl_reads_in + 1;
  end
endfunction
function integer bl_writes_in(input [15:0] a, input integer w);
  integer q;
  begin
    bl_writes_in = 0;
    for (q = 0; q < bl_n; q = q + 1)
      if (bl_we[q] && bl_addr[q] >= a && bl_addr[q] < a + w) bl_writes_in = bl_writes_in + 1;
  end
endfunction
function integer bl_writes_total(input dummy);
  integer q;
  begin
    bl_writes_total = 0;
    for (q = 0; q < bl_n; q = q + 1) if (bl_we[q]) bl_writes_total = bl_writes_total + 1;
  end
endfunction
// Every read of the w bytes at a comes before the first write of them.
function bl_order_ok(input [15:0] a, input integer w);
  integer q, last_rd, first_wr;
  begin
    last_rd = -1; first_wr = 1 << 30;
    for (q = 0; q < bl_n; q = q + 1)
      if (bl_addr[q] >= a && bl_addr[q] < a + w) begin
        if (!bl_we[q]) last_rd = q;
        else if (q < first_wr) first_wr = q;
      end
    bl_order_ok = last_rd < first_wr;
  end
endfunction

// The writes of the w bytes at a go from the highest address to the lowest.
function bl_writes_down(input [15:0] a, input integer w);
  integer q, last;
  begin
    bl_writes_down = 1; last = a + w;
    for (q = 0; q < bl_n; q = q + 1)
      if (bl_we[q] && bl_addr[q] >= a && bl_addr[q] < a + w) begin
        if (bl_addr[q] != last - 1) bl_writes_down = 0;
        last = bl_addr[q];
      end
  end
endfunction

localparam [31:0] T46_PA = 32'ha4a3a2a1, T46_PX = 32'hb4b3b2b1, T46_PY = 32'hc4c3c2c1;
integer t46_cfg, t46_i, t46_w, t46_wm, t46_wx, t46_n;
reg [15:0] t46_t;
reg [7:0]  t46_op;
reg [31:0] t46_expect, t46_v, t46_mask;
reg t46_ok;
reg [8*64-1:0] t46_name;
reg [8*96-1:0] t46_det;

function [8*5-1:0] t46_cfg_name(input integer c);
  t46_cfg_name = c == 0 ? "emu" : c == 1 ? "n16" : c == 2 ? "x32" : "x32a8";
endfunction

// The 24 store opcodes (as the T41 X/Z monitor's list).
function [7:0] t46_store_op(input integer i);
  case (i)
    0: t46_store_op = 8'h81;  1: t46_store_op = 8'h83;  2: t46_store_op = 8'h85;  3: t46_store_op = 8'h87;
    4: t46_store_op = 8'h8d;  5: t46_store_op = 8'h8f;  6: t46_store_op = 8'h91;  7: t46_store_op = 8'h92;
    8: t46_store_op = 8'h93;  9: t46_store_op = 8'h95; 10: t46_store_op = 8'h97; 11: t46_store_op = 8'h99;
   12: t46_store_op = 8'h9d; 13: t46_store_op = 8'h9f;                                                  // STA
   14: t46_store_op = 8'h86; 15: t46_store_op = 8'h8e; 16: t46_store_op = 8'h96;                        // STX
   17: t46_store_op = 8'h84; 18: t46_store_op = 8'h8c; 19: t46_store_op = 8'h94;                        // STY
   20: t46_store_op = 8'h64; 21: t46_store_op = 8'h74; 22: t46_store_op = 8'h9c; default: t46_store_op = 8'h9e; // STZ
  endcase
endfunction

// The 28 read-modify-write memory opcodes.
function [7:0] t46_rmw_op(input integer i);
  reg [7:0] base [0:5];
  begin
    if (i < 24) begin
      base[0] = 8'h06; base[1] = 8'h26; base[2] = 8'h46; base[3] = 8'h66; base[4] = 8'hc6; base[5] = 8'he6;
      t46_rmw_op = base[i / 4] + (i % 4) * 8;   // dp, abs, dp,X, abs,X
    end else
      case (i)
        24: t46_rmw_op = 8'h04; 25: t46_rmw_op = 8'h0c; 26: t46_rmw_op = 8'h14; default: t46_rmw_op = 8'h1c;
      endcase
  end
endfunction

// Mode preamble of configuration t46_cfg.
task t46_preamble;
  case (t46_cfg)
    0: ;
    1: begin emit_native16; emit2(8'hc2, 8'h30); end    // A16 X16
    2: begin emit_native32; emit2(8'hc2, 8'h30); end    // A32 X32
    default: begin emit_native32; emit2(8'hc2, 8'h10); end   // A8 X32
  endcase
endtask

// op #imm with a w-byte operand.
task t46_imm(input [7:0] op, input [31:0] v, input integer w);
  integer q;
  begin emit(op); for (q = 0; q < w; q = q + 1) emit(v[8*q +: 8]); end
endtask

task t46_fill(input [15:0] a, input integer w, input [7:0] v);
  integer q;
  for (q = 0; q < w; q = q + 1) poke(a + q, v);
endtask

// One store: pointers in the direct page, X = 2, Y = 1 (or the value for
// STX/STY), A = T46_PA; t46_t = the target address. Target and the byte after
// it start as $EE.
task t46_store_prog(input [7:0] op);
  begin
    clear_ram; pp = 16'h0400;
    poke(16'h0012, 8'h00); poke(16'h0013, 8'h20);                          // (dp,X): $10 + X
    poke(16'h0014, 8'h00); poke(16'h0015, 8'h20); poke(16'h0016, 8'h00);   // [dp]
    poke(16'h0018, 8'h00); poke(16'h0019, 8'h20);                          // (dp),Y
    poke(16'h001a, 8'h00); poke(16'h001b, 8'h20);                          // (dp)
    poke(16'h021f, 8'h00); poke(16'h0220, 8'h20);                          // (sr,S),Y: S ($01FF) + $20
    case (op)
      8'h83:                      t46_t = 16'h020f;      // sr,S: S + $10
      8'h85, 8'h86, 8'h84, 8'h64: t46_t = 16'h0040;      // dp
      8'h95, 8'h94, 8'h74:        t46_t = 16'h0042;      // dp,X
      8'h96:                      t46_t = 16'h0041;      // dp,Y
      8'h91, 8'h93, 8'h97, 8'h99: t46_t = 16'h2001;      // ,Y
      8'h9d, 8'h9f, 8'h9e:        t46_t = 16'h2002;      // abs,X / long,X
      default:                    t46_t = 16'h2000;      // (dp,X), [dp], abs, long, (dp)
    endcase
    t46_fill(t46_t, 5, 8'hee);
    t46_preamble;
    t46_imm(8'ha2, (op == 8'h86 || op == 8'h8e || op == 8'h96) ? T46_PX : 32'd2, t46_wx);   // ldx
    t46_imm(8'ha0, (op == 8'h84 || op == 8'h8c || op == 8'h94) ? T46_PY : 32'd1, t46_wx);   // ldy
    t46_imm(8'ha9, T46_PA, t46_wm);                                                           // lda
    emit(op);
    case (op)
      8'h81:                      emit(8'h10);
      8'h83:                      emit(8'h10);
      8'h87, 8'h97:               emit(8'h14);
      8'h91:                      emit(8'h18);
      8'h92:                      emit(8'h1a);
      8'h93:                      emit(8'h20);
      8'h85, 8'h95, 8'h86, 8'h96, 8'h84, 8'h94, 8'h64, 8'h74: emit(8'h40);
      8'h8f, 8'h9f:               begin emit(8'h00); emit(8'h20); emit(8'h00); end
      default:                    begin emit(8'h00); emit(8'h20); end   // abs, abs,X, abs,Y
    endcase
    emit_end;
  end
endtask

// One read-modify-write: X = 2, A = T46_PA, C = 0; target bytes $41, then $EE.
task t46_rmw_prog(input [7:0] op);
  begin
    clear_ram; pp = 16'h0400;
    case (op[4:3])
      2'b00: t46_t = 16'h0040;                                  // dp
      2'b01: t46_t = 16'h2000;                                  // abs
      2'b10: t46_t = op[1] ? 16'h0042 : 16'h0040;               // dp,X / TRB dp ($14)
      default: t46_t = op[1] ? 16'h2002 : 16'h2000;             // abs,X / TRB abs ($1C)
    endcase
    t46_fill(t46_t, t46_wm, 8'h41);
    poke(t46_t + t46_wm, 8'hee);
    t46_preamble;
    t46_imm(8'ha2, 32'd2, t46_wx);
    t46_imm(8'ha9, T46_PA, t46_wm);
    emit(8'h18);                                                // clc
    emit(op);
    if (op[3]) begin emit(8'h00); emit(8'h20); end else emit(8'h40);
    emit_end;
  end
endtask

// Pushes: PHA PHX PHY PHP PHB PHD PHK PEA PEI PER, then JSR to the end trap.
task t46_push_prog;
  begin
    clear_ram; pp = 16'h0400;
    t46_preamble;
    t46_imm(8'ha9, T46_PA, t46_wm);
    t46_imm(8'ha2, T46_PX, t46_wx);
    t46_imm(8'ha0, T46_PY, t46_wx);
    emit(8'h48); emit(8'hda); emit(8'h5a); emit(8'h08); emit(8'h8b); emit(8'h0b); emit(8'h4b);
    emit3(8'hf4, 8'h34, 8'h12);            // pea $1234
    emit2(8'hd4, 8'h40);                   // pei ($40)
    emit3(8'h62, 8'h00, 8'h00);            // per *+3
    t46_t = pp + 3;
    emit3(8'h20, t46_t[7:0], t46_t[15:8]); // jsr next (the end trap)
    emit_end;
  end
endtask

// MVN: 5 bytes from $0060 to $0080 (X = $60, Y = $80, A = 4); 1-byte 65832 form with a 32-bit index.
task t46_mvn_prog;
  integer q;
  begin
    clear_ram; pp = 16'h0400;
    for (q = 0; q < 5; q = q + 1) poke(16'h0060 + q, 8'h10 + q);
    t46_fill(16'h0080, 6, 8'hee);
    t46_preamble;
    t46_imm(8'ha2, 32'h60, t46_wx);
    t46_imm(8'ha0, 32'h80, t46_wx);
    t46_imm(8'ha9, 32'd4, t46_wm);
    if (t46_wx == 4) emit(8'h54); else emit3(8'h54, 8'h00, 8'h00);   // mvn
    emit_end;
  end
endtask

// Reset the CPU, start at $0400 and run until a trap (two consecutive
// opcode fetches from the same address), no fetch for 4000 clocks, or
// 200000 clocks.
task run;
  integer t0;
  reg done;
  begin
    jmp_ptr_seen = 0;
    jmp_ptr = 24'hxxxxxx;
    button_reset = 0;
    repeat (8) @(posedge clk);
    button_reset = 1;
    // skip the delay loop, then set PC
    wait (dut.state == 1);
    @(negedge clk) dut.delay_loop = 0;
    wait (dut.state == 2);
    @(negedge clk) dut.pc = 16'h0400;
    // count bank accesses of this program only (the previous one may have
    // left mem_address in another bank until STATE_RESET cleared it)
    dut.memory_bus_0.high_bank_accesses = 0;
    tr_n = 0; bl_n = 0; stall_dec = 0; stall_all = 0;
    t0 = cycle; done = 0; fetches = 0; last_fetch = 24'hffffff; last_fetch_cycle = cycle;
    while (!done) begin
      @(posedge clk);
      // (a stalled clock enable does not advance the CPU: not a new fetch)
      if (cpu_ce && !dut.mem_bus_halted && dut.state == 2) begin
        fetch = { dut.pbr, dut.pc };
        if (fetch == last_fetch) begin run_result = R_TRAP; done = 1; end
        last_fetch = fetch; fetches = fetches + 1; last_fetch_cycle = cycle;
      end
      if (!done && cycle - last_fetch_cycle > 4000) begin run_result = R_HANG; done = 1; end
      if (!done && cycle - t0 > 200000) begin run_result = R_TIMEOUT; done = 1; end
    end
  end
endtask

function [8*8-1:0] rname(input integer r);
  rname = r == R_TRAP ? "trap" : r == R_HANG ? "hang" : "timeout";
endfunction

task check(input cond, input [8*64-1:0] what, input [8*96-1:0] detail);
  begin
    tests = tests + 1;
    if (cond) $display("PASS: %0s", what);
    else begin
      errors = errors + 1;
      $display("FAIL: %0s: %0s [end=%0s at %06x, state %0d, A=%08x X=%08x Y=%08x P=%03x S=%04x D=%04x]",
               what, detail, rname(run_result), last_fetch, dut.state, dut.reg_a,
               dut.reg_x, dut.reg_y, dut.flags, dut.sp, dut.dr);
    end
  end
endtask

// Completed normally at the program's own end trap (bank 0)?
function at_end(input dummy);
  at_end = run_result == R_TRAP && last_fetch == { 8'h00, end_pc };
endfunction

// Flag bits in dut.flags: E16 9, E8 8, N 7, V 6, M 5, X 4, D 3, I 2, Z 1, C 0.

// ---------------- tests ----------------
initial begin
  #1;

  // ======== emulation mode (from review/compliance/tb/tb_opcodes.v) ========

  // F14 (T14): 0x34 BIT dp,X. $12 = $C0, X = 2, A = $40: N=1 V=1 Z=0.
  clear_ram; pp = 16'h0400;
  poke(16'h0012, 8'hc0);
  emit(8'ha2); emit(8'h02);                 // ldx #2
  emit(8'ha9); emit(8'h40);                 // lda #$40
  emit(8'h34); emit(8'h10);                 // bit $10,x
  emit_end; run;
  check(at_end(0) && dut.flags[7:6] == 2'b11 && dut.flags[1] == 0,
        "F14 0x34 BIT dp,X", "expected end trap, N=1 V=1 Z=0");

  // F14 (T14): 0x3C BIT abs,X. $0305 = $3F, X = 5, A = $C0: N=0 V=0 Z=1.
  clear_ram; pp = 16'h0400;
  poke(16'h0305, 8'h3f);
  emit(8'ha2); emit(8'h05);                 // ldx #5
  emit(8'ha9); emit(8'hc0);                 // lda #$c0
  emit(8'h3c); emit(8'h00); emit(8'h03);    // bit $0300,x
  emit_end; run;
  check(at_end(0) && dut.flags[7:6] == 2'b00 && dut.flags[1] == 1,
        "F14 0x3C BIT abs,X", "expected end trap, N=0 V=0 Z=1");

  // F14 (T14): 0x94 STY dp,X. Y = $5A, X = 3: $23 = $5A, $20 untouched.
  clear_ram; pp = 16'h0400;
  emit(8'ha0); emit(8'h5a);                 // ldy #$5a
  emit(8'ha2); emit(8'h03);                 // ldx #3
  emit(8'h94); emit(8'h20);                 // sty $20,x
  emit_end; run;
  check(at_end(0) && peek(16'h0023) == 8'h5a && peek(16'h0020) == 8'h00,
        "F14 0x94 STY dp,X", "expected end trap, ($23) = $5A");

  // F14 (T14): 0xBC LDY abs,X. $0305 = $77, X = 5: Y = $77.
  clear_ram; pp = 16'h0400;
  poke(16'h0305, 8'h77);
  emit(8'ha2); emit(8'h05);                 // ldx #5
  emit(8'hbc); emit(8'h00); emit(8'h03);    // ldy $0300,x
  emit_end; run;
  check(at_end(0) && dut.reg_y[7:0] == 8'h77 && dut.flags[7] == 0 && dut.flags[1] == 0,
        "F14 0xBC LDY abs,X", "expected end trap, Y = $77");

  // F14 (T14): 0xDC JML [abs]. Pointer at $0310 = $0500 bank 0; $0500: LDA #$42, JMP *.
  clear_ram; pp = 16'h0500;
  emit(8'ha9); emit(8'h42);                 // lda #$42
  emit_end;
  pp = 16'h0400;
  poke(16'h0310, 8'h00); poke(16'h0311, 8'h05); poke(16'h0312, 8'h00);
  emit(8'hdc); emit(8'h10); emit(8'h03);    // jml [$0310]
  emit(8'h4c); emit(8'h03); emit(8'h04);    // jmp * (wrong path)
  end_pc = 16'h0502; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h42 && dut.pbr == 0,
        "F14 0xDC JML [abs]", "expected to reach $0502 with A = $42");

  // F20 (T14): 0xDB STP halts: the INX after it must not run.
  clear_ram; pp = 16'h0400;
  emit(8'ha2); emit(8'h10);                 // ldx #$10
  emit(8'hdb);                              // stp
  emit(8'he8);                              // inx
  emit_end; run;
  check(run_result == R_HANG && dut.reg_x[7:0] == 8'h10 && dut.state == 63,
        "F20 0xDB STP halts", "expected no further fetches, X = $10, STATE_HALTED");

  // F15 (T14): (dp,X) uses X. ($10) -> $0330 = $11, ($12) -> $0320 = $99, X = 2.
  clear_ram; pp = 16'h0400;
  poke(16'h0010, 8'h30); poke(16'h0011, 8'h03); poke(16'h0330, 8'h11);
  poke(16'h0012, 8'h20); poke(16'h0013, 8'h03); poke(16'h0320, 8'h99);
  emit(8'ha2); emit(8'h02);                 // ldx #2
  emit(8'ha1); emit(8'h10);                 // lda ($10,x)
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h99, "F15 0xA1 LDA (dp,X) uses X", "expected A = $99");

  // F15/F16: (dp,X) wraps in the direct page: ($FF+2) = ($01). ($01) -> $0340 = $5C.
  clear_ram; pp = 16'h0400;
  poke(16'h0001, 8'h40); poke(16'h0002, 8'h03); poke(16'h0340, 8'h5c);
  poke(16'h0101, 8'h50); poke(16'h0102, 8'h03); poke(16'h0350, 8'hee);
  emit(8'ha2); emit(8'h02);                 // ldx #2
  emit(8'ha1); emit(8'hff);                 // lda ($ff,x)
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h5c, "F15/F16 LDA (dp,X) wraps in zero page", "expected A = $5C");

  // (dp,X) in 6502 emulation with DL not 0: D = $0201, pointer at $02FF. The
  // high byte comes from $0200, the same page ($0300 is wrong). (dp) and (dp),Y
  // take it from $0300, and so does (dp,X) in 65816 mode.
  for (xv = 0; xv < 5; xv = xv + 1) begin
    clear_ram; pp = 16'h0400;
    poke(16'h02ff, 8'h20); poke(16'h0200, 8'h15); poke(16'h0300, 8'h16);
    poke(16'h1520, 8'ha5); poke(16'h1620, 8'ha6);
    if (xv == 4) emit_native16;
    emit3(8'ha9, 8'h02, 8'heb); emit2(8'ha9, 8'h01); emit(8'h5b);  // lda #2, xba, lda #1, tcd
    emit2(8'ha2, 8'h0e); emit2(8'ha0, 8'h00);      // ldx #$0e, ldy #0
    emit2(8'ha9, 8'h77);                           // lda #$77
    case (xv)
      0, 4: emit2(8'ha1, 8'hf0);                   // lda ($f0,x)
      1: emit2(8'h81, 8'hf0);                      // sta ($f0,x)
      2: emit2(8'hb2, 8'hfe);                      // lda ($fe)
      default: emit2(8'hb1, 8'hfe);                // lda ($fe),y
    endcase
    emit_end; run;
    $sformat(t46_name, "%0s DL not 0, pointer at $02FF", xv == 0 ? "Emulation LDA (dp,X)" : xv == 1 ? "Emulation STA (dp,X)" :
             xv == 2 ? "Emulation LDA (dp)" : xv == 3 ? "Emulation LDA (dp),Y" : "65816 LDA (dp,X)");
    check(at_end(0) && dut.reg_a[7:0] == (xv == 0 ? 8'ha5 : xv == 1 ? 8'h77 : 8'ha6) &&
          peek(16'h1520) == (xv == 1 ? 8'h77 : 8'ha5) && peek(16'h1620) == 8'ha6, t46_name,
          "expected $1520 for (dp,X) in emulation, else $1620");
  end

  // F12: zp,X wraps in zero page: LDA $F0,X with X = $20 reads $10.
  clear_ram; pp = 16'h0400;
  poke(16'h0010, 8'h3c); poke(16'h0110, 8'hee);
  emit(8'ha2); emit(8'h20);                 // ldx #$20
  emit(8'hb5); emit(8'hf0);                 // lda $f0,x
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h3c, "F12 LDA zp,X wraps in zero page", "expected A = $3C");

  // F16: ($FF),Y takes the pointer high byte from $00.
  clear_ram; pp = 16'h0400;
  poke(16'h00ff, 8'h00); poke(16'h0000, 8'h03); poke(16'h0100, 8'h05);
  poke(16'h0302, 8'h6b); poke(16'h0502, 8'hee);
  emit(8'ha0); emit(8'h02);                 // ldy #2
  emit(8'hb1); emit(8'hff);                 // lda ($ff),y
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h6b, "F16 LDA ($FF),Y pointer wraps in zero page", "expected A = $6B");

  // F1/F3: CMP carry: A = 5, CMP #3 -> C = 1 (A >= M); CMP #7 -> C = 0.
  // PHP pushes bits 5 and 4 as 1 in emulation (F3). T20 (D3): reset sets I, so
  // the pushed P values of this and the following reset-state tests include $04.
  clear_ram; pp = 16'h0400;
  emit(8'ha9); emit(8'h05);                 // lda #5
  emit(8'hc9); emit(8'h03);                 // cmp #3
  emit(8'h08);                              // php       -> $01FF
  emit(8'hc9); emit(8'h07);                 // cmp #7
  emit(8'h08);                              // php       -> $01FE
  emit_end; run;
  check(at_end(0) && peek(16'h01ff) == 8'h35 && peek(16'h01fe) == 8'hb4,
        "F1/F3 CMP sets C = (A >= M), PHP pushes B", "expected pushed P = $35 then $B4 (I = 1 from reset)");

  // F6: JSR pushes PC-1, RTS adds 1.
  clear_ram; pp = 16'h0400;
  emit(8'h20); emit(8'h00); emit(8'h05);    // jsr $0500
  emit(8'hea);                              // nop
  emit_end;
  pp = 16'h0500;
  emit(8'had); emit(8'hff); emit(8'h01);    // lda $01ff (return high)
  emit(8'hae); emit(8'hfe); emit(8'h01);    // ldx $01fe (return low)
  emit(8'h60);                              // rts
  end_pc = 16'h0404; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h04 && dut.reg_x[7:0] == 8'h02,
        "F6 JSR pushes PC-1 / RTS returns", "expected stacked $0402, return to $0403");

  // F8: COP: emulation vector $FFF4, pushes PC+2 and P with I set afterwards.
  clear_ram; pp = 16'h0400;
  poke(16'hfff4, 8'h00); poke(16'hfff5, 8'h06);
  // T42: the 65816 and 65832 COP vectors -> $0700 (wrong path, JMP $0700).
  poke(16'hffe4, 8'h00); poke(16'hffe5, 8'h07); poke(16'hffd4, 8'h00); poke(16'hffd5, 8'h07);
  poke(16'h0700, 8'h4c); poke(16'h0701, 8'h00); poke(16'h0702, 8'h07);
  emit(8'ha9); emit(8'h01);                 // lda #1 (defines N, Z)
  emit(8'h02); emit(8'h55);                 // cop #$55
  emit_end;
  pp = 16'h0600;
  emit_end;
  run;
  check(at_end(0) && peek(16'h01ff) == 8'h04 && peek(16'h01fe) == 8'h04 &&
        peek(16'h01fd) == 8'h34 && dut.sp == 16'h01fc && dut.flags[2] == 1,
        "F8 0x02 COP (emulation vector $FFF4)", "expected handler at $0600, stack 04 04 34");

  // F8: WDM is a 2-byte NOP.
  clear_ram; pp = 16'h0400;
  emit(8'h42); emit(8'hea);                 // wdm #$ea
  emit(8'ha9); emit(8'h01);                 // lda #1
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h01, "F8 0x42 WDM is a 2-byte NOP", "expected A = 1");

  // F21: PHK, PHB push 1 byte; PHD pushes 2; PLB pulls 1; PLD pulls 2 (65816).
  clear_ram; pp = 16'h0400;
  // S is recorded with TSX/STX abs after each step: $0330.. = FF FE FD FD FB.
  emit(8'ha9); emit(8'h12); emit(8'h48);    // lda #$12, pha   S 1fe
  emit(8'hab);                              // plb  DBR = $12  S 1ff
  emit(8'hba); emit(8'h8e); emit(8'h30); emit(8'h03);   // tsx, stx $0330
  emit(8'h4b);                              // phk             S 1fe
  emit(8'hba); emit(8'h8e); emit(8'h31); emit(8'h03);   // tsx, stx $0331
  emit(8'h8b);                              // phb             S 1fd
  emit(8'hba); emit(8'h8e); emit(8'h32); emit(8'h03);   // tsx, stx $0332
  emit(8'hf4); emit(8'h34); emit(8'h12);    // pea $1234       S 1fb
  emit(8'h2b);                              // pld  D = $1234  S 1fd
  emit(8'hba); emit(8'h8e); emit(8'h33); emit(8'h03);   // tsx, stx $0333
  emit(8'h0b);                              // phd             S 1fb, ($1FD) = $12, ($1FC) = $34
  emit(8'hba); emit(8'h8e); emit(8'h34); emit(8'h03);   // tsx, stx $0334
  emit_end; run;
  check(at_end(0) && peek(16'h0330) == 8'hff && peek(16'h0331) == 8'hfe && peek(16'h0332) == 8'hfd &&
        peek(16'h0333) == 8'hfd && peek(16'h0334) == 8'hfb && peek(16'h01fd) == 8'h12 &&
        peek(16'h01fc) == 8'h34 && dut.dbr == 8'h12 && dut.dr == 16'h1234,
        "F21 PHK/PHB/PHD/PLB/PLD sizes", "expected S after each step FF FE FD FD FB, DBR = $12, D = $1234");

  // F22: TSB/TRB Z flag = (A AND M) == 0.
  clear_ram; pp = 16'h0400;
  poke(16'h0010, 8'h0f);
  emit(8'ha9); emit(8'hf0);                 // lda #$f0
  emit(8'h04); emit(8'h10);                 // tsb $10  -> $FF, Z = 1
  emit(8'h08);                              // php      -> $01FF
  emit(8'ha9); emit(8'h01);                 // lda #$01
  emit(8'h14); emit(8'h10);                 // trb $10  -> $FE, Z = 0
  emit(8'h08);                              // php      -> $01FE
  emit_end; run;
  check(at_end(0) && peek(16'h0010) == 8'hfe && (peek(16'h01ff) & 8'h02) != 0 && (peek(16'h01fe) & 8'h02) == 0,
        "F22 TSB/TRB Z = (A AND M) == 0", "expected ($10) = $FE, Z 1 then 0");

  // F23: BIT #imm changes only Z.
  clear_ram; pp = 16'h0400;
  emit(8'ha9); emit(8'h01);                 // lda #1
  emit(8'h89); emit(8'hc0);                 // bit #$c0  (Z = 1, N/V unchanged = 0)
  emit(8'h08);                              // php
  emit_end; run;
  check(at_end(0) && peek(16'h01ff) == 8'h36, "F23 0x89 BIT #imm leaves N and V", "expected P = $36 (I = 1 from reset)");

  // F19: Decimal ADC/SBC: $19 + $28 = $47; $50 - $01 = $49 (C = 1).
  clear_ram; pp = 16'h0400;
  emit(8'hf8);                              // sed
  emit(8'h18);                              // clc
  emit(8'ha9); emit(8'h19);                 // lda #$19
  emit(8'h69); emit(8'h28);                 // adc #$28
  emit(8'h85); emit(8'h20);                 // sta $20
  emit(8'h38);                              // sec
  emit(8'ha9); emit(8'h50);                 // lda #$50
  emit(8'he9); emit(8'h01);                 // sbc #$01
  emit(8'h85); emit(8'h21);                 // sta $21
  emit(8'h08);                              // php
  emit_end; run;
  check(at_end(0) && peek(16'h0020) == 8'h47 && peek(16'h0021) == 8'h49 && (peek(16'h01ff) & 8'h01) != 0,
        "F19 decimal ADC/SBC (8-bit)", "expected $47, $49, C = 1");

  // F7: BRK: emulation vector $FFFE, pushes PC+2 and P with B set, sets I, clears D.
  clear_ram; pp = 16'h0400;
  poke(16'hfffe, 8'h00); poke(16'hffff, 8'h06);
  // T42: the 65816 and 65832 BRK vectors -> $0700 (wrong path, JMP $0700).
  poke(16'hffe6, 8'h00); poke(16'hffe7, 8'h07); poke(16'hffd6, 8'h00); poke(16'hffd7, 8'h07);
  poke(16'h0700, 8'h4c); poke(16'h0701, 8'h00); poke(16'h0702, 8'h07);
  emit(8'ha9); emit(8'h01);                 // lda #1 (defines N, Z)
  emit(8'hf8);                              // sed
  emit(8'h00); emit(8'h00);                 // brk
  emit_end;
  pp = 16'h0600;
  emit_end;
  run;
  check(at_end(0) && peek(16'h01ff) == 8'h04 && peek(16'h01fe) == 8'h05 &&
        peek(16'h01fd) == 8'h3c && dut.flags[2] == 1 && dut.flags[3] == 0,
        "F7 0x00 BRK (emulation vector $FFFE)", "expected handler at $0600, stack 04 05 3C, I=1 D=0");

  // F4: RTI stays in emulation mode.
  clear_ram; pp = 16'h0400;
  emit(8'ha9); emit(8'h04); emit(8'h48);    // lda #>ret, pha
  emit(8'ha9); emit(8'h0b); emit(8'h48);    // lda #<ret, pha
  emit(8'ha9); emit(8'h00); emit(8'h48);    // lda #0 (P), pha
  emit(8'h40);                              // rti -> $040B
  emit(8'hea);                              // $040A nop (skipped)
  emit_end;                                 // $040B
  run;
  check(at_end(0) && dut.flags[9:8] == 2'b11 && dut.flags[5:4] == 2'b11,
        "F4 RTI keeps E (emulation mode)", "expected E16/E8 = 11 and M/X = 11 after RTI");

  // F11: ASL abs,X (0x1E) and LDX abs,Y (0xBE) decode (upstream: STATE_ERROR).
  clear_ram; pp = 16'h0400;
  poke(16'h0302, 8'h41); poke(16'h0303, 8'h99);
  emit(8'ha2); emit(8'h02);                 // ldx #2
  emit(8'h1e); emit(8'h00); emit(8'h03);    // asl $0300,x -> $0302 = $82
  emit(8'ha0); emit(8'h03);                 // ldy #3
  emit(8'hbe); emit(8'h00); emit(8'h03);    // ldx $0300,y -> X = $99
  emit_end; run;
  check(at_end(0) && peek(16'h0302) == 8'h82 && dut.reg_x[7:0] == 8'h99,
        "F11 0x1E ASL abs,X / 0xBE LDX abs,Y", "expected ($0302) = $82, X = $99");

  // F10: LDX dp,Y (0xB6) uses Y.
  clear_ram; pp = 16'h0400;
  poke(16'h0013, 8'h66);
  emit(8'ha0); emit(8'h03);                 // ldy #3
  emit(8'hb6); emit(8'h10);                 // ldx $10,y
  emit_end; run;
  check(at_end(0) && dut.reg_x[7:0] == 8'h66, "F10 0xB6 LDX dp,Y uses Y", "expected X = $66");

  // F9: TXS keeps S in page 1; pushes wrap $0100 -> $01FF.
  clear_ram; pp = 16'h0400;
  emit(8'ha2); emit(8'h00); emit(8'h9a);    // ldx #0, txs   S = $0100
  emit(8'ha9); emit(8'h77); emit(8'h48);    // lda #$77, pha -> ($0100), S = $01FF
  emit(8'h48);                              // pha -> ($01FF), S = $01FE
  emit_end; run;
  check(at_end(0) && dut.sp == 16'h01fe && peek(16'h0100) == 8'h77 && peek(16'h01ff) == 8'h77 &&
        peek(16'h00ff) == 8'h00, "F9 stack wraps in page 1", "expected S = $01FE");

  // F5: PLA sets N and Z.
  clear_ram; pp = 16'h0400;
  emit(8'ha9); emit(8'h80); emit(8'h48);    // lda #$80, pha
  emit(8'ha9); emit(8'h01);                 // lda #1  (N = 0)
  emit(8'h68);                              // pla     (N = 1)
  emit_end; run;
  check(at_end(0) && dut.flags[7] == 1 && dut.flags[1] == 0, "F5 PLA sets N/Z", "expected N = 1");

  // F24: XBA: N/Z from the new low byte. A = $0080 -> XBA -> A low = $00: Z = 1, N = 0.
  clear_ram; pp = 16'h0400;
  emit(8'ha9); emit(8'h00);                 // lda #0     (B = 0 after reset)
  emit(8'heb);                              // xba        A = 00, B = 00
  emit(8'ha9); emit(8'h80);                 // lda #$80   A = 80, B = 00
  emit(8'heb);                              // xba        A = 00, B = 80 -> Z=1 N=0
  emit(8'h08);                              // php
  emit_end; run;
  check(at_end(0) && dut.reg_a[15:0] == 16'h8000 && (peek(16'h01ff) & 8'h82) == 8'h02,
        "F24 0xEB XBA flags from new low byte", "expected A = $8000, Z = 1, N = 0");

  // F25: PER pushes PC + displacement: PER at $0400, disp $0010 -> $0413.
  clear_ram; pp = 16'h0400;
  emit(8'h62); emit(8'h10); emit(8'h00);    // per *+3+$10
  emit_end; run;
  check(at_end(0) && peek(16'h01ff) == 8'h04 && peek(16'h01fe) == 8'h13,
        "F25 0x62 PER pushes PC + displacement", "expected $0413 on the stack");

  // F26: PEI (dp) uses D: D = $0300, ($0310) = $BEEF.
  clear_ram; pp = 16'h0400;
  poke(16'h0310, 8'hef); poke(16'h0311, 8'hbe); poke(16'h0010, 8'h11); poke(16'h0011, 8'h22);
  emit(8'hf4); emit(8'h00); emit(8'h03);    // pea $0300
  emit(8'h2b);                              // pld        D = $0300
  emit(8'hd4); emit(8'h10);                 // pei ($10)
  emit_end; run;
  check(at_end(0) && peek(16'h01ff) == 8'hbe && peek(16'h01fe) == 8'hef,
        "F26 0xD4 PEI reads D + dp", "expected $BEEF on the stack");

  // F27: TCD moves 16 bits with M = 1 and sets N/Z; TCS keeps S in page 1.
  clear_ram; pp = 16'h0400;
  emit(8'ha9); emit(8'h12); emit(8'heb);    // lda #$12, xba  B = $12
  emit(8'ha9); emit(8'h34);                 // lda #$34       C = $1234
  emit(8'h5b);                              // tcd            D = $1234
  emit(8'ha9); emit(8'h80);                 // lda #$80       C = $1280
  emit(8'h1b);                              // tcs            S = $0180 (emulation)
  emit_end; run;
  check(at_end(0) && dut.dr == 16'h1234 && dut.sp == 16'h0180,
        "F27 0x5B TCD 16-bit / 0x1B TCS page 1", "expected D = $1234, S = $0180");

  // ======== added for T14/T19 in w65c832/tb ========

  // F1: SBC carry = no borrow. 5 - 3 = 2 (C = 1); 3 - 5 = $FE (C = 0).
  clear_ram; pp = 16'h0400;
  emit(8'h38);                              // sec
  emit2(8'ha9, 8'h05);                      // lda #5
  emit2(8'he9, 8'h03);                      // sbc #3   -> 2, C = 1
  emit2(8'h85, 8'h20);                      // sta $20
  emit(8'h08);                              // php      -> $01FF
  emit(8'h38);                              // sec
  emit2(8'ha9, 8'h03);                      // lda #3
  emit2(8'he9, 8'h05);                      // sbc #5   -> $FE, C = 0
  emit(8'h08);                              // php      -> $01FE
  emit_end; run;
  check(at_end(0) && peek(16'h0020) == 8'h02 && (peek(16'h01ff) & 8'h01) == 1 &&
        dut.reg_a[7:0] == 8'hfe && (peek(16'h01fe) & 8'h01) == 0,
        "F1 SBC C = no borrow", "expected 2 with C = 1, $FE with C = 0");

  // F2: CPX/CPY set C (and N/Z): X = 5: CPX #3 -> C=1; CPX #7 -> C=0 N=1; Y = 5: CPY #5 -> C=1 Z=1.
  clear_ram; pp = 16'h0400;
  emit2(8'ha2, 8'h05);                      // ldx #5
  emit2(8'he0, 8'h03);                      // cpx #3
  emit(8'h08);                              // php -> $01FF = $35 (I = 1 from reset)
  emit2(8'he0, 8'h07);                      // cpx #7
  emit(8'h08);                              // php -> $01FE = $B4
  emit2(8'ha0, 8'h05);                      // ldy #5
  emit2(8'hc0, 8'h05);                      // cpy #5
  emit(8'h08);                              // php -> $01FD = $37
  emit_end; run;
  check(at_end(0) && peek(16'h01ff) == 8'h35 && peek(16'h01fe) == 8'hb4 && peek(16'h01fd) == 8'h37 &&
        dut.reg_x[7:0] == 8'h05 && dut.reg_y[7:0] == 8'h05,
        "F2 CPX/CPY set C", "expected pushed P = $35, $B4, $37; X, Y unchanged");

  // F3: in emulation PLP and REP cannot clear bits 5 and 4.
  clear_ram; pp = 16'h0400;
  emit2(8'ha9, 8'h00); emit(8'h48);         // lda #0, pha
  emit(8'h28);                              // plp   (P = $00 pulled)
  emit(8'h08);                              // php   -> $01FF
  emit2(8'hc2, 8'h30);                      // rep #$30
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b11 && dut.flags[5:4] == 2'b11 && peek(16'h01ff) == 8'h30,
        "F3 PLP/REP keep bits 5:4 in emulation", "expected M/X = 11, pushed P = $30");

  // F5: PLX/PLY set N and Z.
  clear_ram; pp = 16'h0400;
  emit2(8'ha9, 8'h80); emit(8'h48);         // lda #$80, pha
  emit2(8'ha9, 8'h00); emit(8'h48);         // lda #0, pha
  emit2(8'ha2, 8'h01);                      // ldx #1   (Z = 0)
  emit(8'hfa);                              // plx      X = 0 (from $01FE), Z = 1, N = 0
  emit(8'h08);                              // php      -> ($01FE)
  emit_end; run;
  check(at_end(0) && dut.reg_x[7:0] == 8'h00 && (peek(16'h01fe) & 8'h82) == 8'h02,
        "F5 PLX sets N/Z", "expected X = 0, pushed P with Z = 1, N = 0");

  // F5: PLY sets N (and PLB sets N/Z, 8 bits).
  clear_ram; pp = 16'h0400;
  emit2(8'ha9, 8'h80); emit(8'h48);         // lda #$80, pha
  emit2(8'ha9, 8'h00); emit(8'h48);         // lda #0, pha
  emit2(8'ha0, 8'h01);                      // ldy #1
  emit(8'hab);                              // plb      DBR = 0 (from $01FE): Z = 1, N = 0
  emit(8'h08);                              // php      -> ($01FE)
  emit(8'h28);                              // plp
  emit(8'h7a);                              // ply      Y = $80 (from $01FF): N = 1, Z = 0
  emit_end; run;
  check(at_end(0) && dut.reg_y[7:0] == 8'h80 && dut.flags[7] == 1 && dut.flags[1] == 0 &&
        dut.dbr == 8'h00 && (peek(16'h01fe) & 8'h82) == 8'h02,
        "F5 PLY/PLB set N/Z", "expected PLB Z = 1 (pushed), Y = $80 with N = 1");

  // F6: JSL pushes PBR and PC-1, RTL adds 1.
  clear_ram; pp = 16'h0400;
  emit(8'h22); emit3(8'h00, 8'h05, 8'h00);  // jsl $000500
  emit_end;                                 // $0404
  pp = 16'h0500;
  emit3(8'had, 8'hff, 8'h01);               // lda $01ff  (PBR)
  emit3(8'hae, 8'hfe, 8'h01);               // ldx $01fe  (PC high)
  emit3(8'hac, 8'hfd, 8'h01);               // ldy $01fd  (PC low)
  emit(8'h6b);                              // rtl
  end_pc = 16'h0404; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h00 && dut.reg_x[7:0] == 8'h04 && dut.reg_y[7:0] == 8'h03 &&
        dut.sp == 16'h01ff,
        "F6 JSL pushes PC-1 / RTL returns", "expected stacked 00 04 03, return to $0404");

  // F6/F17: JSR (abs,X) (0xFC) pushes PC-1; pointer read from the program bank.
  clear_ram; pp = 16'h0400;
  poke(16'h0312, 8'h00); poke(16'h0313, 8'h05);
  emit2(8'ha2, 8'h02);                      // ldx #2
  emit3(8'hfc, 8'h10, 8'h03);               // jsr ($0310,x) -> $0500
  emit_end;                                 // $0405
  pp = 16'h0500;
  emit3(8'had, 8'hff, 8'h01);               // lda $01ff (return high)
  emit3(8'hae, 8'hfe, 8'h01);               // ldx $01fe (return low)
  emit(8'h60);                              // rts
  end_pc = 16'h0405; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h04 && dut.reg_x[7:0] == 8'h04 && jmp_ptr == 24'h000312,
        "F6 0xFC JSR (abs,X) pushes PC-1", "expected stacked $0404, pointer at 00:0312, return to $0405");

  // F17: JMP (abs) reads its pointer from bank 0 while PBR = 1.
  clear_ram; pp = 16'h0400;
  poke(16'h0310, 8'h00); poke(16'h0311, 8'h06);
  emit(8'h5c); emit3(8'h00, 8'h05, 8'h01);  // jml $010500
  pp = 16'h0500;
  emit3(8'h6c, 8'h10, 8'h03);               // (bank 1) jmp ($0310) -> 01:0600
  pp = 16'h0600;
  emit_end;                                 // (bank 1) jmp *
  run;
  check(run_result == R_TRAP && last_fetch == 24'h010600 && jmp_ptr == 24'h000310,
        "F17 0x6C JMP (abs) pointer from bank 0", "expected pointer read at 00:0310, trap at 01:0600");

  // F17: JMP (abs,X) reads its pointer from the program bank (PBR = 1).
  clear_ram; pp = 16'h0400;
  poke(16'h0312, 8'h00); poke(16'h0313, 8'h06);
  emit(8'h5c); emit3(8'h00, 8'h05, 8'h01);  // jml $010500
  pp = 16'h0500;
  emit2(8'ha2, 8'h02);                      // (bank 1) ldx #2
  emit3(8'h7c, 8'h10, 8'h03);               // (bank 1) jmp ($0310,x) -> 01:0600
  pp = 16'h0600;
  emit_end;
  run;
  check(run_result == R_TRAP && last_fetch == 24'h010600 && jmp_ptr == 24'h010312,
        "F17 0x7C JMP (abs,X) pointer from PBR", "expected pointer read at 01:0312, trap at 01:0600");

  // F13: emulation mode, D = $0300, DBR = $12: LDA $10 reads 00:0310.
  clear_ram; pp = 16'h0400;
  poke(16'h0310, 8'h5a); poke(16'h0010, 8'hee);
  emit2(8'ha9, 8'h12); emit(8'h48); emit(8'hab);   // lda #$12, pha, plb  DBR = $12
  emit3(8'hf4, 8'h00, 8'h03); emit(8'h2b);         // pea $0300, pld      D = $0300
  emit2(8'ha5, 8'h10);                             // lda $10
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h5a && dut.memory_bus_0.high_bank_accesses == 0,
        "F13 dp = D + dp in bank 0 (emulation)", "expected A = $5A, no access outside bank 0");

  // F13: 65816 native, D = $0300, DBR = $12: LDA $10 reads 00:0310 (upstream used DBR).
  clear_ram; pp = 16'h0400;
  poke(16'h0310, 8'h5a); poke(16'h0010, 8'hee);
  emit_native16;
  emit2(8'ha9, 8'h12); emit(8'h48); emit(8'hab);   // lda #$12, pha, plb  DBR = $12
  emit3(8'hf4, 8'h00, 8'h03); emit(8'h2b);         // pea $0300, pld      D = $0300
  emit2(8'ha5, 8'h10);                             // lda $10
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b10 && dut.reg_a[7:0] == 8'h5a &&
        dut.memory_bus_0.high_bank_accesses == 0,
        "F13 dp = D + dp in bank 0 (native)", "expected A = $5A, no access outside bank 0");

  // F12: 65816 native, X 16-bit, D = $0300: LDA $10,X with X = $0100 reads $0410.
  clear_ram; pp = 16'h0400;
  poke(16'h0410, 8'h3c); poke(16'h0310, 8'hee); poke(16'h0110, 8'hee);
  emit_native16;
  emit2(8'hc2, 8'h10);                             // rep #$10   X/Y 16-bit
  emit3(8'hf4, 8'h00, 8'h03); emit(8'h2b);         // pea $0300, pld
  emit3(8'ha2, 8'h00, 8'h01);                      // ldx #$0100
  emit2(8'hb5, 8'h10);                             // lda $10,x
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h3c, "F12 dp,X = D + dp + X (native, 16-bit X)", "expected A = $3C");

  // F11: STZ abs,X (0x9E) indexes with X (upstream addressing_mode gave abs,Y).
  clear_ram; pp = 16'h0400;
  poke(16'h0302, 8'h11); poke(16'h0303, 8'h22);
  emit2(8'ha2, 8'h02);                      // ldx #2
  emit2(8'ha0, 8'h03);                      // ldy #3
  emit3(8'h9e, 8'h00, 8'h03);               // stz $0300,x -> $0302 = 0
  emit_end; run;
  check(at_end(0) && peek(16'h0302) == 8'h00 && peek(16'h0303) == 8'h22,
        "F11 0x9E STZ abs,X uses X", "expected ($0302) = 0, ($0303) kept");

  // F10: STX dp,Y (0x96) uses Y.
  clear_ram; pp = 16'h0400;
  emit2(8'ha2, 8'h5a);                      // ldx #$5a
  emit2(8'ha0, 8'h03);                      // ldy #3
  emit2(8'h96, 8'h20);                      // stx $20,y
  emit_end; run;
  check(at_end(0) && peek(16'h0023) == 8'h5a && peek(16'h0020) == 8'h00,
        "F10 0x96 STX dp,Y uses Y", "expected ($23) = $5A");

  // F18: BIT abs with 16-bit M: N, V = bits 15, 14.
  clear_ram; pp = 16'h0400;
  poke(16'h0310, 8'h00); poke(16'h0311, 8'hc0);
  emit_native16;
  emit2(8'hc2, 8'h20);                      // rep #$20   A 16-bit
  emit3(8'ha9, 8'h01, 8'h00);               // lda #$0001
  emit3(8'h2c, 8'h10, 8'h03);               // bit $0310  ($C000): N=1 V=1 Z=1
  emit_end; run;
  check(at_end(0) && dut.flags[7:6] == 2'b11 && dut.flags[1] == 1,
        "F18 BIT 16-bit N/V = bits 15/14", "expected N=1 V=1 Z=1");

  // F18: BIT abs with 32-bit M: N, V = bits 31, 30.
  clear_ram; pp = 16'h0400;
  poke(16'h0310, 8'hff); poke(16'h0311, 8'hff); poke(16'h0312, 8'h00); poke(16'h0313, 8'h80);
  emit_native32;
  emit2(8'hc2, 8'h20);                      // rep #$20   A 32-bit
  emit5(8'ha9, 8'h00, 8'h00, 8'h01, 8'h00); // lda #$00010000
  emit3(8'h2c, 8'h10, 8'h03);               // bit $0310  ($8000FFFF): N=1 V=0 Z=1
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b01 && dut.flags[7:6] == 2'b10 && dut.flags[1] == 1,
        "F18 BIT 32-bit N/V = bits 31/30", "expected N=1 V=0 Z=1");

  // F19: 16-bit decimal ADC: $1999 + $0001 = $2000, C = 0.
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h20);                      // rep #$20
  emit(8'hf8); emit(8'h18);                 // sed, clc
  emit3(8'ha9, 8'h99, 8'h19);               // lda #$1999
  emit3(8'h69, 8'h01, 8'h00);               // adc #$0001
  emit_end; run;
  check(at_end(0) && dut.reg_a[15:0] == 16'h2000 && dut.flags[0] == 0,
        "F19 decimal ADC (16-bit)", "expected A = $2000, C = 0");

  // F19: 16-bit decimal SBC: $1000 - $0001 = $0999 (C = 1); $0000 - $0001 = $9999 (C = 0, N = 1).
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h20);                      // rep #$20
  emit(8'hf8); emit(8'h38);                 // sed, sec
  emit3(8'ha9, 8'h00, 8'h10);               // lda #$1000
  emit3(8'he9, 8'h01, 8'h00);               // sbc #$0001  -> $0999, C = 1
  emit3(8'h8d, 8'h20, 8'h03);               // sta $0320
  emit(8'h08);                              // php -> $01FF
  emit(8'h38);                              // sec
  emit3(8'ha9, 8'h00, 8'h00);               // lda #$0000
  emit3(8'he9, 8'h01, 8'h00);               // sbc #$0001  -> $9999, C = 0
  emit_end; run;
  check(at_end(0) && peek(16'h0320) == 8'h99 && peek(16'h0321) == 8'h09 && (peek(16'h01ff) & 8'h01) == 1 &&
        dut.reg_a[15:0] == 16'h9999 && dut.flags[0] == 0 && dut.flags[7] == 1 && dut.flags[1] == 0,
        "F19 decimal SBC (16-bit)", "expected $0999 C=1, then $9999 C=0 N=1");

  // F19: 32-bit decimal ADC: $99999999 + $00000001 = $00000000, C = 1, Z = 1;
  // then $12345678 + $87654321 + C = $00000000 (C = 1).
  clear_ram; pp = 16'h0400;
  emit_native32;
  emit2(8'hc2, 8'h20);                      // rep #$20   A 32-bit
  emit(8'hf8); emit(8'h18);                 // sed, clc
  emit5(8'ha9, 8'h99, 8'h99, 8'h99, 8'h99); // lda #$99999999
  emit5(8'h69, 8'h01, 8'h00, 8'h00, 8'h00); // adc #$00000001 -> 0, C = 1
  emit(8'h08);                              // php -> $01FF
  emit5(8'ha9, 8'h78, 8'h56, 8'h34, 8'h12); // lda #$12345678
  emit5(8'h69, 8'h21, 8'h43, 8'h65, 8'h87); // adc #$87654321 + 1 -> $00000000, C = 1
  emit_end; run;
  check(at_end(0) && (peek(16'h01ff) & 8'h03) == 8'h03 && dut.reg_a == 32'h00000000 &&
        dut.flags[0] == 1 && dut.flags[1] == 1,
        "F19 decimal ADC (32-bit)", "expected 0 with C=1 Z=1 twice");

  // ======== F28: TDC / TSC (65816 rules, see w65c832.v) ========

  // F28: emulation (M = 1): TDC writes all 16 bits of C. C = $FFFF, D = $1234.
  clear_ram; pp = 16'h0400;
  emit3(8'hf4, 8'h34, 8'h12); emit(8'h2b);         // pea $1234, pld
  emit2(8'ha9, 8'hff); emit(8'heb); emit2(8'ha9, 8'hff);  // lda #$ff, xba, lda #$ff  C = $FFFF
  emit(8'h7b);                                     // tdc   C = $1234
  emit_end; run;
  check(at_end(0) && dut.reg_a == 32'h00001234 && dut.flags[7] == 0 && dut.flags[1] == 0,
        "F28 TDC 16 bits with M = 1 (emulation)", "expected A = $00001234, N = 0, Z = 0");

  // F28: N from bit 15 with M = 1: D = $8000 -> C = $8000, N = 1, Z = 0
  // (upstream: A low = 0, Z = 1, N = 0).
  clear_ram; pp = 16'h0400;
  emit3(8'hf4, 8'h00, 8'h80); emit(8'h2b);         // pea $8000, pld
  emit2(8'ha9, 8'h01);                             // lda #1
  emit(8'h7b);                                     // tdc
  emit_end; run;
  check(at_end(0) && dut.reg_a[15:0] == 16'h8000 && dut.flags[7] == 1 && dut.flags[1] == 0,
        "F28 TDC N/Z from 16 bits (N)", "expected C = $8000, N = 1, Z = 0");

  // F28: Z from all 16 bits: D = 0, B = $FF before -> C = $0000, Z = 1.
  clear_ram; pp = 16'h0400;
  emit2(8'ha9, 8'hff); emit(8'heb); emit2(8'ha9, 8'h01);  // lda #$ff, xba, lda #1  C = $FF01
  emit(8'h7b);                                     // tdc   (D = 0 after reset)
  emit_end; run;
  check(at_end(0) && dut.reg_a[15:0] == 16'h0000 && dut.flags[7] == 0 && dut.flags[1] == 1,
        "F28 TDC N/Z from 16 bits (Z)", "expected C = $0000, Z = 1, N = 0");

  // F28: emulation TSC: S = $01FF -> C = $01FF, N = 0, Z = 0 (upstream: A = $FF only).
  clear_ram; pp = 16'h0400;
  emit2(8'ha9, 8'h00);                             // lda #0 (Z = 1)
  emit(8'h3b);                                     // tsc
  emit_end; run;
  check(at_end(0) && dut.reg_a == 32'h000001ff && dut.flags[7] == 0 && dut.flags[1] == 0,
        "F28 TSC 16 bits with M = 1 (emulation)", "expected A = $000001FF, N = 0, Z = 0");

  // F28: 65816 native, 16-bit A: TDC/TSC; S = $8345 gives N = 1.
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h30);                             // rep #$30
  emit3(8'hf4, 8'h01, 8'h80); emit(8'h2b);         // pea $8001, pld   D = $8001
  emit(8'h7b);                                     // tdc   A = $8001
  emit3(8'h8d, 8'h20, 8'h03);                      // sta $0320 (16-bit)
  emit3(8'ha2, 8'h45, 8'h83); emit(8'h9a);         // ldx #$8345, txs
  emit(8'h3b);                                     // tsc   A = $8345, N = 1
  emit3(8'ha2, 8'hff, 8'h01); emit(8'h9a);         // ldx #$01ff, txs (restore S; flags from LDX)
  emit_end; run;
  check(at_end(0) && peek(16'h0320) == 8'h01 && peek(16'h0321) == 8'h80 && dut.reg_a == 32'h00008345,
        "F28 TDC/TSC with 16-bit A (65816 native)", "expected stored $8001, A = $8345");

  // F28: TSC N flag in native 16-bit (checked live, last instruction).
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h30);                             // rep #$30
  emit3(8'ha2, 8'h45, 8'h83); emit(8'h9a);         // ldx #$8345, txs
  emit3(8'ha2, 8'h00, 8'h00);                      // ldx #0  (Z = 1, N = 0)
  emit(8'h3b);                                     // tsc   A = $8345, N = 1, Z = 0
  emit_end; run;
  check(at_end(0) && dut.reg_a[15:0] == 16'h8345 && dut.flags[7] == 1 && dut.flags[1] == 0,
        "F28 TSC N/Z (65816 native)", "expected A = $8345, N = 1, Z = 0");

  // F28: 65832 native with M = 1 (8-bit A): TDC writes A[15:0] and keeps A[31:16].
  clear_ram; pp = 16'h0400;
  emit_native32;
  emit2(8'hc2, 8'h20);                             // rep #$20   A 32-bit
  emit5(8'ha9, 8'hdd, 8'hcc, 8'hbb, 8'haa);        // lda #$AABBCCDD
  emit2(8'he2, 8'h20);                             // sep #$20   A 8-bit
  emit3(8'hf4, 8'h34, 8'h12); emit(8'h2b);         // pea $1234, pld
  emit(8'h7b);                                     // tdc
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b01 && dut.reg_a == 32'haabb1234 && dut.flags[7] == 0 && dut.flags[1] == 0,
        "F28 TDC with 8-bit A keeps A[31:16]", "expected A = $AABB1234");

  // F28: 32-bit A: TDC zero-extends; N from bit 15 (16-bit transfer).
  clear_ram; pp = 16'h0400;
  emit_native32;
  emit2(8'hc2, 8'h20);                             // rep #$20   A 32-bit
  emit5(8'ha9, 8'hff, 8'hff, 8'hff, 8'hff);        // lda #$FFFFFFFF
  emit3(8'hf4, 8'h01, 8'h80); emit(8'h2b);         // pea $8001, pld
  emit(8'h7b);                                     // tdc   A = $00008001
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b01 && dut.reg_a == 32'h00008001 && dut.flags[7] == 1 && dut.flags[1] == 0,
        "F28 TDC with 32-bit A zero-extends", "expected A = $00008001, N = 1, Z = 0");

  // F28: 32-bit A: TSC zero-extends.
  clear_ram; pp = 16'h0400;
  emit_native32;
  emit2(8'hc2, 8'h30);                             // rep #$30   A, X 32-bit
  emit5(8'ha2, 8'h45, 8'h03, 8'h00, 8'h00); emit(8'h9a);  // ldx #$00000345, txs
  emit5(8'ha9, 8'hff, 8'hff, 8'hff, 8'hff);        // lda #$FFFFFFFF
  emit(8'h3b);                                     // tsc   A = $00000345
  emit_end; run;
  check(at_end(0) && dut.reg_a == 32'h00000345 && dut.flags[7] == 0 && dut.flags[1] == 0,
        "F28 TSC with 32-bit A zero-extends", "expected A = $00000345, N = 0, Z = 0");

  // ======== F29: XCE into emulation (65816 rules) ========

  // F29: 65816 native (A, X, Y 16-bit, S = $0345) -> SEP #$40; SEC; XCE ->
  // emulation: M = X = 1, S = $0145, X = $0034, Y = $0078, C (A, B) kept, D kept.
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h30);                             // rep #$30
  emit3(8'ha2, 8'h45, 8'h03); emit(8'h9a);         // ldx #$0345, txs
  emit3(8'hf4, 8'h66, 8'h55); emit(8'h2b);         // pea $5566, pld
  emit3(8'ha2, 8'h34, 8'h12);                      // ldx #$1234
  emit3(8'ha0, 8'h78, 8'h56);                      // ldy #$5678
  emit3(8'ha9, 8'hcd, 8'hab);                      // lda #$ABCD
  emit2(8'he2, 8'h40);                             // sep #$40   V = 1 (new E16)
  emit(8'h38);                                     // sec        (new E8)
  emit(8'hfb);                                     // xce
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b11 && dut.flags[5:4] == 2'b11 && dut.sp == 16'h0145 &&
        dut.reg_x == 32'h00000034 && dut.reg_y == 32'h00000078 && dut.reg_a[15:0] == 16'habcd &&
        dut.dr == 16'h5566 && dut.flags[0] == 0 && dut.flags[6] == 1,
        "F29 XCE 65816 native -> emulation", "expected E=11 M=X=1 S=$0145 X=$34 Y=$78 C=$ABCD D=$5566 C=0 V=1");

  // F29: the stack really is in page 1 afterwards: PHA writes $0145.
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h30);                             // rep #$30
  emit3(8'ha2, 8'h45, 8'h03); emit(8'h9a);         // ldx #$0345, txs
  emit2(8'he2, 8'h40); emit(8'h38); emit(8'hfb);   // sep #$40, sec, xce
  emit2(8'ha9, 8'h5e); emit(8'h48);                // lda #$5e, pha  -> ($0145)
  emit_end; run;
  check(at_end(0) && peek(16'h0145) == 8'h5e && peek(16'h0345) == 8'h00 && dut.sp == 16'h0144,
        "F29 XCE -> emulation: stack in page 1", "expected ($0145) = $5E, S = $0144");

  // F29: 65832 native (32-bit X/Y) -> emulation clears X/Y bits 31:8.
  clear_ram; pp = 16'h0400;
  emit_native32;
  emit2(8'hc2, 8'h30);                             // rep #$30   A, X 32-bit
  emit5(8'ha2, 8'h45, 8'h03, 8'h00, 8'h00); emit(8'h9a);  // ldx #$00000345, txs
  emit5(8'ha2, 8'h78, 8'h56, 8'h34, 8'h12);        // ldx #$12345678
  emit5(8'ha0, 8'h21, 8'h43, 8'h65, 8'h87);        // ldy #$87654321
  emit2(8'he2, 8'h40); emit(8'h38); emit2(8'h42, 8'hfb);  // sep #$40, sec, xfe
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b11 && dut.flags[5:4] == 2'b11 && dut.sp == 16'h0145 &&
        dut.reg_x == 32'h00000078 && dut.reg_y == 32'h00000021,
        "F29 XFE 65832 native -> emulation", "expected E=11 M=X=1 S=$0145 X=$78 Y=$21");

  // F29 (negative): XFE between native modes changes nothing else:
  // 65816 native -> SEC; CLV; XFE -> 65832 native keeps X, S, M/X.
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h30);                             // rep #$30
  emit3(8'ha2, 8'h45, 8'h03); emit(8'h9a);         // ldx #$0345, txs
  emit3(8'ha2, 8'h34, 8'h12);                      // ldx #$1234
  emit(8'h38); emit(8'hb8); emit2(8'h42, 8'hfb);   // sec, clv, xfe
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b01 && dut.flags[5:4] == 2'b00 && dut.sp == 16'h0345 &&
        dut.reg_x == 32'h00001234,
        "F29 XFE native -> native keeps state", "expected E=01 M=X=0 S=$0345 X=$1234");

  // F29: emulation -> 65816 native (CLC; XCE) keeps M = X = 1, S = $01FF.
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b10 && dut.flags[5:4] == 2'b11 && dut.sp == 16'h01ff &&
        dut.flags[0] == 1,
        "F29 XCE emulation -> native", "expected E=10 M=X=1 S=$01FF C=1");

  // F29: SEC; XCE in emulation stays in emulation.
  clear_ram; pp = 16'h0400;
  emit(8'h38); emit(8'hfb);                        // sec, xce
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b11 && dut.flags[5:4] == 2'b11 && dut.sp == 16'h01ff &&
        dut.flags[0] == 1,
        "F29 XCE emulation -> emulation", "expected E=11 M=X=1 S=$01FF C=1");

  // XCE exchanges only C and E8 (datasheet Table 6-4): V and E16 do not change.
  // 65816 programs go native and back with any V. 32-bit code cannot start here.
  for (xv = 0; xv < 4; xv = xv + 1) begin
    // clc, xce, sec / clc, xce with V = xv[0]. xv[1] = 0: back to 6502 emulation,
    // xv[1] = 1: stays in 65816 mode.
    clear_ram; pp = 16'h0400;
    if (xv[0]) emit2(8'he2, 8'h40); else emit(8'hb8);   // sep #$40 / clv
    emit(8'h18); emit(8'hfb);                           // clc, xce
    emit(xv[1] ? 8'h18 : 8'h38); emit(8'hfb);           // clc / sec, xce
    emit(8'h08);                                        // php
    emit2(8'ha9, 8'h99); emit2(8'ha2, 8'h88);           // lda #$99, ldx #$88 (8 bit)
    emit_end; run;
    $sformat(t46_name, "XCE pair clc,xce,%0s,xce with V = %0d", xv[1] ? "clc" : "sec", xv[0]);
    check(at_end(0) && dut.flags[9:8] == { 1'b1, !xv[1] } && dut.flags[5:4] == 2'b11 && dut.flags[6] == xv[0] &&
          peek(16'h01ff) == (8'h34 | { 1'b0, xv[0], 6'd0 }) &&
          dut.reg_a[7:0] == 8'h99 && dut.reg_x == 32'h00000088, t46_name,
          "expected E16 = 1, E8 = the second C, V kept, C = 0, 8-bit A and X");
  end

  // 42 FB from emulation enters a 65832 mode at once: C = 1, V = 0 -> 32-bit A.
  // C and V get the old E8 and E16. The same 42 FB then goes back.
  clear_ram; pp = 16'h0400;
  emit(8'h38); emit(8'hb8); emit2(8'h42, 8'hfb);   // sec, clv, xfe  E16 = 0, E8 = 1
  emit(8'h08);                                     // php            C = V = 1
  emit2(8'hc2, 8'h20);                             // rep #$20
  emit5(8'ha9, 8'h78, 8'h56, 8'h34, 8'h12);        // lda #$12345678
  emit2(8'h42, 8'hfb);                             // xfe            back to emulation
  emit(8'h08);                                     // php            C = 1, V = 0
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b11 && dut.reg_a == 32'h12345678 && dut.sp == 16'h01fd &&
        peek(16'h01ff) == 8'h75 && peek(16'h01fe) == 8'h35,
        "XFE emulation -> 65832 -> emulation", "expected A = $12345678, pushed P = 75, 35");

  // The same with bus stalls. A stall before the second byte must not lose it.
  stall_en = 1; run; stall_en = 0;
  check(at_end(0) && dut.flags[9:8] == 2'b11 && dut.reg_a == 32'h12345678 && dut.sp == 16'h01fd &&
        peek(16'h01ff) == 8'h75 && peek(16'h01fe) == 8'h35 && stall_all > 0,
        "XFE with bus stalls", "expected A = $12345678, pushed P = 75, 35");

  // Stack in 6502 emulation. The 65816 instructions PHD, PLD, PEA, PEI, PER,
  // JSL, RTL, JSR (a,x) and PLB count S in 16 bits (datasheet 8.1): they leave
  // page 1, then S is in page 1 again. The 6502 instructions stay in page 1.
  clear_ram; pp = 16'h0400;
  t46_fill(16'h01fc, 8, 8'hee); t46_fill(16'h00f8, 12, 8'hee);
  emit3(8'ha9, 8'h12, 8'heb); emit2(8'ha9, 8'h34);  // lda #$12, xba, lda #$34
  emit(8'h5b);                                     // tcd            D = $1234
  emit2(8'ha2, 8'h00); emit(8'h9a);                // ldx #0, txs    S = $0100
  emit(8'h0b);                                     // phd  $0100 = 12, $00FF = 34
  emit(8'hba); emit3(8'h8e, 8'h20, 8'h03);         // tsx, stx $0320  S = $01FE
  emit2(8'ha2, 8'h00); emit(8'h9a);                // ldx #0, txs
  emit(8'h48); emit(8'h48);                        // pha, pha  $0100, $01FF = 34
  emit_end; run;
  check(at_end(0) && peek(16'h0100) == 8'h34 && peek(16'h00ff) == 8'h34 && peek(16'h01ff) == 8'h34 &&
        peek(16'h01fe) == 8'hee && peek(16'h0320) == 8'hfe && dut.sp == 16'h01fe,
        "Emulation PHD leaves page 1, PHA does not", "expected $00FF = $0100 = $01FF = $34, S = $01FE twice");

  clear_ram; pp = 16'h0400;
  poke(16'h0200, 8'h78); poke(16'h0201, 8'h56); poke(16'h0100, 8'h9a); poke(16'h0101, 8'hbc);
  emit2(8'ha2, 8'hff); emit(8'h9a);                // ldx #$ff, txs  S = $01FF
  emit(8'h2b);                                     // pld  from $0200, $0201
  emit(8'hba); emit3(8'h8e, 8'h20, 8'h03);         // tsx, stx $0320  S = $0101
  emit2(8'ha2, 8'hff); emit(8'h9a);                // ldx #$ff, txs
  emit(8'h68);                                     // pla  from $0100
  emit_end; run;
  check(at_end(0) && dut.dr == 16'h5678 && peek(16'h0320) == 8'h01 && dut.reg_a[7:0] == 8'h9a && dut.sp == 16'h0100,
        "Emulation PLD leaves page 1, PLA does not", "expected D = $5678 from $0200, A = $9A from $0100");

  clear_ram; pp = 16'h0400;
  emit2(8'ha2, 8'h01); emit(8'h9a);                // ldx #1, txs    S = $0101
  emit2(8'h22, 8'h00); emit2(8'h06, 8'h00);        // jsl $000600    $0101 $0100 $00FF
  emit(8'hc8);                                     // iny
  emit2(8'ha2, 8'h00); emit(8'h9a);                // ldx #0, txs    S = $0100
  emit3(8'h20, 8'h00, 8'h07);                      // jsr $0700      $0100 $01FF
  emit(8'hc8);                                     // iny
  emit_end;
  pp = 16'h0600; emit(8'hba); emit3(8'h8e, 8'h20, 8'h03);  // tsx, stx $0320  S = $01FE
  emit2(8'ha2, 8'h01); emit(8'h9a);                // ldx #1, txs
  emit3(8'h4c, 8'h07, 8'h04);                      // jmp $0407: the caller, without RTL
  pp = 16'h0700; emit(8'h60);                      // rts
  run;
  check(at_end(0) && peek(16'h0320) == 8'hfe && peek(16'h00ff) == 8'h06 && peek(16'h01ff) == 8'h0d &&
        dut.reg_y[7:0] == 8'h02 && dut.sp == 16'h0100,
        "Emulation JSL leaves page 1, JSR and RTS do not", "expected $00FF = $06, $01FF = $0D, S = $0100, Y = 2");

  clear_ram; pp = 16'h0400;
  poke(16'h01ff, 8'h1f); poke(16'h0200, 8'h06); poke(16'h0201, 8'h00);
  poke(16'h0100, 8'hee); poke(16'h0101, 8'hee);
  emit2(8'ha2, 8'hfe); emit(8'h9a);                // ldx #$fe, txs  S = $01FE
  emit(8'h6b);                                     // rtl  to $000620
  pp = 16'h0620; emit(8'hc8); emit_end;            // iny
  run;
  check(at_end(0) && dut.reg_y[7:0] == 8'h01 && dut.sp == 16'h0101,
        "Emulation RTL leaves page 1", "expected the return address from $01FF, $0200, $0201, S = $0101");

  // CPU test: clc, clv, 42 FB in 65816 mode. V = 1 means W65C832.
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit(8'h18); emit(8'hb8); emit2(8'h42, 8'hfb);   // clc, clv, xfe
  emit_end; run;
  check(at_end(0) && dut.flags[6] == 1 && dut.flags[0] == 0 && dut.flags[9:8] == 2'b00,
        "XFE as a CPU test in 65816 mode", "expected V = 1, C = 0, E16/E8 = 00");

  // ======== F31-F35: independent review of ba7f35e (65816 rules) ========

  // F35: STATE_RESET initialises N. Power-up N = X (or a stale 1 from a
  // previous program) must not reach the first PHP: pushed P = $34 (T20 D3:
  // reset sets I; it was $30).
  clear_ram; pp = 16'h0400;
  emit(8'h08);                                     // php  -> $01FF
  emit_end;
  dut.flags[7] = 1'bx; run;
  check(at_end(0) && peek(16'h01ff) === 8'h34 && dut.flags[7] === 1'b0,
        "F35 reset clears N (PHP after power-up N = X)", "expected pushed P = $34, N = 0");
  clear_ram; pp = 16'h0400;
  emit(8'h08);                                     // php  -> $01FF
  emit_end;
  dut.flags[7] = 1'b1; run;
  check(at_end(0) && peek(16'h01ff) === 8'h34,
        "F35 reset clears N (PHP after a program left N = 1)", "expected pushed P = $34");

  // F35: BRK as the first instruction pushes P = $34 (B set, N = 0; I = 1 from reset, T20).
  clear_ram; pp = 16'h0400;
  poke(16'hfffe, 8'h00); poke(16'hffff, 8'h06);
  emit2(8'h00, 8'hea);                             // brk
  emit_end;
  pp = 16'h0600;
  emit_end;
  dut.flags[7] = 1'bx; run;
  check(at_end(0) && peek(16'h01fd) === 8'h34 && peek(16'h01fe) == 8'h02 && peek(16'h01ff) == 8'h04,
        "F35 reset clears N (BRK after power-up N = X)", "expected stack 04 02 34");

  // F31: 65816 native, 8-bit X: TXS gives S = $00xx (upstream kept S high = $01).
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'ha2, 8'h80); emit(8'h9a);                // ldx #$80, txs   S = $0080
  emit2(8'ha9, 8'h5e); emit(8'h48);                // lda #$5e, pha   -> ($0080), S = $007F
  emit_end; run;
  check(at_end(0) && dut.sp == 16'h007f && peek(16'h0080) == 8'h5e && peek(16'h0180) == 8'h00,
        "F31 TXS 8-bit X (65816 native): S = $0080", "expected ($0080) = $5E, S = $007F");

  // F31: 65832 native, 8-bit X: same rule.
  clear_ram; pp = 16'h0400;
  emit_native32;
  emit2(8'ha2, 8'h80); emit(8'h9a);                // ldx #$80, txs
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b01 && dut.sp == 16'h0080,
        "F31 TXS 8-bit X (65832 native): S = $0080", "expected S = $0080");

  // F31 (regression): 16-bit X moves all 16 bits; 32-bit X moves X[15:0] (S is 16 bits).
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h10);                             // rep #$10
  emit3(8'ha2, 8'h80, 8'h12); emit(8'h9a);         // ldx #$1280, txs
  emit_end; run;
  check(at_end(0) && dut.sp == 16'h1280, "F31 TXS 16-bit X: S = X", "expected S = $1280");
  clear_ram; pp = 16'h0400;
  emit_native32;
  emit2(8'hc2, 8'h10);                             // rep #$10   X 32-bit
  emit5(8'ha2, 8'h80, 8'h12, 8'h01, 8'h00); emit(8'h9a);  // ldx #$00011280, txs
  emit_end; run;
  check(at_end(0) && dut.sp == 16'h1280, "F31 TXS 32-bit X: S = X[15:0]", "expected S = $1280");

  // F34: SEP #$10 clears the X/Y high bytes (65816: XH = YH = 0 while X = 1).
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h10);                             // rep #$10
  emit3(8'ha2, 8'h34, 8'h12);                      // ldx #$1234
  emit3(8'ha0, 8'h78, 8'h56);                      // ldy #$5678
  emit2(8'he2, 8'h10);                             // sep #$10
  emit2(8'hc2, 8'h10);                             // rep #$10
  emit_end; run;
  check(at_end(0) && dut.reg_x == 32'h00000034 && dut.reg_y == 32'h00000078 && dut.flags[4] == 0,
        "F34 SEP #$10 clears X/Y high bytes (65816)", "expected X = $0034, Y = $0078");

  // F34: 65832 native, 32-bit X/Y -> SEP #$10 clears bits 31:8 (as XCE does, F29).
  clear_ram; pp = 16'h0400;
  emit_native32;
  emit2(8'hc2, 8'h10);                             // rep #$10   X 32-bit
  emit5(8'ha2, 8'h78, 8'h56, 8'h34, 8'h12);        // ldx #$12345678
  emit5(8'ha0, 8'h21, 8'h43, 8'h65, 8'h87);        // ldy #$87654321
  emit2(8'he2, 8'h10);                             // sep #$10
  emit2(8'hc2, 8'h10);                             // rep #$10
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b01 && dut.reg_x == 32'h00000078 && dut.reg_y == 32'h00000021,
        "F34 SEP #$10 clears X/Y bits 31:8 (65832)", "expected X = $00000078, Y = $00000021");

  // F34: PLP that sets X clears the high bytes.
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h10);                             // rep #$10
  emit3(8'ha2, 8'h34, 8'h12);                      // ldx #$1234
  emit3(8'ha0, 8'h78, 8'h56);                      // ldy #$5678
  emit2(8'ha9, 8'h30); emit(8'h48);                // lda #$30, pha (A 8-bit)
  emit(8'h28);                                     // plp   P = $30: M = X = 1
  emit2(8'hc2, 8'h10);                             // rep #$10
  emit_end; run;
  check(at_end(0) && dut.reg_x == 32'h00000034 && dut.reg_y == 32'h00000078,
        "F34 PLP setting X clears X/Y high bytes", "expected X = $0034, Y = $0078");

  // F34: RTI that pulls X = 1 clears the high bytes.
  clear_ram; pp = 16'h0400;
  emit_native16;                                   // 0400
  emit2(8'hc2, 8'h10);                             // 0402 rep #$10
  emit3(8'ha2, 8'h34, 8'h12);                      // 0404 ldx #$1234
  emit3(8'ha0, 8'h78, 8'h56);                      // 0407 ldy #$5678
  emit(8'h4b);                                     // 040A phk          (PBR = 0)
  emit3(8'hf4, 8'h12, 8'h04);                      // 040B pea $0412    (PC)
  emit2(8'ha9, 8'h30); emit(8'h48);                // 040E lda #$30, pha (P)
  emit(8'h40);                                     // 0411 rti -> $0412, P = $30
  emit2(8'hc2, 8'h10);                             // 0412 rep #$10
  emit_end; run;
  check(at_end(0) && dut.reg_x == 32'h00000034 && dut.reg_y == 32'h00000078 && dut.sp == 16'h01ff,
        "F34 RTI pulling X = 1 clears X/Y high bytes", "expected X = $0034, Y = $0078, S = $01FF");

  // F34 (negative): SEP #$20 keeps B (A[15:8]); only the index registers lose their high bytes.
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h20);                             // rep #$20
  emit3(8'ha9, 8'h34, 8'h12);                      // lda #$1234
  emit2(8'he2, 8'h20);                             // sep #$20
  emit_end; run;
  check(at_end(0) && dut.reg_a[15:0] == 16'h1234 && dut.flags[5] == 1,
        "F34 SEP #$20 keeps B", "expected A = $1234");

  // ======== F39: MVN/MVP object code is opcode, DESTINATION bank, SOURCE bank ========
  // (W65C816S datasheet 3.5.9). Raw bytes, so the assembler plays no part.

  // 65816 native, 16-bit A/X/Y: 54 12 34 = MVN src $34, dst $12; 2 bytes $0300 -> $0320.
  clear_ram; pp = 16'h0400;
  poke(16'h0300, 8'ha1); poke(16'h0301, 8'ha2);
  emit_native16;
  emit2(8'hc2, 8'h30);                             // rep #$30
  emit3(8'ha9, 8'h01, 8'h00);                      // lda #$0001  (2 bytes)
  emit3(8'ha2, 8'h00, 8'h03);                      // ldx #$0300
  emit3(8'ha0, 8'h20, 8'h03);                      // ldy #$0320
  emit3(8'h54, 8'h12, 8'h34);                      // mvn (dst $12, src $34)
  emit_end; run;
  check(at_end(0) && only(49, 24'h340300) && only(49, 24'h340301) && only(51, 24'h120320) && only(51, 24'h120321) &&
        dut.dbr == 8'h12 && peek(16'h0320) == 8'ha1 && peek(16'h0321) == 8'ha2 && dut.reg_a[15:0] == 16'hffff &&
        dut.reg_x[15:0] == 16'h0302 && dut.reg_y[15:0] == 16'h0322,
        "F39 MVN 16-bit: 54 dst src (reads 34:, writes 12:, DBR = dst)", "expected 34:0300 -> 12:0320, DBR = $12");

  // 65816 native, 8-bit X/Y: 44 12 34 = MVP src $34, dst $12; 2 bytes $0011/$0010 -> $0031/$0030.
  clear_ram; pp = 16'h0400;
  poke(16'h0010, 8'hb1); poke(16'h0011, 8'hb2);
  emit_native16;
  emit2(8'ha9, 8'h01);                             // lda #1      (C = $0001: B = 0 after reset)
  emit2(8'ha2, 8'h11); emit2(8'ha0, 8'h31);        // ldx #$11, ldy #$31
  emit3(8'h44, 8'h12, 8'h34);                      // mvp (dst $12, src $34)
  emit_end; run;
  check(at_end(0) && only(49, 24'h340011) && only(49, 24'h340010) && only(51, 24'h120031) && only(51, 24'h120030) &&
        dut.dbr == 8'h12 && peek(16'h0031) == 8'hb2 && peek(16'h0030) == 8'hb1 &&
        dut.reg_x == 32'h0000000f && dut.reg_y == 32'h0000002f,
        "F39 MVP 8-bit X: 44 dst src", "expected 34:0011/10 -> 12:0031/30, DBR = $12");

  // 6502 emulation: 54 12 34 = MVN src $34, dst $12.
  clear_ram; pp = 16'h0400;
  poke(16'h0010, 8'hc1); poke(16'h0011, 8'hc2);
  emit2(8'ha9, 8'h01);                             // lda #1
  emit2(8'ha2, 8'h10); emit2(8'ha0, 8'h30);        // ldx #$10, ldy #$30
  emit3(8'h54, 8'h12, 8'h34);                      // mvn (dst $12, src $34)
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b11 && only(49, 24'h340010) && only(49, 24'h340011) &&
        only(51, 24'h120030) && only(51, 24'h120031) && dut.dbr == 8'h12 &&
        peek(16'h0030) == 8'hc1 && peek(16'h0031) == 8'hc2,
        "F39 MVN emulation: 54 dst src", "expected 34:0010 -> 12:0030, DBR = $12");

  // 65832 native, 32-bit X/Y: MVN is 1 byte (no bank operands), X/Y are 24-bit
  // addresses and DBR is not changed. Unaffected by F39 (regression).
  clear_ram; pp = 16'h0400;
  poke(16'h0300, 8'hd1); poke(16'h0301, 8'hd2);
  emit_native32;
  emit2(8'hc2, 8'h30);                             // rep #$30    A, X, Y 32-bit
  emit5(8'ha9, 8'h01, 8'h00, 8'h00, 8'h00);        // lda #1
  emit5(8'ha2, 8'h00, 8'h03, 8'h34, 8'h00);        // ldx #$00340300
  emit5(8'ha0, 8'h20, 8'h03, 8'h12, 8'h00);        // ldy #$00120320
  emit(8'h54);                                     // mvn (1 byte)
  emit_end; run;
  check(at_end(0) && only(49, 24'h340300) && only(49, 24'h340301) && only(51, 24'h120320) && only(51, 24'h120321) &&
        dut.dbr == 8'h00 && peek(16'h0320) == 8'hd1 && peek(16'h0321) == 8'hd2 &&
        dut.reg_x == 32'h00340302 && dut.reg_y == 32'h00120322,
        "F39 MVN 65832 1-byte form unchanged", "expected 34:0300 -> 12:0320, DBR kept, 1-byte instruction");

  // ======== F40: MVN/MVP with 8-bit index registers (X = 1) ========
  // 65816: X and Y step as 8-bit registers, so they wrap $FF -> $00 (MVN)
  // and $00 -> $FF (MVP) inside page 0 of their banks. The core stepped
  // X/Y[15:0] and crossed into page 1 (or to $FFFF). flat_memory_bus ignores
  // the bank, so the trace shows the bank and the data shows the 16-bit part.

  // Reviewer's sequence: 65816 native, 16-bit A, 8-bit X/Y, MVN 54 02 01.
  clear_ram; pp = 16'h0400;
  poke(16'h00fe, 8'he0); poke(16'h00ff, 8'he1); poke(16'h0000, 8'he2); poke(16'h0001, 8'he3);
  poke(16'h0100, 8'hf2); poke(16'h0101, 8'hf3);
  emit_native16;
  emit2(8'hc2, 8'h20);                             // rep #$20    16-bit A, X = 1
  emit3(8'ha9, 8'h03, 8'h00);                      // lda #$0003  (4 bytes)
  emit2(8'ha2, 8'hfe); emit2(8'ha0, 8'h10);        // ldx #$fe, ldy #$10
  emit3(8'h54, 8'h02, 8'h01);                      // mvn (dst $02, src $01)
  emit_end; run;
  check(at_end(0) && only(49, 24'h0100fe) && only(49, 24'h0100ff) && only(49, 24'h010000) && only(49, 24'h010001) &&
        !seen(49, 24'h010100) && !seen(49, 24'h010101) &&
        only(51, 24'h020010) && only(51, 24'h020011) && only(51, 24'h020012) && only(51, 24'h020013) &&
        peek(16'h0010) == 8'he0 && peek(16'h0011) == 8'he1 && peek(16'h0012) == 8'he2 && peek(16'h0013) == 8'he3 &&
        dut.reg_a[15:0] == 16'hffff && dut.reg_x == 32'h00000002 && dut.reg_y == 32'h00000014,
        "F40 MVN 8-bit X wraps $FF -> $00 in page 0 (65816)", "expected 01:00FE,00FF,0000,0001 -> 02:0010-13, X = $02, Y = $14");

  // 65816 native, 8-bit X/Y, MVP: Y wraps $00 -> $FF.
  clear_ram; pp = 16'h0400;
  poke(16'h007e, 8'h7e); poke(16'h007f, 8'h7f); poke(16'h0080, 8'h80); poke(16'h0081, 8'h81);
  emit_native16;
  emit2(8'hc2, 8'h20);                             // rep #$20
  emit3(8'ha9, 8'h03, 8'h00);                      // lda #$0003  (4 bytes)
  emit2(8'ha2, 8'h81); emit2(8'ha0, 8'h01);        // ldx #$81, ldy #$01
  emit3(8'h44, 8'h02, 8'h01);                      // mvp (dst $02, src $01)
  emit_end; run;
  check(at_end(0) && only(49, 24'h010081) && only(49, 24'h010080) && only(49, 24'h01007f) && only(49, 24'h01007e) &&
        only(51, 24'h020001) && only(51, 24'h020000) && only(51, 24'h0200ff) && only(51, 24'h0200fe) &&
        !seen(51, 24'h02ffff) && !seen(51, 24'h02fffe) &&
        peek(16'h0001) == 8'h81 && peek(16'h0000) == 8'h80 && peek(16'h00ff) == 8'h7f && peek(16'h00fe) == 8'h7e &&
        dut.reg_a[15:0] == 16'hffff && dut.reg_x == 32'h0000007d && dut.reg_y == 32'h000000fd,
        "F40 MVP 8-bit Y wraps $00 -> $FF in page 0 (65816)", "expected 01:0081-7E -> 02:0001,0000,00FF,00FE, X = $7D, Y = $FD");

  // 6502 emulation (X = 1 always): MVN with X = $FF wraps to $00.
  clear_ram; pp = 16'h0400;
  poke(16'h00ff, 8'hc3); poke(16'h0000, 8'hc4); poke(16'h0100, 8'hcf);
  emit2(8'ha9, 8'h01);                             // lda #1      (C = $0001: B = 0 after reset)
  emit2(8'ha2, 8'hff); emit2(8'ha0, 8'h40);        // ldx #$ff, ldy #$40
  emit3(8'h54, 8'h02, 8'h01);                      // mvn (dst $02, src $01)
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b11 && only(49, 24'h0100ff) && only(49, 24'h010000) && !seen(49, 24'h010100) &&
        only(51, 24'h020040) && only(51, 24'h020041) && peek(16'h0040) == 8'hc3 && peek(16'h0041) == 8'hc4 &&
        dut.reg_x == 32'h00000001 && dut.reg_y == 32'h00000042,
        "F40 MVN emulation X wraps $FF -> $00", "expected 01:00FF,0000 -> 02:0040/41, X = $01, Y = $42");

  // ======== F41: DBR also applies in emulation mode (65816) ========
  // Reviewer's sequence, from reset: LDA #$02; PHA; PLB; LDX #$05; LDA $1000,X
  // reads 02:1005 (the core read 00:1005).
  clear_ram; pp = 16'h0400;
  poke(16'h1005, 8'h77);
  emit2(8'ha9, 8'h02); emit(8'h48); emit(8'hab);   // lda #$02, pha, plb   DBR = $02
  emit2(8'ha2, 8'h05);                             // ldx #$05
  emit3(8'hbd, 8'h00, 8'h10);                      // lda $1000,x    02:1005
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b11 && dut.dbr == 8'h02 && only(16, 24'h021005) && dut.reg_a[7:0] == 8'h77,
        "F41 emulation LDA abs,X uses DBR (reviewer)", "expected read 02:1005");

  // 6502 emulation, DBR = $12, D = 0, X = 2, Y = 3: every DBR data mode uses
  // DBR; direct page, stack and every pointer stay in bank 0; long modes use
  // the operand bank, [dp] the pointer bank.
  clear_ram; pp = 16'h0400;
  poke(16'h0302, 8'h41);
  poke(16'h0020, 8'h10); poke(16'h0021, 8'h05);                         // ($20)    -> $0510
  poke(16'h0032, 8'h20); poke(16'h0033, 8'h05);                         // ($30,X)  -> $0520
  poke(16'h0040, 8'h30); poke(16'h0041, 8'h05);                         // ($40),Y  -> $0530
  poke(16'h0050, 8'h40); poke(16'h0051, 8'h05); poke(16'h0052, 8'h34);  // [$50]    -> $340540
  poke(16'h0060, 8'hff); poke(16'h0061, 8'hff);                         // ($60),Y  -> $FFFF + 3
  emit2(8'ha9, 8'h12); emit(8'h48); emit(8'hab);   // lda #$12, pha, plb   DBR = $12
  emit2(8'ha2, 8'h02); emit2(8'ha0, 8'h03);        // ldx #2, ldy #3
  emit2(8'ha5, 8'h10);                             // lda $10        00:0010
  emit2(8'hb5, 8'h10);                             // lda $10,x      00:0012
  emit3(8'had, 8'h00, 8'h03);                      // lda $0300      12:0300
  emit3(8'h8d, 8'h01, 8'h03);                      // sta $0301      12:0301
  emit3(8'hee, 8'h02, 8'h03);                      // inc $0302      12:0302 r/w
  emit3(8'hbd, 8'h10, 8'h03);                      // lda $0310,x    12:0312
  emit3(8'hb9, 8'h20, 8'h03);                      // lda $0320,y    12:0323
  emit3(8'h9d, 8'h30, 8'h03);                      // sta $0330,x    12:0332
  emit3(8'hbc, 8'h60, 8'h03);                      // ldy $0360,x    12:0362 (Y = 0)
  emit2(8'ha0, 8'h03);                             // ldy #3
  emit3(8'hbd, 8'hff, 8'hff);                      // lda $ffff,x    13:0001  (bank carry)
  emit(8'haf); emit3(8'h00, 8'h56, 8'h34);         // lda $345600    34:5600
  emit2(8'hb2, 8'h20);                             // lda ($20)      ptr 00:0020, data 12:0510
  emit2(8'ha1, 8'h30);                             // lda ($30,x)    ptr 00:0032, data 12:0520
  emit2(8'hb1, 8'h40);                             // lda ($40),y    ptr 00:0040, data 12:0533
  emit2(8'h91, 8'h40);                             // sta ($40),y    12:0533
  emit2(8'ha7, 8'h50);                             // lda [$50]      ptr 00:0050, data 34:0540
  emit2(8'hb1, 8'h60);                             // lda ($60),y    ptr 00:0060, data 13:0002
  emit3(8'hf4, 8'h60, 8'h05);                      // pea $0560      S = $01FD
  emit2(8'hb3, 8'h01);                             // lda ($01,s),y  ptr 00:01FE, data 12:0563
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b11 && dut.dbr == 8'h12 && only(16, 24'h000010) && only(16, 24'h000012),
        "F41 emulation dp, dp,X stay in bank 0 with DBR = $12", "expected reads 00:0010, 00:0012");
  check(only(16, 24'h120300) && only(28, 24'h120301) && only(16, 24'h120302) && only(28, 24'h120302) &&
        peek(16'h0302) == 8'h42,
        "F41 emulation abs (LDA STA INC) uses DBR", "expected 12:0300, 12:0301, 12:0302 r/w");
  check(only(16, 24'h120312) && only(16, 24'h120323) && only(28, 24'h120332) && only(16, 24'h120362),
        "F41 emulation abs,X / abs,Y (LDA STA LDY) use DBR", "expected 12:0312, 12:0323, 12:0332, 12:0362");
  check(only(16, 24'h130001), "F41 emulation abs,X carries into the next bank", "expected read 13:0001");
  check(only(16, 24'h345600), "F41 emulation long uses the operand bank", "expected read 34:5600");
  check(seen(8, 24'h000020) && seen(8, 24'h000021) && only(16, 24'h120510) &&
        seen(8, 24'h000032) && seen(8, 24'h000033) && only(16, 24'h120520),
        "F41 emulation (dp), (dp,X): pointer bank 0, data DBR", "expected data 12:0510, 12:0520");
  check(seen(8, 24'h000040) && seen(8, 24'h000041) && only(16, 24'h120533) && only(28, 24'h120533) &&
        only(16, 24'h130002),
        "F41 emulation (dp),Y: pointer bank 0, data DBR (+ carry)", "expected data 12:0533 r/w, 13:0002");
  check(seen(8, 24'h000050) && seen(8, 24'h000052) && only(16, 24'h340540),
        "F41 emulation [dp]: data in the pointer bank", "expected data 34:0540");
  check(seen(8, 24'h0001fe) && seen(8, 24'h0001ff) && only(16, 24'h120563),
        "F41 emulation (sr,S),Y: pointer bank 0, data DBR", "expected pointer 00:01FE/FF, data 12:0563");
  check(high_in(8) == 0, "F41 emulation: no pointer read outside bank 0", "expected every FETCH_INDIRECT read in bank 0");

  // ======== F42: 65832 1-byte MVN/MVP with 32-bit X/Y ========
  // X and Y step as full registers (their 24-bit addresses cross 64K banks)
  // and the count is A at its width: 32-bit A counts with all 32 bits; 8/16-
  // bit A counts with A[15:0] (the 65816 C) and keeps A[31:16].

  // Reviewer's sequence: 32-bit A/X/Y, X = $0001FFFE, Y = $00033000, A = 3.
  clear_ram; pp = 16'h0400;
  poke(16'hfffe, 8'ha0); poke(16'hffff, 8'ha1); poke(16'h0000, 8'ha2); poke(16'h0001, 8'ha3);
  emit_native32;
  emit2(8'hc2, 8'h30);                             // rep #$30    A, X, Y 32-bit
  emit5(8'ha9, 8'h03, 8'h00, 8'h00, 8'h00);        // lda #3      (4 bytes)
  emit5(8'ha2, 8'hfe, 8'hff, 8'h01, 8'h00);        // ldx #$0001fffe
  emit5(8'ha0, 8'h00, 8'h30, 8'h03, 8'h00);        // ldy #$00033000
  emit(8'h54);                                     // mvn (1 byte)
  emit_end; run;
  check(at_end(0) && only(49, 24'h01fffe) && only(49, 24'h01ffff) && only(49, 24'h020000) && only(49, 24'h020001) &&
        only(51, 24'h033000) && only(51, 24'h033001) && only(51, 24'h033002) && only(51, 24'h033003) &&
        peek(16'h3000) == 8'ha0 && peek(16'h3001) == 8'ha1 && peek(16'h3002) == 8'ha2 && peek(16'h3003) == 8'ha3 &&
        dut.reg_x == 32'h00020002 && dut.reg_y == 32'h00033004 && dut.reg_a == 32'hffffffff && dut.dbr == 8'h00,
        "F42 65832 MVN 32-bit X crosses 64K (reviewer)", "expected 01:FFFE,FFFF,02:0000,0001 -> 03:3000-03, X = $00020002");

  // 32-bit A/X/Y MVP: X and Y step down across a 64K boundary.
  clear_ram; pp = 16'h0400;
  poke(16'h0001, 8'hb1); poke(16'h0000, 8'hb0); poke(16'hffff, 8'hbf); poke(16'hfffe, 8'hbe);
  emit_native32;
  emit2(8'hc2, 8'h30);                             // rep #$30
  emit5(8'ha9, 8'h03, 8'h00, 8'h00, 8'h00);        // lda #3      (4 bytes)
  emit5(8'ha2, 8'h01, 8'h00, 8'h02, 8'h00);        // ldx #$00020001
  emit5(8'ha0, 8'h01, 8'h00, 8'h04, 8'h00);        // ldy #$00040001
  emit(8'h44);                                     // mvp (1 byte)
  emit_end; run;
  check(at_end(0) && only(49, 24'h020001) && only(49, 24'h020000) && only(49, 24'h01ffff) && only(49, 24'h01fffe) &&
        only(51, 24'h040001) && only(51, 24'h040000) && only(51, 24'h03ffff) && only(51, 24'h03fffe) &&
        dut.reg_x == 32'h0001fffd && dut.reg_y == 32'h0003fffd && dut.reg_a == 32'hffffffff,
        "F42 65832 MVP 32-bit X/Y cross 64K downwards", "expected 02:0001,0000,01:FFFF,FFFE -> 04:0001,0000,03:FFFF,FFFE");

  // 16-bit A (E8 = 0) with 32-bit X/Y: the count is A[15:0]; A[31:16] is kept.
  clear_ram; pp = 16'h0400;
  poke(16'hffff, 8'hc0); poke(16'h0000, 8'hc1); poke(16'h0001, 8'hc2);
  emit_native32;
  emit2(8'hc2, 8'h30);                             // rep #$30    32-bit A, X, Y
  emit5(8'ha9, 8'h02, 8'h00, 8'h05, 8'h00);        // lda #$00050002
  emit(8'h18); emit(8'hb8); emit2(8'h42, 8'hfb);   // clc, clv, xfe  E8 = 0, E16 = 0: 16-bit A, 32-bit X/Y
  emit5(8'ha2, 8'hff, 8'hff, 8'h01, 8'h00);        // ldx #$0001ffff
  emit5(8'ha0, 8'h00, 8'h30, 8'h03, 8'h00);        // ldy #$00033000
  emit(8'h54);                                     // mvn (1 byte), count C = 2 (3 bytes)
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b00 && only(49, 24'h01ffff) && only(49, 24'h020000) && only(49, 24'h020001) &&
        only(51, 24'h033000) && only(51, 24'h033002) && !seen(51, 24'h033003) &&
        peek(16'h3000) == 8'hc0 && peek(16'h3001) == 8'hc1 && peek(16'h3002) == 8'hc2 &&
        dut.reg_a == 32'h0005ffff && dut.reg_x == 32'h00020002 && dut.reg_y == 32'h00033003,
        "F42 65832 MVN 16-bit A: count A[15:0], A[31:16] kept", "expected 3 bytes, A = $0005FFFF, X = $00020002");

  // 32-bit A: the end test uses all 32 bits. A = $00010000 must not stop when
  // A[15:0] reaches 0 (65537 bytes; the run is cut short by the no-fetch
  // watchdog while the move is still going, then checked part-way).
  clear_ram; pp = 16'h0400;
  emit_native32;
  emit2(8'hc2, 8'h30);                             // rep #$30
  emit5(8'ha9, 8'h00, 8'h00, 8'h01, 8'h00);        // lda #$00010000
  emit5(8'ha2, 8'h00, 8'h00, 8'h02, 8'h00);        // ldx #$00020000
  emit5(8'ha0, 8'h00, 8'h80, 8'h03, 8'h00);        // ldy #$00038000
  emit(8'h54);                                     // mvn (1 byte)
  emit_end; run;
  check(run_result == R_HANG && dut.state >= 46 && dut.state <= 51 &&
        dut.reg_x - 32'h00020000 > 32'd16 && dut.reg_a == 32'h00010000 - (dut.reg_x - 32'h00020000) &&
        dut.reg_y - 32'h00038000 == dut.reg_x - 32'h00020000,
        "F42 65832 MVN 32-bit A: count uses all 32 bits", "expected still moving after A[15:0] = 0, A + moved = $00010000");

  // ======== F32/F33: data bank of every data addressing mode (DBR != 0) ========

  // 65816 native, DBR = $12, D = $0200, X = 2, Y = 3. Direct page and stack
  // addresses and every indirect pointer are in bank 0; abs, abs,X, abs,Y and
  // the data of (dp), (dp,X), (dp),Y, (sr,S),Y are in DBR (indexing carries
  // into the next bank); long modes use the operand bank, [dp] the pointer bank.
  clear_ram; pp = 16'h0400;
  poke(16'h0213, 8'h02);                           // ldx $10,y keeps X = 2
  poke(16'h0302, 8'h41); poke(16'h0303, 8'h0f); poke(16'h0307, 8'hff);
  poke(16'h0352, 8'hff); poke(16'h0362, 8'h03); poke(16'h0382, 8'h41); poke(16'h03a3, 8'h02);
  poke(16'h0220, 8'h10); poke(16'h0221, 8'h05);                         // ($20)    -> $0510
  poke(16'h0232, 8'h20); poke(16'h0233, 8'h05);                         // ($30,X)  -> $0520
  poke(16'h0240, 8'h30); poke(16'h0241, 8'h05);                         // ($40),Y  -> $0530
  poke(16'h0250, 8'h40); poke(16'h0251, 8'h05); poke(16'h0252, 8'h34);  // [$50]    -> $340540
  poke(16'h0260, 8'h50); poke(16'h0261, 8'h05); poke(16'h0262, 8'h34);  // [$60],Y  -> $340550
  poke(16'h0270, 8'h34); poke(16'h0271, 8'h12);                         // pei ($70)
  poke(16'h0280, 8'hff); poke(16'h0281, 8'hff);                         // ($80),Y  -> $FFFF + 3
  emit_native16;
  emit2(8'ha9, 8'h12); emit(8'h48); emit(8'hab);   // lda #$12, pha, plb   DBR = $12
  emit3(8'hf4, 8'h00, 8'h02); emit(8'h2b);         // pea $0200, pld       D = $0200
  emit2(8'ha2, 8'h02); emit2(8'ha0, 8'h03);        // ldx #2, ldy #3
  emit2(8'ha5, 8'h10);                             // lda $10        00:0210
  emit2(8'hb5, 8'h10);                             // lda $10,x      00:0212
  emit2(8'hb6, 8'h10);                             // ldx $10,y      00:0213
  emit2(8'ha3, 8'h01);                             // lda $01,s      00:0200
  emit3(8'had, 8'h00, 8'h03);                      // lda $0300      12:0300
  emit3(8'h8d, 8'h01, 8'h03);                      // sta $0301      12:0301
  emit3(8'h0e, 8'h02, 8'h03);                      // asl $0302      12:0302 r/w
  emit3(8'h0c, 8'h03, 8'h03);                      // tsb $0303      12:0303 r/w
  emit3(8'h8e, 8'h04, 8'h03);                      // stx $0304      12:0304
  emit3(8'h8c, 8'h05, 8'h03);                      // sty $0305      12:0305
  emit3(8'hec, 8'h06, 8'h03);                      // cpx $0306      12:0306
  emit3(8'h9c, 8'h07, 8'h03);                      // stz $0307      12:0307
  emit3(8'h2c, 8'h08, 8'h03);                      // bit $0308      12:0308
  emit3(8'hbd, 8'h10, 8'h03);                      // lda $0310,x    12:0312  (F32)
  emit3(8'hb9, 8'h20, 8'h03);                      // lda $0320,y    12:0323  (F32)
  emit3(8'h9d, 8'h30, 8'h03);                      // sta $0330,x    12:0332  (F32)
  emit3(8'h99, 8'h40, 8'h03);                      // sta $0340,y    12:0343
  emit3(8'h9e, 8'h50, 8'h03);                      // stz $0350,x    12:0352
  emit3(8'hbc, 8'h60, 8'h03);                      // ldy $0360,x    12:0362
  emit3(8'h3c, 8'h70, 8'h03);                      // bit $0370,x    12:0372
  emit3(8'hfe, 8'h80, 8'h03);                      // inc $0380,x    12:0382 r/w
  emit3(8'hd9, 8'h90, 8'h03);                      // cmp $0390,y    12:0393
  emit3(8'hbe, 8'ha0, 8'h03);                      // ldx $03a0,y    12:03A3
  emit3(8'hbd, 8'hff, 8'hff);                      // lda $ffff,x    13:0001  (bank carry)
  emit(8'haf); emit3(8'h00, 8'h56, 8'h34);         // lda $345600    34:5600
  emit(8'hbf); emit3(8'h00, 8'h56, 8'h34);         // lda $345600,x  34:5602
  emit(8'h8f); emit3(8'h10, 8'h56, 8'h34);         // sta $345610    34:5610
  emit2(8'hb2, 8'h20);                             // lda ($20)      ptr 00:0220, data 12:0510
  emit2(8'ha1, 8'h30);                             // lda ($30,x)    ptr 00:0232, data 12:0520
  emit2(8'hb1, 8'h40);                             // lda ($40),y    ptr 00:0240, data 12:0533
  emit2(8'h91, 8'h40);                             // sta ($40),y    12:0533
  emit2(8'ha7, 8'h50);                             // lda [$50]      ptr 00:0250, data 34:0540
  emit2(8'hb7, 8'h60);                             // lda [$60],y    ptr 00:0260, data 34:0553
  emit2(8'hb1, 8'h80);                             // lda ($80),y    ptr 00:0280, data 13:0002
  emit3(8'hf4, 8'h60, 8'h05);                      // pea $0560      S = $01FD
  emit2(8'hb3, 8'h01);                             // lda ($01,s),y  ptr 00:01FE, data 12:0563
  emit2(8'hd4, 8'h70);                             // pei ($70)      ptr 00:0270
  emit_end; run;
  check(at_end(0) && only(16, 24'h000210) && only(16, 24'h000212) && only(16, 24'h000213),
        "DBR dp, dp,X, dp,Y in bank 0", "expected reads 00:0210, 00:0212, 00:0213");
  check(only(16, 24'h000200), "DBR sr,S in bank 0", "expected read 00:0200");
  check(only(16, 24'h120300) && only(28, 24'h120301) && only(16, 24'h120302) && only(28, 24'h120302) &&
        only(16, 24'h120303) && only(28, 24'h120303) && only(28, 24'h120304) && only(28, 24'h120305) &&
        only(16, 24'h120306) && only(28, 24'h120307) && only(16, 24'h120308) &&
        peek(16'h0302) == 8'h82 && peek(16'h0307) == 8'h00,
        "DBR abs (LDA STA ASL TSB STX STY CPX STZ BIT)", "expected every access in bank $12");
  check(only(16, 24'h120312), "F32 LDA abs,X uses DBR", "expected read 12:0312");
  check(only(16, 24'h120323), "F32 LDA abs,Y uses DBR", "expected read 12:0323");
  check(only(28, 24'h120332), "F32 STA abs,X uses DBR", "expected write 12:0332");
  check(only(28, 24'h120343) && only(28, 24'h120352) && only(16, 24'h120362) && only(16, 24'h120372) &&
        only(16, 24'h120382) && only(28, 24'h120382) && only(16, 24'h120393) && only(16, 24'h1203a3) &&
        peek(16'h0352) == 8'h00 && peek(16'h0382) == 8'h42,
        "F32 STA abs,Y / STZ LDY BIT INC abs,X / CMP LDX abs,Y use DBR", "expected every access in bank $12");
  check(only(16, 24'h130001), "F32 abs,X carries into the next bank", "expected read 13:0001");
  check(only(16, 24'h345600) && only(16, 24'h345602) && only(28, 24'h345610),
        "DBR long, long,X use the operand bank", "expected 34:5600, 34:5602, 34:5610");
  check(seen(8, 24'h000220) && seen(8, 24'h000221) && only(16, 24'h120510),
        "F33 (dp): pointer bank 0, data DBR", "expected pointer 00:0220/21, data 12:0510");
  check(seen(8, 24'h000232) && seen(8, 24'h000233) && only(16, 24'h120520),
        "F33 (dp,X): pointer bank 0, data DBR", "expected pointer 00:0232/33, data 12:0520");
  check(seen(8, 24'h000240) && seen(8, 24'h000241) && only(16, 24'h120533) && only(28, 24'h120533),
        "F33 (dp),Y: pointer bank 0, data DBR", "expected pointer 00:0240/41, data 12:0533");
  check(seen(8, 24'h000250) && seen(8, 24'h000251) && seen(8, 24'h000252) && only(16, 24'h340540),
        "F33 [dp]: pointer bank 0, data pointer bank", "expected pointer 00:0250-52, data 34:0540");
  check(seen(8, 24'h000260) && seen(8, 24'h000261) && seen(8, 24'h000262) && only(16, 24'h340553),
        "F33 [dp],Y: pointer bank 0, data pointer bank + Y", "expected pointer 00:0260-62, data 34:0553");
  check(seen(8, 24'h000280) && seen(8, 24'h000281) && only(16, 24'h130002),
        "F33 (dp),Y carries into the next bank", "expected pointer 00:0280/81, data 13:0002");
  check(seen(8, 24'h0001fe) && seen(8, 24'h0001ff) && only(16, 24'h120563),
        "F33 (sr,S),Y: pointer bank 0, data DBR", "expected pointer 00:01FE/FF, data 12:0563");
  check(only(16, 24'h000270) && only(16, 24'h000271), "DBR PEI (dp) pointer in bank 0", "expected reads 00:0270/71");
  check(high_in(8) == 0, "F33 no pointer read outside bank 0", "expected every FETCH_INDIRECT read in bank 0");

  // 65832 native: 32-bit X/Y index from {DBR, abs} and from the (dp),Y pointer (24-bit result).
  clear_ram; pp = 16'h0400;
  poke(16'h0010, 8'h00); poke(16'h0011, 8'h05);    // ($10) -> $0500
  emit_native32;
  emit2(8'ha9, 8'h12); emit(8'h48); emit(8'hab);   // lda #$12, pha, plb   DBR = $12
  emit2(8'hc2, 8'h10);                             // rep #$10             X/Y 32-bit
  emit5(8'ha2, 8'h02, 8'h00, 8'h01, 8'h00);        // ldx #$00010002
  emit5(8'ha0, 8'h03, 8'h00, 8'h01, 8'h00);        // ldy #$00010003
  emit3(8'hbd, 8'h00, 8'h03);                      // lda $0300,x    13:0302
  emit3(8'hb9, 8'h00, 8'h03);                      // lda $0300,y    13:0303
  emit3(8'h9d, 8'h10, 8'h03);                      // sta $0310,x    13:0312
  emit2(8'hb1, 8'h10);                             // lda ($10),y    ptr 00:0010, data 13:0503
  emit_end; run;
  check(at_end(0) && dut.flags[9:8] == 2'b01 && only(16, 24'h130302) && only(16, 24'h130303) &&
        only(28, 24'h130312) && seen(8, 24'h000010) && seen(8, 24'h000011) && only(16, 24'h130503) &&
        high_in(8) == 0,
        "F32/F33 65832 32-bit X/Y: {DBR,abs}+X, ptr bank 0", "expected 13:0302, 13:0303, 13:0312, 13:0503");

  // ======== direct page wrap with D != 0 ========

  // Emulation, D = $0200 (DL = 0): dp,X wraps in the direct page: $F0 + $20 -> $0210.
  clear_ram; pp = 16'h0400;
  poke(16'h0210, 8'h5a); poke(16'h0310, 8'hee);
  emit3(8'hf4, 8'h00, 8'h02); emit(8'h2b);         // pea $0200, pld
  emit2(8'ha2, 8'h20); emit2(8'hb5, 8'hf0);        // ldx #$20, lda $f0,x
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h5a && only(16, 24'h000210),
        "DP emu D=$0200 dp,X wraps in the page", "expected A = $5A from $0210");

  // Emulation, D = $0201 (DL != 0): no page wrap: $0201 + $F0 + $20 = $0311.
  clear_ram; pp = 16'h0400;
  poke(16'h0211, 8'hee); poke(16'h0311, 8'h77);
  emit3(8'hf4, 8'h01, 8'h02); emit(8'h2b);         // pea $0201, pld
  emit2(8'ha2, 8'h20); emit2(8'hb5, 8'hf0);        // ldx #$20, lda $f0,x
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h77, "DP emu D=$0201 dp,X does not wrap", "expected A = $77 from $0311");

  // Emulation, D = $0200: LDX dp,Y wraps in the page.
  clear_ram; pp = 16'h0400;
  poke(16'h0210, 8'h42); poke(16'h0310, 8'hee);
  emit3(8'hf4, 8'h00, 8'h02); emit(8'h2b);         // pea $0200, pld
  emit2(8'ha0, 8'h20); emit2(8'hb6, 8'hf0);        // ldy #$20, ldx $f0,y
  emit_end; run;
  check(at_end(0) && dut.reg_x[7:0] == 8'h42, "DP emu D=$0200 LDX dp,Y wraps in the page", "expected X = $42 from $0210");

  // Emulation, D = $0200: ($FF),Y takes the pointer high byte from $0200.
  clear_ram; pp = 16'h0400;
  poke(16'h02ff, 8'h40); poke(16'h0200, 8'h03); poke(16'h0300, 8'h05);
  poke(16'h0341, 8'h99); poke(16'h0541, 8'h11);
  emit3(8'hf4, 8'h00, 8'h02); emit(8'h2b);         // pea $0200, pld
  emit2(8'ha0, 8'h01); emit2(8'hb1, 8'hff);        // ldy #1, lda ($ff),y
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h99 && seen(8, 24'h0002ff) && seen(8, 24'h000200),
        "DP emu D=$0200 ($FF),Y pointer wraps", "expected pointer $02FF/$0200, A = $99");

  // Emulation, D = $0200: ($FE,X) with X = 1: pointer at $02FF/$0200.
  clear_ram; pp = 16'h0400;
  poke(16'h02ff, 8'h40); poke(16'h0200, 8'h03); poke(16'h0300, 8'h05);
  poke(16'h0340, 8'h98); poke(16'h0540, 8'h11);
  emit3(8'hf4, 8'h00, 8'h02); emit(8'h2b);         // pea $0200, pld
  emit2(8'ha2, 8'h01); emit2(8'ha1, 8'hfe);        // ldx #1, lda ($fe,x)
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h98, "DP emu D=$0200 ($FE,X) pointer wraps", "expected A = $98 via $02FF/$0200");

  // Emulation, D = $0201: ($FE,X) with X = 1: D + $FF = $0300, no wrap.
  clear_ram; pp = 16'h0400;
  poke(16'h0300, 8'h50); poke(16'h0301, 8'h03); poke(16'h0350, 8'h97);
  poke(16'h0201, 8'h60); poke(16'h0360, 8'hee);
  emit3(8'hf4, 8'h01, 8'h02); emit(8'h2b);         // pea $0201, pld
  emit2(8'ha2, 8'h01); emit2(8'ha1, 8'hfe);        // ldx #1, lda ($fe,x)
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h97 && seen(8, 24'h000300) && seen(8, 24'h000301),
        "DP emu D=$0201 ($FE,X) does not wrap", "expected pointer $0300/$0301, A = $97");

  // 65816 native, D = $0200: ($FF),Y does not wrap in the page: pointer $02FF/$0300.
  clear_ram; pp = 16'h0400;
  poke(16'h02ff, 8'h40); poke(16'h0200, 8'h03); poke(16'h0300, 8'h05);
  poke(16'h0341, 8'h99); poke(16'h0541, 8'h11);
  emit_native16;
  emit3(8'hf4, 8'h00, 8'h02); emit(8'h2b);         // pea $0200, pld
  emit2(8'ha0, 8'h01); emit2(8'hb1, 8'hff);        // ldy #1, lda ($ff),y
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h11, "DP native D=$0200 ($FF),Y no page wrap", "expected A = $11 from $0541");

  // 65816 native, D = $FFF0: dp $20 wraps in bank 0 to 00:0010.
  clear_ram; pp = 16'h0400;
  poke(16'h0010, 8'h3c);
  emit_native16;
  emit3(8'hf4, 8'hf0, 8'hff); emit(8'h2b);         // pea $fff0, pld
  emit2(8'ha5, 8'h20);                             // lda $20
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h3c && only(16, 24'h000010),
        "DP native D=$FFF0 dp wraps in bank 0", "expected read 00:0010");

  // 65816 native, D = $FF00, 16-bit X = $0200: dp,X = $10110 wraps in bank 0 to 00:0110.
  clear_ram; pp = 16'h0400;
  poke(16'h0110, 8'h3d);
  emit_native16;
  emit3(8'hf4, 8'h00, 8'hff); emit(8'h2b);         // pea $ff00, pld
  emit2(8'hc2, 8'h10);                             // rep #$10
  emit3(8'ha2, 8'h00, 8'h02);                      // ldx #$0200
  emit2(8'hb5, 8'h10);                             // lda $10,x
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h3d && only(16, 24'h000110),
        "DP native D=$FF00 dp,X wraps in bank 0", "expected read 00:0110");

  // 65816 native, D = $FFFF, DBR = $12: ($00) pointer at 00:FFFF and 00:0000.
  clear_ram; pp = 16'h0400;
  poke(16'hffff, 8'h70); poke(16'h0000, 8'h05); poke(16'h0570, 8'h3e);
  emit_native16;
  emit2(8'ha9, 8'h12); emit(8'h48); emit(8'hab);   // lda #$12, pha, plb
  emit3(8'hf4, 8'hff, 8'hff); emit(8'h2b);         // pea $ffff, pld
  emit2(8'hb2, 8'h00);                             // lda ($00)
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h3e && seen(8, 24'h00ffff) && seen(8, 24'h000000) && only(16, 24'h120570),
        "DP native D=$FFFF (dp) pointer wraps in bank 0", "expected pointer 00:FFFF/00:0000, data 12:0570");

  // 65816 native, D = $FFFE: [$00] pointer at 00:FFFE, 00:FFFF, 00:0000.
  clear_ram; pp = 16'h0400;
  poke(16'hfffe, 8'h80); poke(16'hffff, 8'h05); poke(16'h0000, 8'h21); poke(16'h0580, 8'h3f);
  emit_native16;
  emit3(8'hf4, 8'hfe, 8'hff); emit(8'h2b);         // pea $fffe, pld
  emit2(8'ha7, 8'h00);                             // lda [$00]
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h3f && seen(8, 24'h00fffe) && seen(8, 24'h00ffff) && seen(8, 24'h000000) &&
        only(16, 24'h210580),
        "DP native D=$FFFE [dp] pointer wraps in bank 0", "expected pointer 00:FFFE-00:0000, data 21:0580");

  // ======== native BRK / COP / RTI ========

  // 65816 native BRK from bank 1: vector $FFE6; pushes PBR, PC+2, P (no B);
  // handler runs with PBR = 0, I = 1, D = 0; RTI pulls 4 bytes and returns to 01:0414.
  clear_ram; pp = 16'h0400;
  poke(16'hffe6, 8'h00); poke(16'hffe7, 8'h06);
  poke(16'hfffe, 8'h00); poke(16'hffff, 8'h07);    // emulation vector -> $0700 (wrong path)
  poke(16'hffd6, 8'h00); poke(16'hffd7, 8'h07);    // T42: 65832 vector -> $0700 (wrong path)
  poke(16'h0700, 8'h4c); poke(16'h0701, 8'h00); poke(16'h0702, 8'h07);
  emit_native16;                                   // 0400
  emit(8'h5c); emit3(8'h0e, 8'h04, 8'h01);         // 0402 jml $01040e
  pp = 16'h040e;
  emit2(8'ha9, 8'h01); emit(8'hf8); emit(8'h38);   // 040E lda #1, sed, sec
  emit2(8'h00, 8'hea);                             // 0412 brk
  emit(8'h08); emit(8'h68); emit3(8'h8d, 8'h00, 8'h03);  // 0414 php, pla, sta $0300
  emit_end;                                        // 0419 (bank 1)
  pp = 16'h0600;
  emit(8'h08); emit(8'h68); emit3(8'h8d, 8'h01, 8'h03);  // php, pla, sta $0301   (handler P)
  emit(8'h4b); emit(8'h68); emit3(8'h8d, 8'h02, 8'h03);  // phk, pla, sta $0302   (handler PBR)
  emit3(8'had, 8'hff, 8'h01); emit3(8'h8d, 8'h03, 8'h03); // lda $01ff, sta $0303 (stacked PBR)
  emit(8'h40);                                     // rti
  run;
  // ($01FF) is overwritten by the PHP after RTI, so the stacked PBR is checked via $0303.
  check(run_result == R_TRAP && last_fetch == 24'h010419 && peek(16'h0303) == 8'h01 && peek(16'h01fe) == 8'h04 &&
        peek(16'h01fd) == 8'h14 && peek(16'h01fc) == 8'h3d && peek(16'h0301) == 8'h35 && peek(16'h0302) == 8'h00 &&
        peek(16'h0300) == 8'h3d && dut.sp == 16'h01ff && dut.pbr == 8'h01 && dut.flags[9:8] == 2'b10,
        "BRK native: vector $FFE6, 4-byte frame, RTI", "expected stack 01 04 14 3D (I = 1 from reset), handler P = $35 PBR = 0, back at 01:0419");

  // 65816 native COP: vector $FFE4, signature byte skipped, RTI returns after it.
  clear_ram; pp = 16'h0400;
  poke(16'hffe4, 8'h00); poke(16'hffe5, 8'h06);
  poke(16'hfff4, 8'h00); poke(16'hfff5, 8'h07);    // emulation vector -> $0700 (wrong path)
  poke(16'hffd4, 8'h00); poke(16'hffd5, 8'h07);    // T42: 65832 vector -> $0700 (wrong path)
  poke(16'h0700, 8'h4c); poke(16'h0701, 8'h00); poke(16'h0702, 8'h07);
  emit_native16;                                   // 0400
  emit2(8'ha2, 8'h10);                             // 0402 ldx #$10
  emit2(8'h02, 8'he8);                             // 0404 cop  (signature = INX opcode)
  emit(8'he8);                                     // 0406 inx
  emit_end;                                        // 0407
  pp = 16'h0600; emit(8'hc8); emit(8'h40);         // iny, rti
  run;
  check(at_end(0) && dut.reg_x[7:0] == 8'h11 && dut.reg_y[7:0] == 8'h01 && dut.sp == 16'h01ff &&
        peek(16'h01ff) == 8'h00 && peek(16'h01fe) == 8'h04 && peek(16'h01fd) == 8'h06 && peek(16'h01fc) == 8'h35 &&
        dut.flags[9:8] == 2'b10,
        "COP native: vector $FFE4, 4-byte frame, RTI", "expected X = $11, Y = 1, stack 00 04 06 35");

  // 65832 native BRK: 65832 vector $FFD6 (T42 N1, W65C832 datasheet Table 6-2),
  // 4-byte frame, RTI keeps E16/E8 = 01. The 65816 and emulation vectors lead
  // to $0700 (wrong path).
  clear_ram; pp = 16'h0400;
  poke(16'hffd6, 8'h00); poke(16'hffd7, 8'h06);
  poke(16'hffe6, 8'h00); poke(16'hffe7, 8'h07); poke(16'hfffe, 8'h00); poke(16'hffff, 8'h07);
  poke(16'h0700, 8'h4c); poke(16'h0701, 8'h00); poke(16'h0702, 8'h07);
  emit_native32;                                   // 0400
  emit2(8'h00, 8'hea);                             // 0405 brk
  emit(8'hc8);                                     // 0407 iny
  emit_end;                                        // 0408
  pp = 16'h0600; emit(8'he8); emit(8'h40);         // inx, rti
  run;
  check(at_end(0) && dut.reg_x[7:0] == 8'h01 && dut.reg_y[7:0] == 8'h01 && dut.sp == 16'h01ff &&
        peek(16'h01ff) == 8'h00 && peek(16'h01fe) == 8'h04 && peek(16'h01fd) == 8'h07 && peek(16'h01fc) == 8'h74 &&
        dut.flags[9:8] == 2'b01,
        "BRK 65832 native: vector $FFD6, 4-byte frame, RTI", "expected stack 00 04 07 74, E16/E8 = 01");

  // T42 (N1): 65832 native COP (E8 = 1): vector $FFD4, 4-byte frame, RTI.
  clear_ram; pp = 16'h0400;
  poke(16'hffd4, 8'h00); poke(16'hffd5, 8'h06);
  poke(16'hffe4, 8'h00); poke(16'hffe5, 8'h07); poke(16'hfff4, 8'h00); poke(16'hfff5, 8'h07);
  poke(16'h0700, 8'h4c); poke(16'h0701, 8'h00); poke(16'h0702, 8'h07);
  emit_native32;                                   // 0400
  emit2(8'h02, 8'hea);                             // 0405 cop
  emit(8'hc8);                                     // 0407 iny
  emit_end;                                        // 0408
  pp = 16'h0600; emit(8'he8); emit(8'h40);         // inx, rti
  run;
  check(at_end(0) && dut.reg_x[7:0] == 8'h01 && dut.reg_y[7:0] == 8'h01 && dut.sp == 16'h01ff &&
        peek(16'h01ff) == 8'h00 && peek(16'h01fe) == 8'h04 && peek(16'h01fd) == 8'h07 && peek(16'h01fc) == 8'h74 &&
        dut.flags[9:8] == 2'b01,
        "COP 65832 native: vector $FFD4, 4-byte frame, RTI", "expected stack 00 04 07 74, E16/E8 = 01");

  // T42 (N1): 65832 native with E8 = 0 (clc xce clc clv xfe): BRK -> $FFD6 and
  // COP -> $FFD4 as well (the vector depends on E16 only); RTI keeps E16/E8 = 00.
  clear_ram; pp = 16'h0400;
  poke(16'hffd6, 8'h00); poke(16'hffd7, 8'h06); poke(16'hffd4, 8'h00); poke(16'hffd5, 8'h06);
  poke(16'hffe6, 8'h00); poke(16'hffe7, 8'h07); poke(16'hfffe, 8'h00); poke(16'hffff, 8'h07);
  poke(16'hffe4, 8'h00); poke(16'hffe5, 8'h07); poke(16'hfff4, 8'h00); poke(16'hfff5, 8'h07);
  poke(16'h0700, 8'h4c); poke(16'h0701, 8'h00); poke(16'h0702, 8'h07);
  emit(8'h18); emit(8'hfb); emit(8'h18); emit(8'hb8); emit2(8'h42, 8'hfb);  // 0400 clc xce clc clv xfe: E16 = 0, E8 = 0
  emit2(8'h00, 8'hea);                             // 0406 brk
  emit2(8'h02, 8'hea);                             // 0408 cop
  emit(8'hc8);                                     // 040A iny
  emit_end;                                        // 040B
  pp = 16'h0600; emit(8'he8); emit(8'h40);         // inx, rti
  run;
  check(at_end(0) && dut.reg_x[7:0] == 8'h02 && dut.reg_y[7:0] == 8'h01 && dut.sp == 16'h01ff &&
        peek(16'h01ff) == 8'h00 && peek(16'h01fe) == 8'h04 && peek(16'h01fd) == 8'h0a && peek(16'h01fc) == 8'h74 &&
        dut.flags[9:8] == 2'b00,
        "BRK and COP 65832 native E8=0: vectors $FFD6/$FFD4, RTI", "expected X = 2, last stack 00 04 0A 74, E16/E8 = 00");

  // ======== decimal mode: 32-bit SBC and bus stalls ========

  // 32-bit decimal SBC: $12345678 - $79 = $12345599 (C = 1); $0 - 1 = $99999999
  // (C = 0, N = 1); $50000000 - $49999999 = $00000001 (C = 1).
  clear_ram; pp = 16'h0400;
  emit_native32;
  emit2(8'hc2, 8'h20);                             // rep #$20   A 32-bit
  emit(8'hf8); emit(8'h38);                        // sed, sec
  emit5(8'ha9, 8'h78, 8'h56, 8'h34, 8'h12);        // lda #$12345678
  emit5(8'he9, 8'h79, 8'h00, 8'h00, 8'h00);        // sbc #$00000079  -> $12345599
  emit3(8'h8d, 8'h20, 8'h03);                      // sta $0320
  emit(8'h08);                                     // php -> $01FF
  emit(8'h38);                                     // sec
  emit5(8'ha9, 8'h00, 8'h00, 8'h00, 8'h50);        // lda #$50000000
  emit5(8'he9, 8'h99, 8'h99, 8'h99, 8'h49);        // sbc #$49999999  -> $00000001
  emit3(8'h8d, 8'h24, 8'h03);                      // sta $0324
  emit(8'h08);                                     // php -> $01FE
  emit(8'h38);                                     // sec
  emit5(8'ha9, 8'h00, 8'h00, 8'h00, 8'h00);        // lda #0
  emit5(8'he9, 8'h01, 8'h00, 8'h00, 8'h00);        // sbc #1          -> $99999999
  emit_end; run;
  check(at_end(0) && peek(16'h0320) == 8'h99 && peek(16'h0321) == 8'h55 && peek(16'h0322) == 8'h34 &&
        peek(16'h0323) == 8'h12 && (peek(16'h01ff) & 8'hc3) == 8'h01 &&
        peek(16'h0324) == 8'h01 && peek(16'h0325) == 8'h00 && peek(16'h0326) == 8'h00 && peek(16'h0327) == 8'h00 &&
        (peek(16'h01fe) & 8'hc3) == 8'h01 &&
        dut.reg_a == 32'h99999999 && dut.flags[0] == 0 && dut.flags[7] == 1 && dut.flags[1] == 0 && dut.flags[6] == 0,
        "F19 decimal SBC (32-bit)", "expected $12345599 C=1, $00000001 C=1, $99999999 C=0 N=1");

  // Bus stalls (mem_bus_halted) during decimal ADC/SBC, 8/16/32-bit: same results.
  clear_ram; pp = 16'h0400;
  emit(8'hf8); emit(8'h18);                        // sed, clc
  emit2(8'ha9, 8'h19); emit2(8'h69, 8'h28);        // lda #$19, adc #$28 -> $47
  emit2(8'h85, 8'h20);                             // sta $20
  emit(8'h38);                                     // sec
  emit2(8'ha9, 8'h50); emit2(8'he9, 8'h01);        // lda #$50, sbc #$01 -> $49
  emit2(8'h85, 8'h21);                             // sta $21
  emit(8'h08);                                     // php
  emit_end;
  stall_en = 1; run; stall_en = 0;
  check(at_end(0) && peek(16'h0020) == 8'h47 && peek(16'h0021) == 8'h49 && (peek(16'h01ff) & 8'h01) == 1 &&
        stall_dec > 0,
        "Stall in STATE_DECIMAL: 8-bit ADC/SBC", "expected $47, $49, C = 1 with stalls in STATE_DECIMAL");
  $display("   (8-bit: %0d stalled clock enables, %0d in STATE_DECIMAL)", stall_all, stall_dec);

  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h20);                             // rep #$20
  emit(8'hf8); emit(8'h18);                        // sed, clc
  emit3(8'ha9, 8'h99, 8'h19); emit3(8'h69, 8'h01, 8'h00);  // lda #$1999, adc #$0001 -> $2000
  emit3(8'h8d, 8'h20, 8'h03);                      // sta $0320
  emit(8'h38);                                     // sec
  emit3(8'ha9, 8'h00, 8'h00); emit3(8'he9, 8'h01, 8'h00);  // lda #0, sbc #1 -> $9999, C = 0
  emit_end;
  stall_en = 1; run; stall_en = 0;
  check(at_end(0) && peek(16'h0320) == 8'h00 && peek(16'h0321) == 8'h20 && dut.reg_a[15:0] == 16'h9999 &&
        dut.flags[0] == 0 && dut.flags[7] == 1 && stall_dec > 0,
        "Stall in STATE_DECIMAL: 16-bit ADC/SBC", "expected $2000, $9999 C = 0 N = 1 with stalls");
  $display("   (16-bit: %0d stalled clock enables, %0d in STATE_DECIMAL)", stall_all, stall_dec);

  clear_ram; pp = 16'h0400;
  emit_native32;
  emit2(8'hc2, 8'h20);                             // rep #$20
  emit(8'hf8); emit(8'h18);                        // sed, clc
  emit5(8'ha9, 8'h78, 8'h56, 8'h34, 8'h12);        // lda #$12345678
  emit5(8'h69, 8'h21, 8'h43, 8'h65, 8'h87);        // adc #$87654321 -> $99999999, C = 0
  emit3(8'h8d, 8'h20, 8'h03);                      // sta $0320
  emit(8'h08);                                     // php -> $01FF
  emit(8'h38);                                     // sec
  emit5(8'ha9, 8'h78, 8'h56, 8'h34, 8'h12);        // lda #$12345678
  emit5(8'he9, 8'h79, 8'h00, 8'h00, 8'h00);        // sbc #$79 -> $12345599, C = 1
  emit_end;
  stall_en = 1; run; stall_en = 0;
  check(at_end(0) && peek(16'h0320) == 8'h99 && peek(16'h0321) == 8'h99 && peek(16'h0322) == 8'h99 &&
        peek(16'h0323) == 8'h99 && (peek(16'h01ff) & 8'h01) == 0 && dut.reg_a == 32'h12345599 &&
        dut.flags[0] == 1 && stall_dec > 0,
        "Stall in STATE_DECIMAL: 32-bit ADC/SBC", "expected $99999999 C = 0, $12345599 C = 1 with stalls");
  $display("   (32-bit: %0d stalled clock enables, %0d in STATE_DECIMAL)", stall_all, stall_dec);

  // ======== T42 N2-N5 (found by tb_65832): operand bank wrap, X-sized LDX/LDY/CPX/CPY ========
  // docs/w65c832-rules.md R11: every byte of a direct-page, stack-relative or
  // PEI operand is in bank 0 and wraps from $00FFFF to $000000. R12: abs, long
  // and the result of the indexed/indirect modes carry into the next bank.
  // R13: operand bytes wrap inside the program bank. flat_memory_bus ignores
  // the bank for the data, so these checks use the 24-bit access trace.

  // N2: 65816 native, 16-bit A, D = $FF00: LDA $FF reads 00:FFFF, 00:0000.
  clear_ram; pp = 16'h0400;
  poke(16'hffff, 8'h34); poke(16'h0000, 8'h12);
  emit_native16;
  emit2(8'hc2, 8'h20);                             // rep #$20
  emit3(8'hf4, 8'h00, 8'hff); emit(8'h2b);         // pea $ff00, pld
  emit2(8'ha5, 8'hff);                             // lda $ff
  emit_end; run;
  check(at_end(0) && dut.reg_a[15:0] == 16'h1234 && only(16, 24'h00ffff) && only(16, 24'h000000),
        "N2 LDA dp 16-bit at D+dp=$FFFF wraps in bank 0", "expected A = $1234 from 00:FFFF, 00:0000");

  // N2: STA dp 16-bit at D+dp = $FFFF writes 00:FFFF, 00:0000.
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h20);                             // rep #$20
  emit3(8'hf4, 8'h00, 8'hff); emit(8'h2b);         // pea $ff00, pld
  emit3(8'ha9, 8'h78, 8'h56);                      // lda #$5678
  emit2(8'h85, 8'hff);                             // sta $ff
  emit_end; run;
  check(at_end(0) && peek(16'hffff) == 8'h78 && peek(16'h0000) == 8'h56 && only(28, 24'h00ffff) &&
        only(28, 24'h000000),
        "N2 STA dp 16-bit at D+dp=$FFFF wraps in bank 0", "expected writes 00:FFFF = $78, 00:0000 = $56");

  // N2: INC dp 16-bit read-modify-write at D+dp = $FFFF: $12FF + 1 = $1300.
  clear_ram; pp = 16'h0400;
  poke(16'hffff, 8'hff); poke(16'h0000, 8'h12);
  emit_native16;
  emit2(8'hc2, 8'h20);                             // rep #$20
  emit3(8'hf4, 8'h00, 8'hff); emit(8'h2b);         // pea $ff00, pld
  emit2(8'he6, 8'hff);                             // inc $ff
  emit_end; run;
  check(at_end(0) && peek(16'hffff) == 8'h00 && peek(16'h0000) == 8'h13 && only(16, 24'h000000) &&
        only(28, 24'h00ffff) && only(28, 24'h000000),
        "N2 INC dp 16-bit RMW at $FFFF wraps in bank 0", "expected $1300 at 00:FFFF/00:0000, no bank-1 access");

  // N2: LDA dp,X 16-bit, D = $FF00, X = $0F: D + $F0 + X = $FFFF.
  clear_ram; pp = 16'h0400;
  poke(16'hffff, 8'h21); poke(16'h0000, 8'h43);
  emit_native16;
  emit2(8'hc2, 8'h20);                             // rep #$20
  emit3(8'hf4, 8'h00, 8'hff); emit(8'h2b);         // pea $ff00, pld
  emit2(8'ha2, 8'h0f);                             // ldx #$0f
  emit2(8'hb5, 8'hf0);                             // lda $f0,x
  emit_end; run;
  check(at_end(0) && dut.reg_a[15:0] == 16'h4321 && only(16, 24'h00ffff) && only(16, 24'h000000),
        "N2 LDA dp,X 16-bit at $FFFF wraps in bank 0", "expected A = $4321 from 00:FFFF, 00:0000");

  // N2: PEI ($FF) with D = $FF00: the word is at 00:FFFF, 00:0000.
  clear_ram; pp = 16'h0400;
  poke(16'hffff, 8'hcd); poke(16'h0000, 8'hab);
  emit_native16;
  emit3(8'hf4, 8'h00, 8'hff); emit(8'h2b);         // pea $ff00, pld
  emit2(8'hd4, 8'hff);                             // pei ($ff)
  emit_end; run;
  check(at_end(0) && peek(16'h01ff) == 8'hab && peek(16'h01fe) == 8'hcd && only(16, 24'h00ffff) &&
        only(16, 24'h000000),
        "N2 PEI (dp) word at $FFFF wraps in bank 0", "expected $ABCD pushed, reads 00:FFFF, 00:0000");

  // N2: 65832 native, 32-bit A: LDA $FE with D = $FF00: 00:FFFE, 00:FFFF, 00:0000, 00:0001.
  clear_ram; pp = 16'h0400;
  poke(16'hfffe, 8'h11); poke(16'hffff, 8'h22); poke(16'h0000, 8'h33); poke(16'h0001, 8'h44);
  emit_native32;
  emit3(8'hf4, 8'h00, 8'hff); emit(8'h2b);         // pea $ff00, pld
  emit2(8'hc2, 8'h20);                             // rep #$20   A 32-bit
  emit2(8'ha5, 8'hfe);                             // lda $fe
  emit_end; run;
  check(at_end(0) && dut.reg_a == 32'h44332211 && only(16, 24'h00fffe) && only(16, 24'h00ffff) &&
        only(16, 24'h000000) && only(16, 24'h000001),
        "N2 65832 LDA dp 32-bit at $FFFE wraps in bank 0", "expected A = $44332211 from 00:FFFE-00:0001");

  // R12 guard for the N2 fix: 16-bit data-bank operands at DBR:$FFFF still
  // carry into the next bank: abs, abs,X, long and (dp) -> 12:FFFF, 13:0000.
  clear_ram; pp = 16'h0400;
  poke(16'h0010, 8'hff); poke(16'h0011, 8'hff);    // ($10) -> $FFFF
  emit_native16;
  emit2(8'ha9, 8'h12); emit(8'h48); emit(8'hab);   // lda #$12, pha, plb   DBR = $12
  emit2(8'hc2, 8'h20);                             // rep #$20
  emit2(8'ha2, 8'h01);                             // ldx #1
  emit3(8'had, 8'hff, 8'hff);                      // lda $ffff      12:FFFF, 13:0000
  emit3(8'h9d, 8'hfe, 8'hff);                      // sta $fffe,x    12:FFFF, 13:0000
  emit(8'haf); emit3(8'hff, 8'hff, 8'h12);         // lda $12ffff    12:FFFF, 13:0000
  emit2(8'hb2, 8'h10);                             // lda ($10)      12:FFFF, 13:0000
  emit2(8'h92, 8'h10);                             // sta ($10)      12:FFFF, 13:0000
  emit_end; run;
  check(at_end(0) && only(16, 24'h12ffff) && only(16, 24'h130000) && only(28, 24'h12ffff) &&
        only(28, 24'h130000) && !seen(16, 24'h120000) && !seen(28, 24'h120000),
        "N2 guard: DBR abs, abs,X, long, (dp) carry into the next bank", "expected 12:FFFF then 13:0000 (R12)");

  // N3: 65816 native, 16-bit A, S = $FFF8: LDA $10,S reads 00:0008, 00:0009.
  clear_ram; pp = 16'h0400;
  poke(16'h0008, 8'hcd); poke(16'h0009, 8'hab);
  emit_native16;
  emit2(8'hc2, 8'h20);                             // rep #$20
  emit3(8'ha9, 8'hf8, 8'hff); emit(8'h1b);         // lda #$fff8, tcs
  emit2(8'ha3, 8'h10);                             // lda $10,s
  emit_end; run;
  check(at_end(0) && dut.reg_a[15:0] == 16'habcd && only(16, 24'h000008) && only(16, 24'h000009),
        "N3 LDA sr,S: S+sr wraps in bank 0", "expected A = $ABCD from 00:0008, 00:0009");

  // N3: S = $FFF0, STA $0F,S 16-bit: writes 00:FFFF, 00:0000.
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h20);                             // rep #$20
  emit3(8'ha9, 8'hf0, 8'hff); emit(8'h1b);         // lda #$fff0, tcs
  emit3(8'ha9, 8'h34, 8'h12);                      // lda #$1234
  emit2(8'h83, 8'h0f);                             // sta $0f,s
  emit_end; run;
  check(at_end(0) && peek(16'hffff) == 8'h34 && peek(16'h0000) == 8'h12 && only(28, 24'h00ffff) &&
        only(28, 24'h000000),
        "N3 STA sr,S 16-bit at $FFFF wraps in bank 0", "expected writes 00:FFFF = $34, 00:0000 = $12");

  // N3 guard: S = $FFF0, LDA ($0F,S),Y: pointer at 00:FFFF, 00:0000 (data DBR = 0).
  clear_ram; pp = 16'h0400;
  poke(16'hffff, 8'h40); poke(16'h0000, 8'h05); poke(16'h0542, 8'h5e);
  emit_native16;
  emit2(8'hc2, 8'h20);                             // rep #$20
  emit3(8'ha9, 8'hf0, 8'hff); emit(8'h1b);         // lda #$fff0, tcs
  emit2(8'he2, 8'h20);                             // sep #$20
  emit2(8'ha0, 8'h02);                             // ldy #2
  emit2(8'hb3, 8'h0f);                             // lda ($0f,s),y
  emit_end; run;
  check(at_end(0) && dut.reg_a[7:0] == 8'h5e && seen(8, 24'h00ffff) && seen(8, 24'h000000) && high_in(8) == 0,
        "N3 guard: (sr,S),Y pointer wraps in bank 0", "expected pointer 00:FFFF/00:0000, A = $5E");

  // N4: 65816 native, M = 1, X = 0: LDX/LDY/CPX/CPY abs and dp read 2 bytes.
  clear_ram; pp = 16'h0400;
  poke(16'h0300, 8'h34); poke(16'h0301, 8'h12); poke(16'h0020, 8'h78); poke(16'h0021, 8'h56);
  emit_native16;
  emit2(8'hc2, 8'h10);                             // rep #$10   X/Y 16-bit, A 8-bit
  emit3(8'hae, 8'h00, 8'h03);                      // ldx $0300  -> $1234
  emit2(8'ha4, 8'h20);                             // ldy $20    -> $5678
  emit3(8'hec, 8'h00, 8'h03);                      // cpx $0300  Z = 1, C = 1
  emit(8'h08);                                     // php -> $01FF
  emit2(8'hc4, 8'h20);                             // cpy $20    Z = 1, C = 1
  emit(8'h08);                                     // php -> $01FE
  emit_end; run;
  check(at_end(0) && dut.reg_x[15:0] == 16'h1234 && dut.reg_y[15:0] == 16'h5678 &&
        (peek(16'h01ff) & 8'h83) == 8'h03 && (peek(16'h01fe) & 8'h83) == 8'h03,
        "N4 LDX/LDY/CPX/CPY abs, dp sized by X (M=1, X=0)", "expected X = $1234, Y = $5678, CPX/CPY Z=1 C=1");

  // N4: M = 1, X = 0: LDX dp,Y / LDY abs,X / LDX abs,Y / LDY dp,X read 2 bytes.
  clear_ram; pp = 16'h0400;
  poke(16'h0032, 8'h22); poke(16'h0033, 8'h11);
  poke(16'h0304, 8'h44); poke(16'h0305, 8'h33);
  poke(16'h0302, 8'h66); poke(16'h0303, 8'h55);
  poke(16'h0034, 8'h88); poke(16'h0035, 8'h77);
  emit_native16;
  emit2(8'hc2, 8'h10);                             // rep #$10
  emit3(8'ha2, 8'h04, 8'h00); emit3(8'ha0, 8'h02, 8'h00);  // ldx #4, ldy #2
  emit2(8'hb6, 8'h30);                             // ldx $30,y    -> $1122
  emit3(8'h8e, 8'h10, 8'h03);                      // stx $0310
  emit3(8'ha2, 8'h04, 8'h00);                      // ldx #4
  emit3(8'hbc, 8'h00, 8'h03);                      // ldy $0300,x  -> $3344
  emit3(8'h8c, 8'h12, 8'h03);                      // sty $0312
  emit3(8'ha0, 8'h02, 8'h00);                      // ldy #2
  emit3(8'hbe, 8'h00, 8'h03);                      // ldx $0300,y  -> $5566
  emit3(8'h8e, 8'h14, 8'h03);                      // stx $0314
  emit3(8'ha2, 8'h04, 8'h00);                      // ldx #4
  emit2(8'hb4, 8'h30);                             // ldy $30,x    -> $7788
  emit3(8'h8c, 8'h16, 8'h03);                      // sty $0316
  emit_end; run;
  check(at_end(0) && peek(16'h0310) == 8'h22 && peek(16'h0311) == 8'h11 && peek(16'h0312) == 8'h44 &&
        peek(16'h0313) == 8'h33 && peek(16'h0314) == 8'h66 && peek(16'h0315) == 8'h55 &&
        peek(16'h0316) == 8'h88 && peek(16'h0317) == 8'h77,
        "N4 LDX d,Y LDY a,X LDX a,Y LDY d,X sized by X (M=1, X=0)", "expected $1122, $3344, $5566, $7788");

  // N4: 65816 native, M = 0, X = 1: the same opcodes read 1 byte.
  clear_ram; pp = 16'h0400;
  poke(16'h0300, 8'h34); poke(16'h0301, 8'h12); poke(16'h0020, 8'h56); poke(16'h0021, 8'h78);
  poke(16'h0356, 8'h9a); poke(16'h0357, 8'hee);    // ldx $0300,y  Y = $56
  poke(16'h039a, 8'h5a); poke(16'h039b, 8'hee);    // ldy $0300,x  X = $9A
  poke(16'h007a, 8'h3c); poke(16'h007b, 8'hee);    // ldx $20,y    Y = $5A
  poke(16'h005c, 8'h3d); poke(16'h005d, 8'hee);    // ldy $20,x    X = $3C
  emit_native16;
  emit2(8'hc2, 8'h20);                             // rep #$20   A 16-bit, X/Y 8-bit
  emit3(8'hae, 8'h00, 8'h03);                      // ldx $0300  -> $34
  emit2(8'ha4, 8'h20);                             // ldy $20    -> $56
  emit3(8'hec, 8'h00, 8'h03);                      // cpx $0300  Z = 1, C = 1
  emit(8'h08);                                     // php -> $01FF
  emit2(8'hc4, 8'h20);                             // cpy $20    Z = 1, C = 1
  emit(8'h08);                                     // php -> $01FE
  emit3(8'hbe, 8'h00, 8'h03);                      // ldx $0300,y -> $9A
  emit3(8'hbc, 8'h00, 8'h03);                      // ldy $0300,x -> $5A
  emit2(8'hb6, 8'h20);                             // ldx $20,y   -> $3C
  emit2(8'hb4, 8'h20);                             // ldy $20,x   -> $3D
  emit_end; run;
  check(at_end(0) && dut.reg_x == 32'h0000003c && dut.reg_y == 32'h0000003d &&
        (peek(16'h01ff) & 8'h83) == 8'h03 && (peek(16'h01fe) & 8'h83) == 8'h03 &&
        !seen(16, 24'h000301) && !seen(16, 24'h000021) && !seen(16, 24'h000357) && !seen(16, 24'h00039b) &&
        !seen(16, 24'h00007b) && !seen(16, 24'h00005d),
        "N4 LDX/LDY/CPX/CPY memory sized by X (M=0, X=1)", "expected 1-byte reads, X = $3C, Y = $3D, CPX/CPY Z=1 C=1");

  // N5: 65816 native, 16-bit A: LDA #imm16 at 05:FFFE: operand 05:FFFF, 05:0000.
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit2(8'hc2, 8'h20);                             // rep #$20
  emit(8'h5c); emit3(8'hfe, 8'hff, 8'h05);         // jml $05fffe
  emit_end;
  poke(16'hfffe, 8'ha9); poke(16'hffff, 8'h34); poke(16'h0000, 8'h12);      // lda #$1234
  poke(16'h0001, 8'h5c); poke(16'h0002, end_pc[7:0]); poke(16'h0003, end_pc[15:8]); poke(16'h0004, 8'h00);  // jml end
  run;
  check(at_end(0) && dut.reg_a[15:0] == 16'h1234 && only(16, 24'h05ffff) && only(16, 24'h050000),
        "N5 LDA #imm16 at $05:FFFE: operand wraps in the program bank", "expected operand 05:FFFF, 05:0000");

  // N5: JMP abs at 05:FFFE: operand 05:FFFF, 05:0000 -> 05:0320.
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit(8'h5c); emit3(8'hfe, 8'hff, 8'h05);         // jml $05fffe
  emit_end;
  poke(16'hfffe, 8'h4c); poke(16'hffff, 8'h20); poke(16'h0000, 8'h03);      // jmp $0320
  poke(16'h0320, 8'h5c); poke(16'h0321, end_pc[7:0]); poke(16'h0322, end_pc[15:8]); poke(16'h0323, 8'h00);  // jml end
  run;
  check(at_end(0) && only(16, 24'h05ffff) && only(16, 24'h050000),
        "N5 JMP abs at $05:FFFE: operand wraps in the program bank", "expected operand 05:FFFF, 05:0000");

  // N5: PEA at 05:FFFE: operand 05:FFFF, 05:0000; then JSL at 05:0001.
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit(8'h5c); emit3(8'hfe, 8'hff, 8'h05);         // jml $05fffe
  emit_end;
  poke(16'hfffe, 8'hf4); poke(16'hffff, 8'hef); poke(16'h0000, 8'hbe);      // pea $beef
  poke(16'h0001, 8'h5c); poke(16'h0002, end_pc[7:0]); poke(16'h0003, end_pc[15:8]); poke(16'h0004, 8'h00);  // jml end
  run;
  check(at_end(0) && peek(16'h01ff) == 8'hbe && peek(16'h01fe) == 8'hef && only(16, 24'h05ffff) &&
        only(16, 24'h050000),
        "N5 PEA at $05:FFFE: operand wraps in the program bank", "expected $BEEF pushed from 05:FFFF, 05:0000");

  // N5: JSL at 05:FFFE: operand 05:FFFF, 05:0000, 05:0001 (target = the end trap in bank 0).
  clear_ram; pp = 16'h0400;
  emit_native16;
  emit(8'h5c); emit3(8'hfe, 8'hff, 8'h05);         // jml $05fffe
  emit_end;
  poke(16'hfffe, 8'h22); poke(16'hffff, end_pc[7:0]); poke(16'h0000, end_pc[15:8]); poke(16'h0001, 8'h00);  // jsl end
  run;
  check(at_end(0) && only(16, 24'h05ffff) && only(16, 24'h050000) && only(16, 24'h050001) &&
        peek(16'h01ff) == 8'h05,
        "N5 JSL at $05:FFFE: operand wraps in the program bank", "expected operand 05:FFFF, 05:0000, 05:0001");

  // N5: 65832 native, 32-bit A: LDA #imm32 at 05:FFFD: operand 05:FFFE-05:0001.
  clear_ram; pp = 16'h0400;
  emit_native32;
  emit2(8'hc2, 8'h20);                             // rep #$20   A 32-bit
  emit(8'h5c); emit3(8'hfd, 8'hff, 8'h05);         // jml $05fffd
  emit_end;
  poke(16'hfffd, 8'ha9); poke(16'hfffe, 8'h11); poke(16'hffff, 8'h22); poke(16'h0000, 8'h33); poke(16'h0001, 8'h44);
  poke(16'h0002, 8'h5c); poke(16'h0003, end_pc[7:0]); poke(16'h0004, end_pc[15:8]); poke(16'h0005, 8'h00);  // jml end
  run;
  check(at_end(0) && dut.reg_a == 32'h44332211 && only(16, 24'h05fffe) && only(16, 24'h05ffff) &&
        only(16, 24'h050000) && only(16, 24'h050001),
        "N5 65832 LDA #imm32 at $05:FFFD wraps in the program bank", "expected A = $44332211 from 05:FFFE-05:0001");

  // ======== T46: stores do not read their destination (bus monitor) ========
  // Every store opcode (STA/STX/STY/STZ, all addressing modes) in four
  // configurations: 6502 emulation (8-bit A and X), 65816 native A16/X16,
  // 65832 native (E8 = 1) A32/X32, 65832 native A8/X32. The bus log (bl_*,
  // every memory edge with mem_bus_enable) must show no read of the target
  // bytes, exactly one write per byte, the stored value, and the byte after
  // the operand untouched. Read-modify-write opcodes (ASL/ROL/LSR/ROR/INC/DEC
  // dp, abs, dp,X, abs,X; TSB/TRB dp, abs) in the same configurations: each
  // target byte read once, then written once (all reads before the first
  // write), with the right result. Plus the other write-only accesses: pushes
  // (PHA PHX PHY PHP PHB PHD PHK PEA PEI PER JSR) never read the stack bytes
  // they write, and MVN never reads its destination.
  for (t46_cfg = 0; t46_cfg < 4; t46_cfg = t46_cfg + 1) begin
    case (t46_cfg)
      0: begin t46_wm = 1; t46_wx = 1; end
      1: begin t46_wm = 2; t46_wx = 2; end
      2: begin t46_wm = 4; t46_wx = 4; end
      default: begin t46_wm = 1; t46_wx = 4; end
    endcase
    for (t46_i = 0; t46_i < 24; t46_i = t46_i + 1) begin
      t46_op = t46_store_op(t46_i);
      t46_w = (t46_op == 8'h86 || t46_op == 8'h8e || t46_op == 8'h96 ||
               t46_op == 8'h84 || t46_op == 8'h8c || t46_op == 8'h94) ? t46_wx : t46_wm;
      t46_store_prog(t46_op);
      run;
      t46_expect = (t46_op == 8'h86 || t46_op == 8'h8e || t46_op == 8'h96) ? T46_PX :
                   (t46_op == 8'h84 || t46_op == 8'h8c || t46_op == 8'h94) ? T46_PY :
                   (t46_op == 8'h64 || t46_op == 8'h74 || t46_op == 8'h9c || t46_op == 8'h9e) ? 32'h0 : T46_PA;
      t46_ok = at_end(0) && bl_reads_in(t46_t, t46_w) == 0 && bl_writes_in(t46_t, t46_w) == t46_w &&
               bl_writes_total(0) == t46_w && peek(t46_t + t46_w) == 8'hee;
      for (k = 0; k < t46_w; k = k + 1) if (peek(t46_t + k) != t46_expect[8*k +: 8]) t46_ok = 0;
      $sformat(t46_name, "T46 store $%02x %0s w%0d: no read of its target", t46_op, t46_cfg_name(t46_cfg), t46_w);
      $sformat(t46_det, "target %04x: %0d reads, %0d writes (%0d in all), bytes %02x %02x %02x %02x next %02x",
               t46_t, bl_reads_in(t46_t, t46_w), bl_writes_in(t46_t, t46_w), bl_writes_total(0),
               peek(t46_t), peek(t46_t + 1), peek(t46_t + 2), peek(t46_t + 3), peek(t46_t + t46_w));
      check(t46_ok, t46_name, t46_det);
    end
    for (t46_i = 0; t46_i < 28; t46_i = t46_i + 1) begin
      t46_op = t46_rmw_op(t46_i);
      t46_w = t46_wm;
      t46_rmw_prog(t46_op);
      run;
      t46_v = 0;
      for (k = 0; k < t46_w; k = k + 1) t46_v[8*k +: 8] = 8'h41;
      t46_mask = t46_w == 1 ? 32'hff : t46_w == 2 ? 32'hffff : 32'hffffffff;
      case (t46_op[7:5])
        3'b000: t46_expect = t46_op[3:0] == 4'h4 || t46_op[3:0] == 4'hc ?
                             (t46_op[4] ? (t46_v & ~T46_PA) : (t46_v | T46_PA)) : (t46_v << 1);  // TRB/TSB, ASL
        3'b001: t46_expect = t46_v << 1;                       // ROL, C = 0
        3'b010, 3'b011: t46_expect = t46_v >> 1;               // LSR, ROR (C = 0)
        3'b110: t46_expect = t46_v - 1;                        // DEC
        default: t46_expect = t46_v + 1;                       // INC
      endcase
      t46_expect = t46_expect & t46_mask;
      t46_ok = at_end(0) && bl_reads_in(t46_t, t46_w) == t46_w && bl_writes_in(t46_t, t46_w) == t46_w &&
               bl_order_ok(t46_t, t46_w) && bl_writes_down(t46_t, t46_w) && peek(t46_t + t46_w) == 8'hee;
      for (k = 0; k < t46_w; k = k + 1) if (peek(t46_t + k) != t46_expect[8*k +: 8]) t46_ok = 0;
      $sformat(t46_name, "T46 RMW $%02x %0s w%0d: reads, then writes the high byte first", t46_op, t46_cfg_name(t46_cfg), t46_w);
      $sformat(t46_det, "target %04x: %0d reads, %0d writes, order %0d down %0d, bytes %02x %02x %02x %02x next %02x (want %08x)",
               t46_t, bl_reads_in(t46_t, t46_w), bl_writes_in(t46_t, t46_w), bl_order_ok(t46_t, t46_w), bl_writes_down(t46_t, t46_w),
               peek(t46_t), peek(t46_t + 1), peek(t46_t + 2), peek(t46_t + 3), peek(t46_t + t46_w), t46_expect);
      check(t46_ok, t46_name, t46_det);
    end
    // pushes: the stack bytes written are never read
    t46_push_prog;
    run;
    t46_n = t46_wm + 2 * t46_wx + 1 + 1 + 2 + 1 + 2 + 2 + 2 + 2;   // PHA PHX PHY PHP PHB PHD PHK PEA PEI PER JSR
    t46_ok = at_end(0) && bl_reads_in(16'h01ff - t46_n + 1, t46_n) == 0 && bl_writes_in(16'h01ff - t46_n + 1, t46_n) == t46_n &&
             bl_writes_total(0) == t46_n && dut.sp == 16'h01ff - t46_n;
    $sformat(t46_name, "T46 pushes %0s: no read of the stack bytes written", t46_cfg_name(t46_cfg));
    $sformat(t46_det, "%0d bytes: %0d reads, %0d writes (%0d in all), S=%04x", t46_n,
             bl_reads_in(16'h01ff - t46_n + 1, t46_n), bl_writes_in(16'h01ff - t46_n + 1, t46_n), bl_writes_total(0), dut.sp);
    check(t46_ok, t46_name, t46_det);
    // MVN: the destination is written, never read
    t46_mvn_prog;
    run;
    t46_ok = at_end(0) && bl_reads_in(16'h0080, 6) == 0 && bl_writes_in(16'h0080, 6) == 5 && bl_reads_in(16'h0060, 5) == 5 &&
             peek(16'h0080) == 8'h10 && peek(16'h0084) == 8'h14 && peek(16'h0085) == 8'hee;
    $sformat(t46_name, "T46 MVN %0s: no read of the destination", t46_cfg_name(t46_cfg));
    $sformat(t46_det, "dest reads %0d writes %0d, source reads %0d, bytes %02x..%02x next %02x",
             bl_reads_in(16'h0080, 6), bl_writes_in(16'h0080, 6), bl_reads_in(16'h0060, 5), peek(16'h0080), peek(16'h0084), peek(16'h0085));
    check(t46_ok, t46_name, t46_det);
  end

  if (errors == 0) $display("tb_opcodes: ALL TESTS PASSED (%0d tests)", tests);
  else             $display("tb_opcodes: FAILED %0d of %0d tests", errors, tests);
  $finish;
end

endmodule
