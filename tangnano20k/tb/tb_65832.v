// tb_65832: self-checking test suite for the W65C832 32-bit native modes
// (ticket T42, phase 1). The rules it checks are written down in
// docs/w65c832-rules.md; the rule numbers R1-R25 in the comments refer to it.
//
// Method: one instruction per test, compared against a reference model of the
// 65832 written in this file from the spec (not from the RTL).
//   1. A start state is chosen (A, X, Y, S, D, DBR, PBR, PC, P, E8, E16) and
//      the opcode plus four operand bytes are poked at PBR:PC.
//   2. The model executes the instruction on that state and memory and
//      records every byte it writes (then the memory is put back).
//   3. The CPU is given the same state (hierarchical writes at an opcode
//      fetch), runs the instruction, and is stopped at the next opcode fetch.
//      Registers, P, E8/E16, the next PBR:PC (this checks the instruction
//      length, e.g. 5-byte LDA #imm32) and every memory write are compared.
// Memory: every address of the 24-bit bus reads a fixed pseudo-random byte
// (bg) unless written, so an access to a wrong address reads different data
// and is caught by the result check; writes are logged and checked exactly
// (no missing and no extra writes, and the right order).
//
// Width configurations (E16 = 0, the W65C832 native modes of datasheet
// Table 1-1):
//   cfg 0  A32/X32   E8 = 1, M = 0, X = 0
//   cfg 1  A32/X8    E8 = 1, M = 0, X = 1
//   cfg 2  A8/X32    E8 = 1, M = 1, X = 0
//   cfg 3  A16/X32   E8 = 0, M = 0, X = 0
//   cfg 4  A8/X8     E8 = 1, M = 1, X = 1
//   cfg 5  A16/X8    E8 = 0, M = 0, X = 1
//   cfg 6  A8/X32    E8 = 0, M = 1, X = 0
//   cfg 7  A8/X8     E8 = 0, M = 1, X = 1
// (The 65832 has no 16-bit index in native mode: Table 1-1.) Every one of the
// 256 opcodes runs NIT random tests in every configuration, a quarter of them
// biased to the edge cases of their addressing mode (16-bit wrap in bank 0,
// carry into the next bank, stack wrap), plus the directed tests D01-D80.
//
// Checks that hit F40 (MVN/MVP with an 8-bit index crossing a page) or F42
// (65832 one-byte MVN/MVP stepping only X/Y[15:0] and testing A[15:0]) are
// tagged "[known F40]" / "[known F42]" in a failure report. Both were open when
// this bench was written and are fixed in fb10c5e; the tags name the finding
// if they come back.
//
// Output: "FAIL: ..." for every failing directed test and for the first
// failures of every (opcode, configuration) bucket, "INFO:" summaries, a
// "COV:" coverage line per opcode, then "tb_65832: ALL TESTS PASSED" or
// "tb_65832: FAILED". Plusargs: +nit=<n> random tests per opcode and
// configuration (default 32), +seed=<n>, +verbose (every failure in full).
//
// Compiled with rtl/w65c832.v, rtl/addressing_mode.v, rtl/reg_mode.v; the
// memory_bus module at the end of this file replaces rtl/memory_bus.v.
`timescale 1ns/1ps
module tb_65832;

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

integer cycle = 0;
always @(posedge clk) cycle <= cycle + 1;

// ======================================================================
// Memory: 24-bit address space. Addresses below 1 MB live in smem (which
// holds bg(a) when not written); writes at or above 1 MB go to a small
// overlay list. rl_* lists every address changed during a test (pokes and
// CPU writes) so it can be put back to bg afterwards.
// ======================================================================
localparam MEMSZ = 1 << 20;
reg [7:0] smem [0:MEMSZ-1];
integer   stamp [0:MEMSZ-1];          // test id of the last model write
reg [23:0] ox_a [0:1023];
reg [7:0]  ox_d [0:1023];
integer    ox_n = 0;
integer    rl_a [0:262143];
integer    rl_n = 0;
// CPU writes of the current test
integer    dw_a [0:262143];
reg [7:0]  dw_d [0:262143];
integer    dw_n = 0;
reg        dw_log = 0;
// model writes of the current test: address, old value, expected final value
integer    mw_a [0:262143];
reg [7:0]  mw_old [0:262143];
reg [7:0]  mw_exp [0:262143];
integer    mw_n = 0;
integer    test_id = 0;

function [7:0] bg(input [23:0] a);
  reg [31:0] h;
  begin
    h = { 8'h00, a } * 32'h9E3779B1;
    h = h ^ (h >> 15);
    h = h * 32'h85EBCA6B;
    bg = h[31:24] ^ h[12:5];
  end
endfunction

function automatic [7:0] rd(input [23:0] a);
  integer i;
  reg f;
  begin
    if (a < MEMSZ) rd = smem[a[19:0]];
    else begin
      rd = bg(a); f = 0;
      for (i = ox_n - 1; i >= 0 && !f; i = i - 1)
        if (ox_a[i] == a) begin rd = ox_d[i]; f = 1; end
    end
  end
endfunction

task automatic setb(input [23:0] a, input [7:0] d);
  integer i;
  reg f;
  begin
    if (a < MEMSZ) smem[a[19:0]] = d;
    else begin
      f = 0;
      for (i = 0; i < ox_n; i = i + 1) if (ox_a[i] == a) begin ox_d[i] = d; f = 1; end
      if (!f) begin
        if (ox_n >= 1024) begin $display("FAIL: tb_65832 overlay full"); $finish; end
        ox_a[ox_n] = a; ox_d[ox_n] = d; ox_n = ox_n + 1;
      end
    end
  end
endtask

task poke(input [23:0] a, input [7:0] d);
  begin setb(a, d); rl_a[rl_n] = a; rl_n = rl_n + 1; end
endtask

// Called by memory_bus (below) for every CPU write.
task bus_write(input [23:0] a, input [7:0] d);
  begin
    setb(a, d);
    if (rl_n < 262144) begin rl_a[rl_n] = a; rl_n = rl_n + 1; end
    if (dw_log && dw_n < 262144) begin dw_a[dw_n] = a; dw_d[dw_n] = d; dw_n = dw_n + 1; end
  end
endtask

task restore_mem;
  integer i;
  begin
    for (i = 0; i < rl_n; i = i + 1)
      if (rl_a[i] < MEMSZ) smem[rl_a[i]] = bg(rl_a[i][23:0]);
    rl_n = 0; ox_n = 0;
  end
endtask

// ======================================================================
// Random numbers
// ======================================================================
integer seed = 32'h6583_2042;
function [31:0] urand(input dummy);
  urand = $random(seed);
endfunction
// 32-bit value biased to the edges
function [31:0] rnd32(input dummy);
  reg [31:0] r;
  begin
    r = urand(0);
    case (urand(0) % 16)
      0: rnd32 = 32'h00000000;
      1: rnd32 = 32'hFFFFFFFF;
      2: rnd32 = 32'h80000000;
      3: rnd32 = 32'h7FFFFFFF;
      4: rnd32 = 32'h0000FFFF;
      5: rnd32 = 32'h00010000;
      6: rnd32 = 32'h00FFFFFF;
      7: rnd32 = 32'h01000000;
      8: rnd32 = 32'h00000001;
      9: rnd32 = { 24'h0, r[7:0] };
      10: rnd32 = { 16'h0, r[15:0] };
      default: rnd32 = r;
    endcase
  end
endfunction
function [15:0] rnd16(input dummy);
  reg [31:0] r;
  begin
    r = urand(0);
    case (urand(0) % 8)
      0: rnd16 = 16'h0000;
      1: rnd16 = 16'hFFFF;
      2: rnd16 = 16'h8000;
      3: rnd16 = { 8'h00, r[7:0] };
      default: rnd16 = r[15:0];
    endcase
  end
endfunction

// ======================================================================
// Opcode map (W65C832 datasheet Table 6-3, the 65816 map): mnemonic and
// addressing mode of every opcode, and names for the report.
// ======================================================================
// mnemonics
localparam MN_ADC = 0, MN_AND = 1, MN_ASL = 2, MN_BCC = 3, MN_BCS = 4, MN_BEQ = 5, MN_BIT = 6, MN_BMI = 7, MN_BNE = 8, MN_BPL = 9, MN_BRA = 10, MN_BRK = 11, MN_BRL = 12, MN_BVC = 13, MN_BVS = 14, MN_CLC = 15, MN_CLD = 16, MN_CLI = 17, MN_CLV = 18, MN_CMP = 19, MN_COP = 20, MN_CPX = 21, MN_CPY = 22, MN_DEC = 23, MN_DEX = 24, MN_DEY = 25, MN_EOR = 26, MN_INC = 27, MN_INX = 28, MN_INY = 29, MN_JML = 30, MN_JMP = 31, MN_JSL = 32, MN_JSR = 33, MN_LDA = 34, MN_LDX = 35, MN_LDY = 36, MN_LSR = 37, MN_MVN = 38, MN_MVP = 39, MN_NOP = 40, MN_ORA = 41, MN_PEA = 42, MN_PEI = 43, MN_PER = 44, MN_PHA = 45, MN_PHB = 46, MN_PHD = 47, MN_PHK = 48, MN_PHP = 49, MN_PHX = 50, MN_PHY = 51, MN_PLA = 52, MN_PLB = 53, MN_PLD = 54, MN_PLP = 55, MN_PLX = 56, MN_PLY = 57, MN_REP = 58, MN_ROL = 59, MN_ROR = 60, MN_RTI = 61, MN_RTL = 62, MN_RTS = 63, MN_SBC = 64, MN_SEC = 65, MN_SED = 66, MN_SEI = 67, MN_SEP = 68, MN_STA = 69, MN_STP = 70, MN_STX = 71, MN_STY = 72, MN_STZ = 73, MN_TAX = 74, MN_TAY = 75, MN_TCD = 76, MN_TCS = 77, MN_TDC = 78, MN_TRB = 79, MN_TSB = 80, MN_TSC = 81, MN_TSX = 82, MN_TXA = 83, MN_TXS = 84, MN_TXY = 85, MN_TYA = 86, MN_TYX = 87, MN_WAI = 88, MN_WDM = 89, MN_XBA = 90, MN_XCE = 91;
// addressing modes
localparam AM_IMP = 0, AM_ACC = 1, AM_IMMM = 2, AM_IMMX = 3, AM_IMM8 = 4, AM_IMM16 = 5, AM_STK = 6, AM_DP = 7, AM_DPX = 8, AM_DPY = 9, AM_DPI = 10, AM_DPIX = 11, AM_DPIY = 12, AM_DPIL = 13, AM_DPILY = 14, AM_ABS = 15, AM_ABSX = 16, AM_ABSY = 17, AM_ABL = 18, AM_ABLX = 19, AM_SR = 20, AM_SRIY = 21, AM_REL = 22, AM_RELL = 23, AM_ABSI = 24, AM_ABSXI = 25, AM_ABSIL = 26, AM_BLK = 27, AM_DPPTR = 28;
task decode(input [7:0] op, output integer mn, output integer am);
  case (op)
    8'h00: begin mn = MN_BRK; am = AM_STK; end
    8'h01: begin mn = MN_ORA; am = AM_DPIX; end
    8'h02: begin mn = MN_COP; am = AM_STK; end
    8'h03: begin mn = MN_ORA; am = AM_SR; end
    8'h04: begin mn = MN_TSB; am = AM_DP; end
    8'h05: begin mn = MN_ORA; am = AM_DP; end
    8'h06: begin mn = MN_ASL; am = AM_DP; end
    8'h07: begin mn = MN_ORA; am = AM_DPIL; end
    8'h08: begin mn = MN_PHP; am = AM_STK; end
    8'h09: begin mn = MN_ORA; am = AM_IMMM; end
    8'h0A: begin mn = MN_ASL; am = AM_ACC; end
    8'h0B: begin mn = MN_PHD; am = AM_STK; end
    8'h0C: begin mn = MN_TSB; am = AM_ABS; end
    8'h0D: begin mn = MN_ORA; am = AM_ABS; end
    8'h0E: begin mn = MN_ASL; am = AM_ABS; end
    8'h0F: begin mn = MN_ORA; am = AM_ABL; end
    8'h10: begin mn = MN_BPL; am = AM_REL; end
    8'h11: begin mn = MN_ORA; am = AM_DPIY; end
    8'h12: begin mn = MN_ORA; am = AM_DPI; end
    8'h13: begin mn = MN_ORA; am = AM_SRIY; end
    8'h14: begin mn = MN_TRB; am = AM_DP; end
    8'h15: begin mn = MN_ORA; am = AM_DPX; end
    8'h16: begin mn = MN_ASL; am = AM_DPX; end
    8'h17: begin mn = MN_ORA; am = AM_DPILY; end
    8'h18: begin mn = MN_CLC; am = AM_IMP; end
    8'h19: begin mn = MN_ORA; am = AM_ABSY; end
    8'h1A: begin mn = MN_INC; am = AM_ACC; end
    8'h1B: begin mn = MN_TCS; am = AM_IMP; end
    8'h1C: begin mn = MN_TRB; am = AM_ABS; end
    8'h1D: begin mn = MN_ORA; am = AM_ABSX; end
    8'h1E: begin mn = MN_ASL; am = AM_ABSX; end
    8'h1F: begin mn = MN_ORA; am = AM_ABLX; end
    8'h20: begin mn = MN_JSR; am = AM_ABS; end
    8'h21: begin mn = MN_AND; am = AM_DPIX; end
    8'h22: begin mn = MN_JSL; am = AM_ABL; end
    8'h23: begin mn = MN_AND; am = AM_SR; end
    8'h24: begin mn = MN_BIT; am = AM_DP; end
    8'h25: begin mn = MN_AND; am = AM_DP; end
    8'h26: begin mn = MN_ROL; am = AM_DP; end
    8'h27: begin mn = MN_AND; am = AM_DPIL; end
    8'h28: begin mn = MN_PLP; am = AM_STK; end
    8'h29: begin mn = MN_AND; am = AM_IMMM; end
    8'h2A: begin mn = MN_ROL; am = AM_ACC; end
    8'h2B: begin mn = MN_PLD; am = AM_STK; end
    8'h2C: begin mn = MN_BIT; am = AM_ABS; end
    8'h2D: begin mn = MN_AND; am = AM_ABS; end
    8'h2E: begin mn = MN_ROL; am = AM_ABS; end
    8'h2F: begin mn = MN_AND; am = AM_ABL; end
    8'h30: begin mn = MN_BMI; am = AM_REL; end
    8'h31: begin mn = MN_AND; am = AM_DPIY; end
    8'h32: begin mn = MN_AND; am = AM_DPI; end
    8'h33: begin mn = MN_AND; am = AM_SRIY; end
    8'h34: begin mn = MN_BIT; am = AM_DPX; end
    8'h35: begin mn = MN_AND; am = AM_DPX; end
    8'h36: begin mn = MN_ROL; am = AM_DPX; end
    8'h37: begin mn = MN_AND; am = AM_DPILY; end
    8'h38: begin mn = MN_SEC; am = AM_IMP; end
    8'h39: begin mn = MN_AND; am = AM_ABSY; end
    8'h3A: begin mn = MN_DEC; am = AM_ACC; end
    8'h3B: begin mn = MN_TSC; am = AM_IMP; end
    8'h3C: begin mn = MN_BIT; am = AM_ABSX; end
    8'h3D: begin mn = MN_AND; am = AM_ABSX; end
    8'h3E: begin mn = MN_ROL; am = AM_ABSX; end
    8'h3F: begin mn = MN_AND; am = AM_ABLX; end
    8'h40: begin mn = MN_RTI; am = AM_STK; end
    8'h41: begin mn = MN_EOR; am = AM_DPIX; end
    8'h42: begin mn = MN_WDM; am = AM_IMM8; end
    8'h43: begin mn = MN_EOR; am = AM_SR; end
    8'h44: begin mn = MN_MVP; am = AM_BLK; end
    8'h45: begin mn = MN_EOR; am = AM_DP; end
    8'h46: begin mn = MN_LSR; am = AM_DP; end
    8'h47: begin mn = MN_EOR; am = AM_DPIL; end
    8'h48: begin mn = MN_PHA; am = AM_STK; end
    8'h49: begin mn = MN_EOR; am = AM_IMMM; end
    8'h4A: begin mn = MN_LSR; am = AM_ACC; end
    8'h4B: begin mn = MN_PHK; am = AM_STK; end
    8'h4C: begin mn = MN_JMP; am = AM_ABS; end
    8'h4D: begin mn = MN_EOR; am = AM_ABS; end
    8'h4E: begin mn = MN_LSR; am = AM_ABS; end
    8'h4F: begin mn = MN_EOR; am = AM_ABL; end
    8'h50: begin mn = MN_BVC; am = AM_REL; end
    8'h51: begin mn = MN_EOR; am = AM_DPIY; end
    8'h52: begin mn = MN_EOR; am = AM_DPI; end
    8'h53: begin mn = MN_EOR; am = AM_SRIY; end
    8'h54: begin mn = MN_MVN; am = AM_BLK; end
    8'h55: begin mn = MN_EOR; am = AM_DPX; end
    8'h56: begin mn = MN_LSR; am = AM_DPX; end
    8'h57: begin mn = MN_EOR; am = AM_DPILY; end
    8'h58: begin mn = MN_CLI; am = AM_IMP; end
    8'h59: begin mn = MN_EOR; am = AM_ABSY; end
    8'h5A: begin mn = MN_PHY; am = AM_STK; end
    8'h5B: begin mn = MN_TCD; am = AM_IMP; end
    8'h5C: begin mn = MN_JML; am = AM_ABL; end
    8'h5D: begin mn = MN_EOR; am = AM_ABSX; end
    8'h5E: begin mn = MN_LSR; am = AM_ABSX; end
    8'h5F: begin mn = MN_EOR; am = AM_ABLX; end
    8'h60: begin mn = MN_RTS; am = AM_STK; end
    8'h61: begin mn = MN_ADC; am = AM_DPIX; end
    8'h62: begin mn = MN_PER; am = AM_RELL; end
    8'h63: begin mn = MN_ADC; am = AM_SR; end
    8'h64: begin mn = MN_STZ; am = AM_DP; end
    8'h65: begin mn = MN_ADC; am = AM_DP; end
    8'h66: begin mn = MN_ROR; am = AM_DP; end
    8'h67: begin mn = MN_ADC; am = AM_DPIL; end
    8'h68: begin mn = MN_PLA; am = AM_STK; end
    8'h69: begin mn = MN_ADC; am = AM_IMMM; end
    8'h6A: begin mn = MN_ROR; am = AM_ACC; end
    8'h6B: begin mn = MN_RTL; am = AM_STK; end
    8'h6C: begin mn = MN_JMP; am = AM_ABSI; end
    8'h6D: begin mn = MN_ADC; am = AM_ABS; end
    8'h6E: begin mn = MN_ROR; am = AM_ABS; end
    8'h6F: begin mn = MN_ADC; am = AM_ABL; end
    8'h70: begin mn = MN_BVS; am = AM_REL; end
    8'h71: begin mn = MN_ADC; am = AM_DPIY; end
    8'h72: begin mn = MN_ADC; am = AM_DPI; end
    8'h73: begin mn = MN_ADC; am = AM_SRIY; end
    8'h74: begin mn = MN_STZ; am = AM_DPX; end
    8'h75: begin mn = MN_ADC; am = AM_DPX; end
    8'h76: begin mn = MN_ROR; am = AM_DPX; end
    8'h77: begin mn = MN_ADC; am = AM_DPILY; end
    8'h78: begin mn = MN_SEI; am = AM_IMP; end
    8'h79: begin mn = MN_ADC; am = AM_ABSY; end
    8'h7A: begin mn = MN_PLY; am = AM_STK; end
    8'h7B: begin mn = MN_TDC; am = AM_IMP; end
    8'h7C: begin mn = MN_JMP; am = AM_ABSXI; end
    8'h7D: begin mn = MN_ADC; am = AM_ABSX; end
    8'h7E: begin mn = MN_ROR; am = AM_ABSX; end
    8'h7F: begin mn = MN_ADC; am = AM_ABLX; end
    8'h80: begin mn = MN_BRA; am = AM_REL; end
    8'h81: begin mn = MN_STA; am = AM_DPIX; end
    8'h82: begin mn = MN_BRL; am = AM_RELL; end
    8'h83: begin mn = MN_STA; am = AM_SR; end
    8'h84: begin mn = MN_STY; am = AM_DP; end
    8'h85: begin mn = MN_STA; am = AM_DP; end
    8'h86: begin mn = MN_STX; am = AM_DP; end
    8'h87: begin mn = MN_STA; am = AM_DPIL; end
    8'h88: begin mn = MN_DEY; am = AM_IMP; end
    8'h89: begin mn = MN_BIT; am = AM_IMMM; end
    8'h8A: begin mn = MN_TXA; am = AM_IMP; end
    8'h8B: begin mn = MN_PHB; am = AM_STK; end
    8'h8C: begin mn = MN_STY; am = AM_ABS; end
    8'h8D: begin mn = MN_STA; am = AM_ABS; end
    8'h8E: begin mn = MN_STX; am = AM_ABS; end
    8'h8F: begin mn = MN_STA; am = AM_ABL; end
    8'h90: begin mn = MN_BCC; am = AM_REL; end
    8'h91: begin mn = MN_STA; am = AM_DPIY; end
    8'h92: begin mn = MN_STA; am = AM_DPI; end
    8'h93: begin mn = MN_STA; am = AM_SRIY; end
    8'h94: begin mn = MN_STY; am = AM_DPX; end
    8'h95: begin mn = MN_STA; am = AM_DPX; end
    8'h96: begin mn = MN_STX; am = AM_DPY; end
    8'h97: begin mn = MN_STA; am = AM_DPILY; end
    8'h98: begin mn = MN_TYA; am = AM_IMP; end
    8'h99: begin mn = MN_STA; am = AM_ABSY; end
    8'h9A: begin mn = MN_TXS; am = AM_IMP; end
    8'h9B: begin mn = MN_TXY; am = AM_IMP; end
    8'h9C: begin mn = MN_STZ; am = AM_ABS; end
    8'h9D: begin mn = MN_STA; am = AM_ABSX; end
    8'h9E: begin mn = MN_STZ; am = AM_ABSX; end
    8'h9F: begin mn = MN_STA; am = AM_ABLX; end
    8'hA0: begin mn = MN_LDY; am = AM_IMMX; end
    8'hA1: begin mn = MN_LDA; am = AM_DPIX; end
    8'hA2: begin mn = MN_LDX; am = AM_IMMX; end
    8'hA3: begin mn = MN_LDA; am = AM_SR; end
    8'hA4: begin mn = MN_LDY; am = AM_DP; end
    8'hA5: begin mn = MN_LDA; am = AM_DP; end
    8'hA6: begin mn = MN_LDX; am = AM_DP; end
    8'hA7: begin mn = MN_LDA; am = AM_DPIL; end
    8'hA8: begin mn = MN_TAY; am = AM_IMP; end
    8'hA9: begin mn = MN_LDA; am = AM_IMMM; end
    8'hAA: begin mn = MN_TAX; am = AM_IMP; end
    8'hAB: begin mn = MN_PLB; am = AM_STK; end
    8'hAC: begin mn = MN_LDY; am = AM_ABS; end
    8'hAD: begin mn = MN_LDA; am = AM_ABS; end
    8'hAE: begin mn = MN_LDX; am = AM_ABS; end
    8'hAF: begin mn = MN_LDA; am = AM_ABL; end
    8'hB0: begin mn = MN_BCS; am = AM_REL; end
    8'hB1: begin mn = MN_LDA; am = AM_DPIY; end
    8'hB2: begin mn = MN_LDA; am = AM_DPI; end
    8'hB3: begin mn = MN_LDA; am = AM_SRIY; end
    8'hB4: begin mn = MN_LDY; am = AM_DPX; end
    8'hB5: begin mn = MN_LDA; am = AM_DPX; end
    8'hB6: begin mn = MN_LDX; am = AM_DPY; end
    8'hB7: begin mn = MN_LDA; am = AM_DPILY; end
    8'hB8: begin mn = MN_CLV; am = AM_IMP; end
    8'hB9: begin mn = MN_LDA; am = AM_ABSY; end
    8'hBA: begin mn = MN_TSX; am = AM_IMP; end
    8'hBB: begin mn = MN_TYX; am = AM_IMP; end
    8'hBC: begin mn = MN_LDY; am = AM_ABSX; end
    8'hBD: begin mn = MN_LDA; am = AM_ABSX; end
    8'hBE: begin mn = MN_LDX; am = AM_ABSY; end
    8'hBF: begin mn = MN_LDA; am = AM_ABLX; end
    8'hC0: begin mn = MN_CPY; am = AM_IMMX; end
    8'hC1: begin mn = MN_CMP; am = AM_DPIX; end
    8'hC2: begin mn = MN_REP; am = AM_IMM8; end
    8'hC3: begin mn = MN_CMP; am = AM_SR; end
    8'hC4: begin mn = MN_CPY; am = AM_DP; end
    8'hC5: begin mn = MN_CMP; am = AM_DP; end
    8'hC6: begin mn = MN_DEC; am = AM_DP; end
    8'hC7: begin mn = MN_CMP; am = AM_DPIL; end
    8'hC8: begin mn = MN_INY; am = AM_IMP; end
    8'hC9: begin mn = MN_CMP; am = AM_IMMM; end
    8'hCA: begin mn = MN_DEX; am = AM_IMP; end
    8'hCB: begin mn = MN_WAI; am = AM_IMP; end
    8'hCC: begin mn = MN_CPY; am = AM_ABS; end
    8'hCD: begin mn = MN_CMP; am = AM_ABS; end
    8'hCE: begin mn = MN_DEC; am = AM_ABS; end
    8'hCF: begin mn = MN_CMP; am = AM_ABL; end
    8'hD0: begin mn = MN_BNE; am = AM_REL; end
    8'hD1: begin mn = MN_CMP; am = AM_DPIY; end
    8'hD2: begin mn = MN_CMP; am = AM_DPI; end
    8'hD3: begin mn = MN_CMP; am = AM_SRIY; end
    8'hD4: begin mn = MN_PEI; am = AM_DPPTR; end
    8'hD5: begin mn = MN_CMP; am = AM_DPX; end
    8'hD6: begin mn = MN_DEC; am = AM_DPX; end
    8'hD7: begin mn = MN_CMP; am = AM_DPILY; end
    8'hD8: begin mn = MN_CLD; am = AM_IMP; end
    8'hD9: begin mn = MN_CMP; am = AM_ABSY; end
    8'hDA: begin mn = MN_PHX; am = AM_STK; end
    8'hDB: begin mn = MN_STP; am = AM_IMP; end
    8'hDC: begin mn = MN_JML; am = AM_ABSIL; end
    8'hDD: begin mn = MN_CMP; am = AM_ABSX; end
    8'hDE: begin mn = MN_DEC; am = AM_ABSX; end
    8'hDF: begin mn = MN_CMP; am = AM_ABLX; end
    8'hE0: begin mn = MN_CPX; am = AM_IMMX; end
    8'hE1: begin mn = MN_SBC; am = AM_DPIX; end
    8'hE2: begin mn = MN_SEP; am = AM_IMM8; end
    8'hE3: begin mn = MN_SBC; am = AM_SR; end
    8'hE4: begin mn = MN_CPX; am = AM_DP; end
    8'hE5: begin mn = MN_SBC; am = AM_DP; end
    8'hE6: begin mn = MN_INC; am = AM_DP; end
    8'hE7: begin mn = MN_SBC; am = AM_DPIL; end
    8'hE8: begin mn = MN_INX; am = AM_IMP; end
    8'hE9: begin mn = MN_SBC; am = AM_IMMM; end
    8'hEA: begin mn = MN_NOP; am = AM_IMP; end
    8'hEB: begin mn = MN_XBA; am = AM_IMP; end
    8'hEC: begin mn = MN_CPX; am = AM_ABS; end
    8'hED: begin mn = MN_SBC; am = AM_ABS; end
    8'hEE: begin mn = MN_INC; am = AM_ABS; end
    8'hEF: begin mn = MN_SBC; am = AM_ABL; end
    8'hF0: begin mn = MN_BEQ; am = AM_REL; end
    8'hF1: begin mn = MN_SBC; am = AM_DPIY; end
    8'hF2: begin mn = MN_SBC; am = AM_DPI; end
    8'hF3: begin mn = MN_SBC; am = AM_SRIY; end
    8'hF4: begin mn = MN_PEA; am = AM_IMM16; end
    8'hF5: begin mn = MN_SBC; am = AM_DPX; end
    8'hF6: begin mn = MN_INC; am = AM_DPX; end
    8'hF7: begin mn = MN_SBC; am = AM_DPILY; end
    8'hF8: begin mn = MN_SED; am = AM_IMP; end
    8'hF9: begin mn = MN_SBC; am = AM_ABSY; end
    8'hFA: begin mn = MN_PLX; am = AM_STK; end
    8'hFB: begin mn = MN_XCE; am = AM_IMP; end
    8'hFC: begin mn = MN_JSR; am = AM_ABSXI; end
    8'hFD: begin mn = MN_SBC; am = AM_ABSX; end
    8'hFE: begin mn = MN_INC; am = AM_ABSX; end
    8'hFF: begin mn = MN_SBC; am = AM_ABLX; end
  endcase
endtask
function [8*12-1:0] opname(input [7:0] op);
  case (op)
    8'h00: opname = "BRK s";
    8'h01: opname = "ORA (d,x)";
    8'h02: opname = "COP s";
    8'h03: opname = "ORA d,s";
    8'h04: opname = "TSB d";
    8'h05: opname = "ORA d";
    8'h06: opname = "ASL d";
    8'h07: opname = "ORA [d]";
    8'h08: opname = "PHP s";
    8'h09: opname = "ORA #(M)";
    8'h0A: opname = "ASL A";
    8'h0B: opname = "PHD s";
    8'h0C: opname = "TSB a";
    8'h0D: opname = "ORA a";
    8'h0E: opname = "ASL a";
    8'h0F: opname = "ORA al";
    8'h10: opname = "BPL r";
    8'h11: opname = "ORA (d),y";
    8'h12: opname = "ORA (d)";
    8'h13: opname = "ORA (d,s),y";
    8'h14: opname = "TRB d";
    8'h15: opname = "ORA d,x";
    8'h16: opname = "ASL d,x";
    8'h17: opname = "ORA [d],y";
    8'h18: opname = "CLC i";
    8'h19: opname = "ORA a,y";
    8'h1A: opname = "INC A";
    8'h1B: opname = "TCS i";
    8'h1C: opname = "TRB a";
    8'h1D: opname = "ORA a,x";
    8'h1E: opname = "ASL a,x";
    8'h1F: opname = "ORA al,x";
    8'h20: opname = "JSR a";
    8'h21: opname = "AND (d,x)";
    8'h22: opname = "JSL al";
    8'h23: opname = "AND d,s";
    8'h24: opname = "BIT d";
    8'h25: opname = "AND d";
    8'h26: opname = "ROL d";
    8'h27: opname = "AND [d]";
    8'h28: opname = "PLP s";
    8'h29: opname = "AND #(M)";
    8'h2A: opname = "ROL A";
    8'h2B: opname = "PLD s";
    8'h2C: opname = "BIT a";
    8'h2D: opname = "AND a";
    8'h2E: opname = "ROL a";
    8'h2F: opname = "AND al";
    8'h30: opname = "BMI r";
    8'h31: opname = "AND (d),y";
    8'h32: opname = "AND (d)";
    8'h33: opname = "AND (d,s),y";
    8'h34: opname = "BIT d,x";
    8'h35: opname = "AND d,x";
    8'h36: opname = "ROL d,x";
    8'h37: opname = "AND [d],y";
    8'h38: opname = "SEC i";
    8'h39: opname = "AND a,y";
    8'h3A: opname = "DEC A";
    8'h3B: opname = "TSC i";
    8'h3C: opname = "BIT a,x";
    8'h3D: opname = "AND a,x";
    8'h3E: opname = "ROL a,x";
    8'h3F: opname = "AND al,x";
    8'h40: opname = "RTI s";
    8'h41: opname = "EOR (d,x)";
    8'h42: opname = "WDM #8";
    8'h43: opname = "EOR d,s";
    8'h44: opname = "MVP xyc";
    8'h45: opname = "EOR d";
    8'h46: opname = "LSR d";
    8'h47: opname = "EOR [d]";
    8'h48: opname = "PHA s";
    8'h49: opname = "EOR #(M)";
    8'h4A: opname = "LSR A";
    8'h4B: opname = "PHK s";
    8'h4C: opname = "JMP a";
    8'h4D: opname = "EOR a";
    8'h4E: opname = "LSR a";
    8'h4F: opname = "EOR al";
    8'h50: opname = "BVC r";
    8'h51: opname = "EOR (d),y";
    8'h52: opname = "EOR (d)";
    8'h53: opname = "EOR (d,s),y";
    8'h54: opname = "MVN xyc";
    8'h55: opname = "EOR d,x";
    8'h56: opname = "LSR d,x";
    8'h57: opname = "EOR [d],y";
    8'h58: opname = "CLI i";
    8'h59: opname = "EOR a,y";
    8'h5A: opname = "PHY s";
    8'h5B: opname = "TCD i";
    8'h5C: opname = "JML al";
    8'h5D: opname = "EOR a,x";
    8'h5E: opname = "LSR a,x";
    8'h5F: opname = "EOR al,x";
    8'h60: opname = "RTS s";
    8'h61: opname = "ADC (d,x)";
    8'h62: opname = "PER rl";
    8'h63: opname = "ADC d,s";
    8'h64: opname = "STZ d";
    8'h65: opname = "ADC d";
    8'h66: opname = "ROR d";
    8'h67: opname = "ADC [d]";
    8'h68: opname = "PLA s";
    8'h69: opname = "ADC #(M)";
    8'h6A: opname = "ROR A";
    8'h6B: opname = "RTL s";
    8'h6C: opname = "JMP (a)";
    8'h6D: opname = "ADC a";
    8'h6E: opname = "ROR a";
    8'h6F: opname = "ADC al";
    8'h70: opname = "BVS r";
    8'h71: opname = "ADC (d),y";
    8'h72: opname = "ADC (d)";
    8'h73: opname = "ADC (d,s),y";
    8'h74: opname = "STZ d,x";
    8'h75: opname = "ADC d,x";
    8'h76: opname = "ROR d,x";
    8'h77: opname = "ADC [d],y";
    8'h78: opname = "SEI i";
    8'h79: opname = "ADC a,y";
    8'h7A: opname = "PLY s";
    8'h7B: opname = "TDC i";
    8'h7C: opname = "JMP (a,x)";
    8'h7D: opname = "ADC a,x";
    8'h7E: opname = "ROR a,x";
    8'h7F: opname = "ADC al,x";
    8'h80: opname = "BRA r";
    8'h81: opname = "STA (d,x)";
    8'h82: opname = "BRL rl";
    8'h83: opname = "STA d,s";
    8'h84: opname = "STY d";
    8'h85: opname = "STA d";
    8'h86: opname = "STX d";
    8'h87: opname = "STA [d]";
    8'h88: opname = "DEY i";
    8'h89: opname = "BIT #(M)";
    8'h8A: opname = "TXA i";
    8'h8B: opname = "PHB s";
    8'h8C: opname = "STY a";
    8'h8D: opname = "STA a";
    8'h8E: opname = "STX a";
    8'h8F: opname = "STA al";
    8'h90: opname = "BCC r";
    8'h91: opname = "STA (d),y";
    8'h92: opname = "STA (d)";
    8'h93: opname = "STA (d,s),y";
    8'h94: opname = "STY d,x";
    8'h95: opname = "STA d,x";
    8'h96: opname = "STX d,y";
    8'h97: opname = "STA [d],y";
    8'h98: opname = "TYA i";
    8'h99: opname = "STA a,y";
    8'h9A: opname = "TXS i";
    8'h9B: opname = "TXY i";
    8'h9C: opname = "STZ a";
    8'h9D: opname = "STA a,x";
    8'h9E: opname = "STZ a,x";
    8'h9F: opname = "STA al,x";
    8'hA0: opname = "LDY #(X)";
    8'hA1: opname = "LDA (d,x)";
    8'hA2: opname = "LDX #(X)";
    8'hA3: opname = "LDA d,s";
    8'hA4: opname = "LDY d";
    8'hA5: opname = "LDA d";
    8'hA6: opname = "LDX d";
    8'hA7: opname = "LDA [d]";
    8'hA8: opname = "TAY i";
    8'hA9: opname = "LDA #(M)";
    8'hAA: opname = "TAX i";
    8'hAB: opname = "PLB s";
    8'hAC: opname = "LDY a";
    8'hAD: opname = "LDA a";
    8'hAE: opname = "LDX a";
    8'hAF: opname = "LDA al";
    8'hB0: opname = "BCS r";
    8'hB1: opname = "LDA (d),y";
    8'hB2: opname = "LDA (d)";
    8'hB3: opname = "LDA (d,s),y";
    8'hB4: opname = "LDY d,x";
    8'hB5: opname = "LDA d,x";
    8'hB6: opname = "LDX d,y";
    8'hB7: opname = "LDA [d],y";
    8'hB8: opname = "CLV i";
    8'hB9: opname = "LDA a,y";
    8'hBA: opname = "TSX i";
    8'hBB: opname = "TYX i";
    8'hBC: opname = "LDY a,x";
    8'hBD: opname = "LDA a,x";
    8'hBE: opname = "LDX a,y";
    8'hBF: opname = "LDA al,x";
    8'hC0: opname = "CPY #(X)";
    8'hC1: opname = "CMP (d,x)";
    8'hC2: opname = "REP #8";
    8'hC3: opname = "CMP d,s";
    8'hC4: opname = "CPY d";
    8'hC5: opname = "CMP d";
    8'hC6: opname = "DEC d";
    8'hC7: opname = "CMP [d]";
    8'hC8: opname = "INY i";
    8'hC9: opname = "CMP #(M)";
    8'hCA: opname = "DEX i";
    8'hCB: opname = "WAI i";
    8'hCC: opname = "CPY a";
    8'hCD: opname = "CMP a";
    8'hCE: opname = "DEC a";
    8'hCF: opname = "CMP al";
    8'hD0: opname = "BNE r";
    8'hD1: opname = "CMP (d),y";
    8'hD2: opname = "CMP (d)";
    8'hD3: opname = "CMP (d,s),y";
    8'hD4: opname = "PEI (d)ptr";
    8'hD5: opname = "CMP d,x";
    8'hD6: opname = "DEC d,x";
    8'hD7: opname = "CMP [d],y";
    8'hD8: opname = "CLD i";
    8'hD9: opname = "CMP a,y";
    8'hDA: opname = "PHX s";
    8'hDB: opname = "STP i";
    8'hDC: opname = "JML [a]";
    8'hDD: opname = "CMP a,x";
    8'hDE: opname = "DEC a,x";
    8'hDF: opname = "CMP al,x";
    8'hE0: opname = "CPX #(X)";
    8'hE1: opname = "SBC (d,x)";
    8'hE2: opname = "SEP #8";
    8'hE3: opname = "SBC d,s";
    8'hE4: opname = "CPX d";
    8'hE5: opname = "SBC d";
    8'hE6: opname = "INC d";
    8'hE7: opname = "SBC [d]";
    8'hE8: opname = "INX i";
    8'hE9: opname = "SBC #(M)";
    8'hEA: opname = "NOP i";
    8'hEB: opname = "XBA i";
    8'hEC: opname = "CPX a";
    8'hED: opname = "SBC a";
    8'hEE: opname = "INC a";
    8'hEF: opname = "SBC al";
    8'hF0: opname = "BEQ r";
    8'hF1: opname = "SBC (d),y";
    8'hF2: opname = "SBC (d)";
    8'hF3: opname = "SBC (d,s),y";
    8'hF4: opname = "PEA #16";
    8'hF5: opname = "SBC d,x";
    8'hF6: opname = "INC d,x";
    8'hF7: opname = "SBC [d],y";
    8'hF8: opname = "SED i";
    8'hF9: opname = "SBC a,y";
    8'hFA: opname = "PLX s";
    8'hFB: opname = "XCE i";
    8'hFC: opname = "JSR (a,x)";
    8'hFD: opname = "SBC a,x";
    8'hFE: opname = "INC a,x";
    8'hFF: opname = "SBC al,x";
  endcase
endfunction
function [8*8-1:0] amname(input integer am);
  case (am)
    AM_IMP: amname = "i";
    AM_ACC: amname = "A";
    AM_IMMM: amname = "#(M)";
    AM_IMMX: amname = "#(X)";
    AM_IMM8: amname = "#8";
    AM_IMM16: amname = "#16";
    AM_STK: amname = "s";
    AM_DP: amname = "d";
    AM_DPX: amname = "d,x";
    AM_DPY: amname = "d,y";
    AM_DPI: amname = "(d)";
    AM_DPIX: amname = "(d,x)";
    AM_DPIY: amname = "(d),y";
    AM_DPIL: amname = "[d]";
    AM_DPILY: amname = "[d],y";
    AM_ABS: amname = "a";
    AM_ABSX: amname = "a,x";
    AM_ABSY: amname = "a,y";
    AM_ABL: amname = "al";
    AM_ABLX: amname = "al,x";
    AM_SR: amname = "d,s";
    AM_SRIY: amname = "(d,s),y";
    AM_REL: amname = "r";
    AM_RELL: amname = "rl";
    AM_ABSI: amname = "(a)";
    AM_ABSXI: amname = "(a,x)";
    AM_ABSIL: amname = "[a]";
    AM_BLK: amname = "xyc";
    AM_DPPTR: amname = "(d)ptr";
    default: amname = "?";
  endcase
endfunction

// ======================================================================
// Start state of a test (i*), reference model state (m*), CPU result (g*)
// P bits: N 7, V 6, M 5, X 4, D 3, I 2, Z 1, C 0.
// ======================================================================
reg [31:0] ia, ix, iy;  reg [15:0] is_, id, ipc;  reg [7:0] idbr, ipbr, ip;  reg ie8, ie16;
reg [31:0] ma, mx, my;  reg [15:0] ms, md, mpc;   reg [7:0] mdbr, mpbr, mp;  reg me8, me16;
reg [31:0] ga, gx, gy;  reg [15:0] gs, gd, gpc;   reg [7:0] gdbr, gpbr, gp;  reg ge8, ge16;
localparam O_NORMAL = 0, O_HALT = 1, O_TIMEOUT = 2;
integer mo, go;          // outcome: model, CPU
integer mn, am, len, mwa, mwx;
reg [7:0]  o0, o1, o2, o3;
reg [15:0] pc0;
reg [23:0] ea;
reg        w16;          // multi-byte access wraps at 16 bits inside the bank of ea
reg        jumped;

// Width rules: datasheet Table 1-1 (R1, R2).
function integer wa_of(input e16, input e8, input m);
  wa_of = m ? 1 : ((!e16 && e8) ? 4 : 2);
endfunction
function integer wx_of(input e16, input e8, input x);
  wx_of = x ? 1 : (e16 ? 2 : 4);
endfunction
function [31:0] wmask(input integer w);
  wmask = (w == 1) ? 32'h000000FF : (w == 2) ? 32'h0000FFFF : 32'hFFFFFFFF;
endfunction
// Index value used for address generation (R1: 8 or 32 bits in native mode).
function [31:0] idxv(input [31:0] r, input integer w);
  idxv = (w == 1) ? { 24'h0, r[7:0] } : (w == 2) ? { 16'h0, r[15:0] } : r;
endfunction
// Byte k of a multi-byte access at a: 24-bit increment (R12: data may span
// banks) or 16-bit wrap inside the bank (R11: direct page / stack, bank 0;
// R13: immediate operands, program bank).
function [23:0] addk(input [23:0] a, input wb, input integer k);
  addk = wb ? { a[23:16], a[15:0] + k[15:0] } : a + k[23:0];
endfunction
function [7:0] opb(input integer k);
  opb = rd({ ipbr, pc0 + k[15:0] + 16'd1 });
endfunction

task model_write(input [23:0] a, input [7:0] d);
  begin
    mw_a[mw_n] = a; mw_old[mw_n] = rd(a); mw_n = mw_n + 1;
    setb(a, d);
    if (a < MEMSZ) stamp[a[19:0]] = test_id;
  end
endtask

task rdw(output [31:0] v, input integer w);
  integer k;
  begin
    v = 0;
    for (k = 0; k < w; k = k + 1) v[8*k +: 8] = rd(addk(ea, w16, k));
  end
endtask
task wrw(input [31:0] v, input integer w);
  integer k;
  begin
    for (k = 0; k < w; k = k + 1) model_write(addk(ea, w16, k), v[8*k +: 8]);
  end
endtask

// Read-modify-write: the highest byte first (R5, datasheet Table 6-5, rows 2b,
// 4b, 10b and 12b).
task wrw_down(input [31:0] v, input integer w);
  integer k;
  begin
    for (k = w - 1; k >= 0; k = k - 1) model_write(addk(ea, w16, k), v[8*k +: 8]);
  end
endtask

task setnz(input [31:0] v, input integer w);
  begin
    mp[1] = (v & wmask(w)) == 0;
    mp[7] = v[8*w-1];
  end
endtask
// R3: an 8 or 16-bit A write keeps the bits above (A[31:8] / A[31:16]).
task seta(input [31:0] v);
  begin ma = (ma & ~wmask(mwa)) | (v & wmask(mwa)); end
endtask
// R4: 8-bit index writes leave bits 31:8 zero.
task setx(input [31:0] v);
  begin mx = (mwx == 1) ? { 24'h0, v[7:0] } : (mwx == 2) ? { mx[31:16], v[15:0] } : v; end
endtask
task sety(input [31:0] v);
  begin my = (mwx == 1) ? { 24'h0, v[7:0] } : (mwx == 2) ? { my[31:16], v[15:0] } : v; end
endtask

function emu(input dummy);
  emu = me16 && me8;
endfunction
// R15: stack in bank 0, S 16 bits in native mode. In emulation the 6502 stack
// instructions stay in page 1. The instructions that are new on the 65816 count
// S in 16 bits (datasheet 8.1) and set S to page 1 at the end.
reg s_wide;
task push8(input [7:0] d);
  begin
    model_write({ 8'h00, ms }, d);
    ms = emu(0) && !s_wide ? { 8'h01, ms[7:0] - 8'd1 } : ms - 16'd1;
  end
endtask
task pull8(output [7:0] d);
  begin
    ms = emu(0) && !s_wide ? { 8'h01, ms[7:0] + 8'd1 } : ms + 16'd1;
    d = rd({ 8'h00, ms });
  end
endtask

// Effective address and instruction length (datasheet 3.5, R10-R14).
task calc_ea;
  reg [31:0] t;
  reg [15:0] p;
  begin
    ea = 0; w16 = 0;
    case (am)
      AM_IMP, AM_ACC, AM_STK: len = 1;
      AM_IMMM:  begin ea = { ipbr, pc0 + 16'd1 }; w16 = 1; len = 1 + mwa; end
      AM_IMMX:  begin ea = { ipbr, pc0 + 16'd1 }; w16 = 1; len = 1 + mwx; end
      AM_IMM8:  len = 2;
      AM_IMM16: len = 3;
      AM_DP, AM_DPPTR: begin ea = { 8'h00, md + { 8'h00, o0 } }; w16 = 1; len = 2; end
      AM_DPX:   begin t = idxv(mx, mwx); ea = { 8'h00, md + { 8'h00, o0 } + t[15:0] }; w16 = 1; len = 2; end
      AM_DPY:   begin t = idxv(my, mwx); ea = { 8'h00, md + { 8'h00, o0 } + t[15:0] }; w16 = 1; len = 2; end
      AM_DPI:   begin p = md + { 8'h00, o0 };
                      ea = { mdbr, rd({ 8'h00, p + 16'd1 }), rd({ 8'h00, p }) }; len = 2; end
      AM_DPIX:  begin t = idxv(mx, mwx); p = md + { 8'h00, o0 } + t[15:0];
                      // Emulation: with DL = 0 the sum stays in the page. The high
                      // byte of the pointer comes from the page of the low byte, for any D.
                      if (emu(0) && md[7:0] == 0) p[15:8] = md[15:8];
                      ea = { mdbr, rd({ 8'h00, emu(0) ? { p[15:8], p[7:0] + 8'd1 } : p + 16'd1 }), rd({ 8'h00, p }) };
                      len = 2; end
      AM_DPIY:  begin t = idxv(my, mwx); p = md + { 8'h00, o0 };
                      ea = { mdbr, rd({ 8'h00, p + 16'd1 }), rd({ 8'h00, p }) } + t[23:0]; len = 2; end
      AM_DPIL:  begin p = md + { 8'h00, o0 };
                      ea = { rd({ 8'h00, p + 16'd2 }), rd({ 8'h00, p + 16'd1 }), rd({ 8'h00, p }) }; len = 2; end
      AM_DPILY: begin t = idxv(my, mwx); p = md + { 8'h00, o0 };
                      ea = { rd({ 8'h00, p + 16'd2 }), rd({ 8'h00, p + 16'd1 }), rd({ 8'h00, p }) } + t[23:0]; len = 2; end
      AM_ABS:   begin ea = { mdbr, o1, o0 }; len = 3; end
      AM_ABSX:  begin t = idxv(mx, mwx); ea = { mdbr, o1, o0 } + t[23:0]; len = 3; end
      AM_ABSY:  begin t = idxv(my, mwx); ea = { mdbr, o1, o0 } + t[23:0]; len = 3; end
      AM_ABL:   begin ea = { o2, o1, o0 }; len = 4; end
      AM_ABLX:  begin t = idxv(mx, mwx); ea = { o2, o1, o0 } + t[23:0]; len = 4; end
      AM_SR:    begin ea = { 8'h00, ms + { 8'h00, o0 } }; w16 = 1; len = 2; end
      AM_SRIY:  begin t = idxv(my, mwx); p = ms + { 8'h00, o0 };
                      ea = { mdbr, rd({ 8'h00, p + 16'd1 }), rd({ 8'h00, p }) } + t[23:0]; len = 2; end
      AM_REL:   len = 2;
      AM_RELL:  len = 3;
      AM_ABSI, AM_ABSXI, AM_ABSIL: len = 3;
      AM_BLK:   len = (mwx == 4) ? 1 : 3;   // R20: one-byte form with a 32-bit index
      default:  len = 1;
    endcase
  end
endtask

// ADC / SBC, binary and decimal (R6, R7). Valid BCD operands only in decimal.
task addsub(input sub, input [31:0] a_in, input [31:0] b_in, input integer w, output [31:0] res);
  reg [31:0] a, b, m;
  reg [32:0] s;
  integer k, t, cy, vt;
  reg sa, sb, sr;
  begin
    m = wmask(w); a = a_in & m; b = b_in & m;
    sa = a[8*w-1]; sb = b[8*w-1];
    if (!mp[3]) begin
      s = { 1'b0, a } + { 1'b0, sub ? (~b & m) : b } + { 32'h0, mp[0] };
      res = s[31:0] & m;
      sr = res[8*w-1];
      mp[0] = (w == 4) ? s[32] : s[8*w];
      mp[6] = sub ? (sa != sb) && (sr != sa) : (sa == sb) && (sr != sa);
    end else if (!sub) begin
      cy = mp[0]; res = 0; vt = 0;
      for (k = 0; k < 2*w; k = k + 1) begin
        t = a[4*k +: 4] + b[4*k +: 4] + cy;
        if (k == 2*w-1) vt = t;
        if (t >= 10) begin t = t + 6; cy = 1; end else cy = 0;
        res[4*k +: 4] = t[3:0];
      end
      // V from the top digit before its decimal adjust (65816, B. Clark Seq. 2)
      mp[6] = (sa == sb) && (((vt >> 3) & 1) != sa);
      mp[0] = cy;
    end else begin
      // V and C of the binary subtraction (65816)
      s = { 1'b0, a } + { 1'b0, ~b & m } + { 32'h0, mp[0] };
      sr = s[8*w-1];
      mp[6] = (sa != sb) && (sr != sa);
      cy = !mp[0]; res = 0;
      for (k = 0; k < 2*w; k = k + 1) begin
        t = a[4*k +: 4] - b[4*k +: 4] - cy;
        if (t < 0) begin t = t + 10; cy = 1; end else cy = 0;
        res[4*k +: 4] = t[3:0];
      end
      mp[0] = !cy;
    end
    setnz(res, w);
  end
endtask

task compare(input [31:0] a_in, input [31:0] b_in, input integer w);
  reg [31:0] m;
  reg [32:0] s;
  begin
    m = wmask(w);
    s = { 1'b0, a_in & m } + { 1'b0, ~b_in & m } + 33'd1;
    mp[0] = (w == 4) ? s[32] : s[8*w];
    setnz(s[31:0], w);
  end
endtask

task shift(input integer op, input [31:0] v_in, input integer w, output [31:0] r);
  reg [31:0] v, m;
  reg c;
  begin
    m = wmask(w); v = v_in & m; c = mp[0];
    case (op)
      MN_ASL: begin mp[0] = v[8*w-1]; r = (v << 1) & m; end
      MN_ROL: begin mp[0] = v[8*w-1]; r = ((v << 1) | { 31'h0, c }) & m; end
      MN_LSR: begin mp[0] = v[0]; r = v >> 1; end
      MN_ROR: begin mp[0] = v[0]; r = (v >> 1); r[8*w-1] = c; end
      MN_INC: r = (v + 32'd1) & m;
      MN_DEC: r = (v - 32'd1) & m;
      default: r = v;
    endcase
    setnz(r, w);
  end
endtask

// One instruction of the reference model, from (i*, memory) to (m*, writes).
task model_exec;
  reg [7:0]  op, b8, lo, hi, bk;
  reg [31:0] v, r, t;
  reg [15:0] p, w;
  reg [23:0] vec, src, dst;
  reg c_old, v_old, e8_old, e16_old, taken;
  integer k, n, guard;
  begin
    ma = ia; mx = ix; my = iy; ms = is_; md = id; mdbr = idbr; mpbr = ipbr; mpc = ipc;
    mp = ip; me8 = ie8; me16 = ie16;
    mo = O_NORMAL; pc0 = ipc; mw_n = 0; jumped = 0;
    op = rd({ ipbr, ipc }); o0 = opb(0); o1 = opb(1); o2 = opb(2); o3 = opb(3);
    decode(op, mn, am);
    mwa = wa_of(me16, me8, mp[5]); mwx = wx_of(me16, me8, mp[4]);
    calc_ea;
    s_wide = mn == MN_JSL || mn == MN_RTL || mn == MN_PHD || mn == MN_PLD || mn == MN_PLB || mn == MN_PEA ||
             mn == MN_PEI || mn == MN_PER || (mn == MN_JSR && am == AM_ABSXI);
    case (mn)
      // ---- accumulator group, width mwa (R5, R6, R7, R8) ----
      MN_ORA: begin rdw(v, mwa); r = ma | v; seta(r); setnz(r, mwa); end
      MN_AND: begin rdw(v, mwa); r = ma & v; seta(r); setnz(r, mwa); end
      MN_EOR: begin rdw(v, mwa); r = ma ^ v; seta(r); setnz(r, mwa); end
      MN_LDA: begin rdw(v, mwa); seta(v); setnz(v, mwa); end
      MN_ADC: begin rdw(v, mwa); addsub(0, ma, v, mwa, r); seta(r); end
      MN_SBC: begin rdw(v, mwa); addsub(1, ma, v, mwa, r); seta(r); end
      MN_CMP: begin rdw(v, mwa); compare(ma, v, mwa); end
      MN_STA: wrw(ma, mwa);
      MN_STZ: wrw(32'h0, mwa);
      MN_BIT: begin
          rdw(v, mwa);
          mp[1] = ((ma & v) & wmask(mwa)) == 0;
          if (am != AM_IMMM) begin                     // R8: BIT # changes only Z
            mp[7] = v[8*mwa-1]; mp[6] = v[8*mwa-2];
          end
        end
      MN_TSB, MN_TRB: begin
          rdw(v, mwa);
          mp[1] = ((ma & v) & wmask(mwa)) == 0;
          wrw_down(mn == MN_TSB ? (v | ma) : (v & ~ma), mwa);
        end
      MN_ASL, MN_ROL, MN_LSR, MN_ROR, MN_INC, MN_DEC: begin
          if (am == AM_ACC) begin shift(mn, ma, mwa, r); seta(r); end
          else begin rdw(v, mwa); shift(mn, v, mwa, r); wrw_down(r, mwa); end
        end
      // ---- index group, width mwx (R5) ----
      MN_LDX: begin rdw(v, mwx); setx(v); setnz(v, mwx); end
      MN_LDY: begin rdw(v, mwx); sety(v); setnz(v, mwx); end
      MN_STX: wrw(mx, mwx);
      MN_STY: wrw(my, mwx);
      MN_CPX: begin rdw(v, mwx); compare(mx, v, mwx); end
      MN_CPY: begin rdw(v, mwx); compare(my, v, mwx); end
      MN_INX: begin r = mx + 1; setx(r); setnz(r, mwx); end
      MN_INY: begin r = my + 1; sety(r); setnz(r, mwx); end
      MN_DEX: begin r = mx - 1; setx(r); setnz(r, mwx); end
      MN_DEY: begin r = my - 1; sety(r); setnz(r, mwx); end
      // ---- transfers (R16, R17, R18) ----
      MN_TAX: begin setx(ma); setnz(ma, mwx); end
      MN_TAY: begin sety(ma); setnz(ma, mwx); end
      MN_TXA: begin seta(mx); setnz(mx, mwa); end
      MN_TYA: begin seta(my); setnz(my, mwa); end
      MN_TXY: begin sety(mx); setnz(mx, mwx); end
      MN_TYX: begin setx(my); setnz(my, mwx); end
      MN_TSX: begin setx({ 16'h0, ms }); setnz({ 16'h0, ms }, mwx); end
      MN_TXS: ms = emu(0) ? { 8'h01, mx[7:0] } : (mwx == 1) ? { 8'h00, mx[7:0] } : mx[15:0];
      MN_TCS: ms = emu(0) ? { 8'h01, ma[7:0] } : ma[15:0];
      MN_TCD: begin md = ma[15:0]; setnz(ma, 2); end
      MN_TSC: begin if (mwa == 4) ma = { 16'h0, ms }; else ma[15:0] = ms; setnz({ 16'h0, ms }, 2); end
      MN_TDC: begin if (mwa == 4) ma = { 16'h0, md }; else ma[15:0] = md; setnz({ 16'h0, md }, 2); end
      MN_XBA: begin ma[15:0] = { ma[7:0], ma[15:8] }; setnz(ma, 1); end      // R19
      // ---- stack (R15) ----
      MN_PHA: for (k = mwa - 1; k >= 0; k = k - 1) push8(ma[8*k +: 8]);
      MN_PHX: for (k = mwx - 1; k >= 0; k = k - 1) push8(mx[8*k +: 8]);
      MN_PHY: for (k = mwx - 1; k >= 0; k = k - 1) push8(my[8*k +: 8]);
      MN_PHP: push8(emu(0) ? (mp | 8'h30) : mp);
      MN_PHB: push8(mdbr);
      MN_PHK: push8(mpbr);
      MN_PHD: begin push8(md[15:8]); push8(md[7:0]); end
      MN_PLA: begin v = 0; for (k = 0; k < mwa; k = k + 1) begin pull8(b8); v[8*k +: 8] = b8; end
                    seta(v); setnz(v, mwa); end
      MN_PLX: begin v = 0; for (k = 0; k < mwx; k = k + 1) begin pull8(b8); v[8*k +: 8] = b8; end
                    setx(v); setnz(v, mwx); end
      MN_PLY: begin v = 0; for (k = 0; k < mwx; k = k + 1) begin pull8(b8); v[8*k +: 8] = b8; end
                    sety(v); setnz(v, mwx); end
      MN_PLP: begin pull8(b8); mp = emu(0) ? (b8 | 8'h30) : b8; end
      MN_PLB: begin pull8(b8); mdbr = b8; setnz({ 24'h0, b8 }, 1); end
      MN_PLD: begin pull8(lo); pull8(hi); md = { hi, lo }; setnz({ 16'h0, md }, 2); end
      MN_PEA: begin push8(o1); push8(o0); end
      MN_PEI: begin rdw(v, 2); push8(v[15:8]); push8(v[7:0]); end
      MN_PER: begin w = pc0 + 16'd3 + { o1, o0 }; push8(w[15:8]); push8(w[7:0]); end
      // ---- control flow (width independent; R21, R22) ----
      MN_JMP: begin
          jumped = 1;
          if (am == AM_ABS) mpc = { o1, o0 };
          else if (am == AM_ABSI) begin
            p = { o1, o0 }; mpc = { rd({ 8'h00, p + 16'd1 }), rd({ 8'h00, p }) };
          end else begin // (a,x): pointer in the program bank, 16-bit sum
            t = idxv(mx, mwx); p = { o1, o0 } + t[15:0];
            mpc = { rd({ mpbr, p + 16'd1 }), rd({ mpbr, p }) };
          end
        end
      MN_JML: begin
          jumped = 1;
          if (am == AM_ABL) begin mpbr = o2; mpc = { o1, o0 }; end
          else begin
            p = { o1, o0 };
            mpc = { rd({ 8'h00, p + 16'd1 }), rd({ 8'h00, p }) }; mpbr = rd({ 8'h00, p + 16'd2 });
          end
        end
      MN_JSR: begin
          jumped = 1; w = pc0 + 16'd2;
          if (am == AM_ABS) begin push8(w[15:8]); push8(w[7:0]); mpc = { o1, o0 }; end
          else begin
            t = idxv(mx, mwx); p = { o1, o0 } + t[15:0];
            v[15:0] = { rd({ mpbr, p + 16'd1 }), rd({ mpbr, p }) };
            push8(w[15:8]); push8(w[7:0]); mpc = v[15:0];
          end
        end
      MN_JSL: begin
          jumped = 1; w = pc0 + 16'd3;
          push8(mpbr); push8(w[15:8]); push8(w[7:0]);
          mpbr = o2; mpc = { o1, o0 };
        end
      MN_RTS: begin jumped = 1; pull8(lo); pull8(hi); mpc = { hi, lo } + 16'd1; end
      MN_RTL: begin jumped = 1; pull8(lo); pull8(hi); pull8(bk); mpc = { hi, lo } + 16'd1; mpbr = bk; end
      MN_RTI: begin
          jumped = 1; pull8(b8); pull8(lo); pull8(hi);
          mp = emu(0) ? (b8 | 8'h30) : b8;
          mpc = { hi, lo };
          if (!emu(0)) begin pull8(bk); mpbr = bk; end
        end
      MN_BRK, MN_COP: begin                                  // R21
          jumped = 1; w = pc0 + 16'd2;
          if (emu(0)) vec = (mn == MN_BRK) ? 24'h00FFFE : 24'h00FFF4;
          else if (me16) vec = (mn == MN_BRK) ? 24'h00FFE6 : 24'h00FFE4;
          else vec = (mn == MN_BRK) ? 24'h00FFD6 : 24'h00FFD4;  // W65C832 native, Table 6-2
          if (!emu(0)) push8(mpbr);
          push8(w[15:8]); push8(w[7:0]);
          push8(emu(0) ? (mp | 8'h30) : mp);
          mp[2] = 1; mp[3] = 0; mpbr = 8'h00;
          mpc = { rd(vec + 24'd1), rd(vec) };
        end
      MN_BRA, MN_BPL, MN_BMI, MN_BVC, MN_BVS, MN_BCC, MN_BCS, MN_BNE, MN_BEQ: begin
          case (mn)
            MN_BPL: taken = !mp[7]; MN_BMI: taken = mp[7];
            MN_BVC: taken = !mp[6]; MN_BVS: taken = mp[6];
            MN_BCC: taken = !mp[0]; MN_BCS: taken = mp[0];
            MN_BNE: taken = !mp[1]; MN_BEQ: taken = mp[1];
            default: taken = 1;
          endcase
          jumped = 1;
          mpc = pc0 + 16'd2 + (taken ? { {8{o0[7]}}, o0 } : 16'd0);
        end
      MN_BRL: begin jumped = 1; mpc = pc0 + 16'd3 + { o1, o0 }; end
      // ---- flags and mode (R4, R9, R23) ----
      MN_CLC: mp[0] = 0;  MN_SEC: mp[0] = 1;
      MN_CLI: mp[2] = 0;  MN_SEI: mp[2] = 1;
      MN_CLD: mp[3] = 0;  MN_SED: mp[3] = 1;
      MN_CLV: mp[6] = 0;
      MN_REP: mp = (mp & ~o0) | (emu(0) ? 8'h30 : 8'h00);
      MN_SEP: mp = mp | o0;
      MN_XCE, MN_WDM:                                        // R23
          // FB = XCE: C <-> E8 (datasheet Table 6-4). 42 FB = XFE: also V <-> E16.
          // Both work in all modes. 42 with another byte = 2-byte NOP.
          if (mn == MN_XCE || o0 == 8'hFB) begin
            c_old = mp[0]; v_old = mp[6]; e8_old = me8; e16_old = me16;
            me8 = c_old; mp[0] = e8_old;
            if (mn == MN_WDM) begin me16 = v_old; mp[6] = e16_old; end
            if (me8 && me16) begin                           // R24: into emulation
              mp[5] = 1; mp[4] = 1; ms[15:8] = 8'h01; mx[31:8] = 0; my[31:8] = 0;
            end
          end
      MN_NOP: ;
      MN_WAI: mo = O_TIMEOUT;   // no interrupt source: waits for ever
      MN_STP: mo = O_HALT;
      // ---- block move (R20) ----
      MN_MVN, MN_MVP: begin
          guard = 0;
          if (mwx == 4) begin
            // one-byte form: X and Y hold the full source/destination
            // addresses and step as 32-bit registers; the count - 1 is all
            // of A when A is 32 bits, else C = A[15:0] (A[31:16] kept);
            // DBR unchanged.
            n = 0;
            while (guard == 0) begin
              b8 = rd(mx[23:0]); model_write(my[23:0], b8);
              if (mn == MN_MVN) begin mx = mx + 1; my = my + 1; end
              else begin mx = mx - 1; my = my - 1; end
              n = n + 1;
              if (mwa == 4) begin
                ma = ma - 1;
                if (ma == 32'hFFFFFFFF || n > 200000) guard = 1;
              end else begin
                ma[15:0] = ma[15:0] - 16'd1;
                if (ma[15:0] == 16'hFFFF || n > 200000) guard = 1;
              end
            end
          end else begin
            // WDC order: destination bank, source bank (F39); count in
            // C = A[15:0], A[31:16] kept; X/Y step within their width.
            mdbr = o0; n = 0;
            while (guard == 0) begin
              t = idxv(mx, mwx); src = { o1, t[15:0] };
              t = idxv(my, mwx); dst = { o0, t[15:0] };
              b8 = rd(src); model_write(dst, b8);
              if (mn == MN_MVN) begin setx(mx + 1); sety(my + 1); end
              else begin setx(mx - 1); sety(my - 1); end
              ma[15:0] = ma[15:0] - 16'd1; n = n + 1;
              if (ma[15:0] == 16'hFFFF || n > 200000) guard = 1;
            end
          end
        end
      default: ;
    endcase
    if (me16 && me8) ms[15:8] = 8'h01;
    // R2/R4: with X = 1 the index high bytes are 0 (any instruction that set X).
    if (me16 && me8) begin mp[5] = 1; mp[4] = 1; end
    if (wx_of(me16, me8, mp[4]) == 1) begin mx[31:8] = 0; my[31:8] = 0; end
    // The 65816 has 16-bit X and Y: bits 31:16 are 0 all the time in its mode.
    if (me16) begin mx[31:16] = 0; my[31:16] = 0; end
    if (!jumped) mpc = pc0 + len[15:0];
  end
endtask

// ======================================================================
// Running one test on the CPU
// ======================================================================
integer limit = 4000;
integer verbose = 0;

task capture;
  begin
    ga = dut.reg_a; gx = dut.reg_x; gy = dut.reg_y; gs = dut.sp; gd = dut.dr;
    gdbr = dut.dbr; gpbr = dut.pbr; gpc = dut.pc;
    gp = dut.flags[7:0]; ge8 = dut.flags[8]; ge16 = dut.flags[9];
  end
endtask

// Load the start state at an opcode fetch (STATE_FETCH_OP_0 = 2), run until
// the CPU has started the next opcode fetch (STATE_FETCH_OP_1 = 3 after the
// second FETCH_OP_0: that state's X = 1 clear of X/Y[31:8] has been done),
// a halt (STATE_HALTED = 63) or a time limit. All sampling at negedges,
// where state and cpu_ce are stable for the next posedge.
task dut_run;
  integer nf, t0;
  reg armed, done;
  begin
    @(negedge clk);
    dut.reg_a = ia; dut.reg_x = ix; dut.reg_y = iy; dut.sp = is_; dut.dr = id;
    dut.dbr = idbr; dut.pbr = ipbr; dut.pc = ipc;
    dut.flags = { 1'b0, ie16, ie8, ip };
    dut.mem_write_enable = 0; dut.mem_bus_enable = 0;
    dut.state = 2;
    dw_n = 0; dw_log = 1;
    nf = 0; armed = 0; done = 0; t0 = cycle; go = O_NORMAL;
    while (!done) begin
      if (armed && dut.state == 3) begin go = O_NORMAL; done = 1; end
      else if (dut.state == 63) begin go = O_HALT; done = 1; end
      else begin
        if (cpu_ce && dut.state == 2) begin nf = nf + 1; if (nf == 2) armed = 1; end
        if (cycle - t0 > limit) begin go = O_TIMEOUT; done = 1; end
      end
      if (!done) @(negedge clk);
    end
    dw_log = 0;
    capture;
  end
endtask

// ======================================================================
// Compare
// ======================================================================
localparam F_A = 0, F_X = 1, F_Y = 2, F_S = 3, F_D = 4, F_DBR = 5, F_PBR = 6, F_PC = 7,
           F_P = 8, F_E8 = 9, F_E16 = 10, F_MEM = 11, F_OUT = 12, F_ORD = 13;
reg [13:0] fmask;
integer mem_bad, mem_extra;
integer mem_bad_i [0:3];
integer mem_extra_i [0:3];

function in_model_writes(input [23:0] a);
  integer i;
  begin
    if (a < MEMSZ) in_model_writes = (stamp[a[19:0]] == test_id);
    else begin
      in_model_writes = 0;
      for (i = 0; i < mw_n; i = i + 1) if (mw_a[i] == a) in_model_writes = 1;
    end
  end
endfunction

task compare_all;
  integer i;
  begin
    fmask = 0; mem_bad = 0; mem_extra = 0;
    if (go != mo) fmask[F_OUT] = 1;
    else if (mo == O_NORMAL) begin
      if (ga !== ma) fmask[F_A] = 1;
      if (gx !== mx) fmask[F_X] = 1;
      if (gy !== my) fmask[F_Y] = 1;
      if (gs !== ms) fmask[F_S] = 1;
      if (gd !== md) fmask[F_D] = 1;
      if (gdbr !== mdbr) fmask[F_DBR] = 1;
      if (gpbr !== mpbr) fmask[F_PBR] = 1;
      if (gpc !== mpc) fmask[F_PC] = 1;
      if (gp !== mp) fmask[F_P] = 1;
      if (ge8 !== me8) fmask[F_E8] = 1;
      if (ge16 !== me16) fmask[F_E16] = 1;
      for (i = 0; i < mw_n; i = i + 1)
        if (rd(mw_a[i]) !== mw_exp[i]) begin
          if (mem_bad < 4) mem_bad_i[mem_bad] = i;
          mem_bad = mem_bad + 1;
        end
      for (i = 0; i < dw_n; i = i + 1)
        if (!in_model_writes(dw_a[i])) begin
          if (mem_extra < 4) mem_extra_i[mem_extra] = i;
          mem_extra = mem_extra + 1;
        end
      if (mem_bad || mem_extra) fmask[F_MEM] = 1;
      // The order and the number of the writes. A byte that is written two times is an error.
      for (i = 0; i < dw_n; i = i + 1)
        if (i < mw_n && dw_a[i] != mw_a[i]) fmask[F_ORD] = 1;
      if (dw_n != mw_n) fmask[F_ORD] = 1;
    end
  end
endtask

function [8*7-1:0] oname(input integer o);
  oname = o == O_NORMAL ? "normal" : o == O_HALT ? "halted" : "no-next";
endfunction
function [8*11-1:0] cfgname(input integer c);
  case (c)
    0: cfgname = "A32/X32";
    1: cfgname = "A32/X8";
    2: cfgname = "A8/X32";
    3: cfgname = "A16/X32";
    4: cfgname = "A8/X8";
    5: cfgname = "A16/X8";
    6: cfgname = "A8/X32/E8=0";
    7: cfgname = "A8/X8/E8=0";
    default: cfgname = "other";
  endcase
endfunction
function integer cfg_of(input e16, input e8, input [7:0] p);
  if (e16) cfg_of = 8;
  else case ({ e8, p[5:4] })
    3'b100: cfg_of = 0;
    3'b101: cfg_of = 1;
    3'b110: cfg_of = 2;
    3'b111: cfg_of = 4;
    3'b000: cfg_of = 3;
    3'b001: cfg_of = 5;
    3'b010: cfg_of = 6;
    3'b011: cfg_of = 7;
  endcase
endfunction

localparam E_NONE = 0, E_BANK0 = 1, E_CARRY = 2, E_STACK = 3;
function [8*10-1:0] edgename(input integer e);
  case (e)
    E_BANK0: edgename = "bank0-wrap";
    E_CARRY: edgename = "bank-carry";
    E_STACK: edgename = "stack-wrap";
    default: edgename = "plain";
  endcase
endfunction

// Details of a failed test.
task report(input [8*96-1:0] label, input [8*8-1:0] known, input integer edge_t);
  integer i;
  reg [7:0] op;
  begin
    op = rd({ ipbr, ipc });
    $display("FAIL: %0s: $%02x %0s, %0s, %0s%0s%0s", label, op, opname(op), cfgname(cfg_of(ie16, ie8, ip)),
             edgename(edge_t), known != 0 ? " [known " : "", known != 0 ? { known, "]" } : "");
    $display("      start: A=%08x X=%08x Y=%08x S=%04x D=%04x DBR=%02x PBR:PC=%02x:%04x P=%02x E16=%0d E8=%0d op bytes %02x %02x %02x %02x %02x",
             ia, ix, iy, is_, id, idbr, ipbr, ipc, ip, ie16, ie8, op, o0, o1, o2, o3);
    if (fmask[F_OUT]) $display("      outcome: expected %0s, got %0s (state %0d)", oname(mo), oname(go), dut.state);
    if (fmask[F_A])   $display("      A:   expected %08x, got %08x", ma, ga);
    if (fmask[F_X])   $display("      X:   expected %08x, got %08x", mx, gx);
    if (fmask[F_Y])   $display("      Y:   expected %08x, got %08x", my, gy);
    if (fmask[F_S])   $display("      S:   expected %04x, got %04x", ms, gs);
    if (fmask[F_D])   $display("      D:   expected %04x, got %04x", md, gd);
    if (fmask[F_DBR]) $display("      DBR: expected %02x, got %02x", mdbr, gdbr);
    if (fmask[F_PBR]) $display("      PBR: expected %02x, got %02x", mpbr, gpbr);
    if (fmask[F_PC])  $display("      PC:  expected %04x, got %04x", mpc, gpc);
    if (fmask[F_P])   $display("      P:   expected %02x, got %02x (NVMXDIZC)", mp, gp);
    if (fmask[F_E8])  $display("      E8:  expected %0d, got %0d", me8, ge8);
    if (fmask[F_ORD]) $display("      writes: right bytes, wrong order (CPU: [%06x] first, expected [%06x] first)", dw_a[0], mw_a[0]);
    if (fmask[F_E16]) $display("      E16: expected %0d, got %0d", me16, ge16);
    for (i = 0; i < mem_bad && i < 4; i = i + 1)
      $display("      mem: expected [%06x] = %02x, got %02x", mw_a[mem_bad_i[i]], mw_exp[mem_bad_i[i]],
               rd(mw_a[mem_bad_i[i]]));
    if (mem_bad > 4) $display("      mem: ... %0d expected bytes differ in all", mem_bad);
    for (i = 0; i < mem_extra && i < 4; i = i + 1)
      $display("      mem: unexpected write [%06x] = %02x", dw_a[mem_extra_i[i]], dw_d[mem_extra_i[i]]);
    if (mem_extra > 4) $display("      mem: ... %0d unexpected writes in all", mem_extra);
  end
endtask

// One test: model, then CPU, then compare. Leaves fmask set; the caller
// reports and then calls restore_mem.
task run_case;
  integer i;
  begin
    test_id = test_id + 1;
    model_exec;
    for (i = 0; i < mw_n; i = i + 1) mw_exp[i] = rd(mw_a[i]);
    for (i = mw_n - 1; i >= 0; i = i - 1) setb(mw_a[i], mw_old[i]);
    limit = 4000 + 48 * mw_n;
    dut_run;
    compare_all;
  end
endtask

// ======================================================================
// Directed tests
// ======================================================================
integer d_pass = 0, d_fail = 0, d_known = 0;

// Start state for a directed test: configuration c (0-3 as above,
// 5 = 6502 emulation as after reset, 6 = 65816 native M = X = 0,
// 7 = 65832 native A8/X8), everything else neutral.
task dbase(input integer c);
  begin
    restore_mem;
    ie16 = (c >= 5 && c <= 6); ie8 = (c != 3 && c != 6);
    ip = 8'h00;
    case (c)
      1: ip[4] = 1;
      2: ip[5] = 1;
      5, 7: ip[5:4] = 2'b11;
      default: ;
    endcase
    ia = 0; ix = 0; iy = 0; is_ = (c == 5) ? 16'h01FF : 16'h1F00; id = 0;
    idbr = 0; ipbr = (c == 5) ? 8'h00 : 8'h01; ipc = 16'h0400;
  end
endtask

task prog(input [7:0] b0, input [7:0] b1, input [7:0] b2, input [7:0] b3, input [7:0] b4);
  begin
    poke({ ipbr, ipc }, b0);
    poke({ ipbr, ipc + 16'd1 }, b1);
    poke({ ipbr, ipc + 16'd2 }, b2);
    poke({ ipbr, ipc + 16'd3 }, b3);
    poke({ ipbr, ipc + 16'd4 }, b4);
  end
endtask

task dtest(input [8*96-1:0] label, input [8*8-1:0] known);
  begin
    run_case;
    if (fmask == 0) begin
      d_pass = d_pass + 1;
      $display("PASS: %0s", label);
    end else begin
      if (known != 0) d_known = d_known + 1; else d_fail = d_fail + 1;
      report(label, known, E_NONE);
    end
  end
endtask

// Continue from the model's end state (chained directed tests).
task dnext;
  begin
    restore_mem;
    ia = ma; ix = mx; iy = my; is_ = ms; id = md; idbr = mdbr; ipbr = mpbr; ipc = mpc;
    ip = mp; ie8 = me8; ie16 = me16;
  end
endtask

// ======================================================================
// Random tests
// ======================================================================
integer nit = 32;
integer b_tot  [0:2047];
integer b_fail [0:2047];
integer b_known[0:2047];
integer b_edgef[0:2047];
reg [13:0] b_mask [0:2047];
integer printed = 0;
reg [8*8-1:0] known_tag;
integer edge_t;

// Random start state for opcode op in configuration c.
task gen_random(input [7:0] op, input integer c);
  reg [31:0] r, t;
  reg [15:0] p, lo16;
  integer k, cnt;
  begin
    restore_mem;
    decode(op, mn, am);
    ie16 = 0; ie8 = (c < 3 || c == 4);
    r = urand(0); ip = r[7:0]; ip[5] = (c == 2 || c == 4 || c >= 6); ip[4] = (c == 1 || c == 4 || c == 5 || c == 7);
    if (mn == MN_ADC || mn == MN_SBC) ip[3] = 0;   // decimal mode: directed tests only
    ia = rnd32(0); ix = rnd32(0); iy = rnd32(0);
    if (ip[4]) begin ix[31:8] = 0; iy[31:8] = 0; end
    is_ = rnd16(0); id = rnd16(0);
    r = urand(0); idbr = r[7:0]; ipbr = (r[15:8] == 0) ? 8'h01 : r[15:8];
    ipc = r[31:16]; if (ipc > 16'hFFEF) ipc = ipc & 16'h7FFF;
    r = urand(0); o0 = r[7:0]; o1 = r[15:8]; o2 = r[23:16]; o3 = r[31:24];
    mwx = wx_of(ie16, ie8, ip[4]);
    if (mn == MN_WDM && o1[1:0] == 0) o0 = 8'hFB;      // XFE, one test in four
    known_tag = 0; edge_t = E_NONE;
    // block moves: small counts (count = A + 1)
    if (mn == MN_MVN || mn == MN_MVP) begin
      r = urand(0);
      if (mwx == 4 && !ip[5] && ie8) ia = { 28'h0, r[3:0] };     // 32-bit A: all of A counts
      else ia = { r[31:16], 12'h0, r[3:0] };                      // C = A[15:0] counts
      if (mwx == 4) begin
        // F42: X/Y[15:0] wrap instead of carrying, at any point of the
        // move including the final step (count = A + 1 bytes)
        if (mn == MN_MVN && ({ 1'b0, ix[15:0] } + { 1'b0, ia[15:0] } + 17'd1 > 17'h0FFFF ||
                             { 1'b0, iy[15:0] } + { 1'b0, ia[15:0] } + 17'd1 > 17'h0FFFF))
          known_tag = "F42";
        if (mn == MN_MVP && ({ 1'b0, ix[15:0] } < { 1'b0, ia[15:0] } + 17'd1 ||
                             { 1'b0, iy[15:0] } < { 1'b0, ia[15:0] } + 17'd1)) known_tag = "F42";
      end else begin
        if (mn == MN_MVN && ({ 1'b0, ix[7:0] } + ia[15:0] > 255 || { 1'b0, iy[7:0] } + ia[15:0] > 255))
          known_tag = "F40";
        if (mn == MN_MVP && ({ 8'h0, ix[7:0] } < ia[15:0] || { 8'h0, iy[7:0] } < ia[15:0])) known_tag = "F40";
      end
    end
    // edge cases of the addressing mode, one test in four
    if (urand(0) % 4 == 0) begin
      k = urand(0) % 3;
      case (am)
        AM_DP, AM_DPPTR: begin id = 16'hFFFD + k - o0; edge_t = E_BANK0; end
        AM_DPX: begin t = idxv(ix, mwx); id = 16'hFFFD + k - o0 - t[15:0]; edge_t = E_BANK0; end
        AM_DPY: begin t = idxv(iy, mwx); id = 16'hFFFD + k - o0 - t[15:0]; edge_t = E_BANK0; end
        AM_DPI, AM_DPIL: begin id = 16'hFFFE + (k % 2) - o0; edge_t = E_BANK0; end
        AM_DPIX: begin t = idxv(ix, mwx); id = 16'hFFFE + (k % 2) - o0 - t[15:0]; edge_t = E_BANK0; end
        AM_DPIY, AM_DPILY:
          if (urand(0) % 2) begin id = 16'hFFFE + (k % 2) - o0; edge_t = E_BANK0; end
          else begin
            p = id + o0; t = idxv(iy, mwx); lo16 = 16'hFFFD + k - t[15:0];
            poke({ 8'h00, p }, lo16[7:0]); poke({ 8'h00, p + 16'd1 }, lo16[15:8]);
            edge_t = E_CARRY;
          end
        AM_SR: begin is_ = 16'hFFFD + k - o0; edge_t = E_BANK0; end
        AM_SRIY:
          if (urand(0) % 2) begin is_ = 16'hFFFE + (k % 2) - o0; edge_t = E_BANK0; end
          else begin
            p = is_ + o0; t = idxv(iy, mwx); lo16 = 16'hFFFD + k - t[15:0];
            poke({ 8'h00, p }, lo16[7:0]); poke({ 8'h00, p + 16'd1 }, lo16[15:8]);
            edge_t = E_CARRY;
          end
        AM_ABS, AM_ABL: begin { o1, o0 } = 16'hFFFD + k; edge_t = E_CARRY; end
        AM_ABSX, AM_ABLX: begin t = idxv(ix, mwx); { o1, o0 } = 16'hFFFD + k - t[15:0]; edge_t = E_CARRY; end
        AM_ABSY: begin t = idxv(iy, mwx); { o1, o0 } = 16'hFFFD + k - t[15:0]; edge_t = E_CARRY; end
        AM_ABSI, AM_ABSIL: begin { o1, o0 } = 16'hFFFE + (k % 2); edge_t = E_BANK0; end
        AM_ABSXI: begin t = idxv(ix, mwx); { o1, o0 } = 16'hFFFE + (k % 2) - t[15:0]; edge_t = E_BANK0; end
        AM_STK: begin is_ = (urand(0) % 2) ? k : 16'hFFFD + k; edge_t = E_STACK; end
        default: ;
      endcase
    end
    prog(op, o0, o1, o2, o3);
  end
endtask

task random_suite;
  integer c, opi, it, bi, tot, f, kn;
  begin
    for (bi = 0; bi < 2048; bi = bi + 1) begin
      b_tot[bi] = 0; b_fail[bi] = 0; b_known[bi] = 0; b_edgef[bi] = 0; b_mask[bi] = 0;
    end
    for (c = 0; c < 8; c = c + 1) begin
      for (opi = 0; opi < 256; opi = opi + 1)
        for (it = 0; it < nit; it = it + 1) begin
          gen_random(opi[7:0], c);
          run_case;
          bi = opi * 8 + c;
          b_tot[bi] = b_tot[bi] + 1;
          if (fmask != 0) begin
            if (known_tag != 0) b_known[bi] = b_known[bi] + 1;
            else begin
              b_fail[bi] = b_fail[bi] + 1;
              if (edge_t != E_NONE) b_edgef[bi] = b_edgef[bi] + 1;
              b_mask[bi] = b_mask[bi] | fmask;
            end
            if (verbose || (known_tag == 0 && b_fail[bi] <= 2 && printed < 600) ||
                (known_tag != 0 && b_known[bi] == 1 && printed < 600)) begin
              report("random", known_tag, edge_t);
              printed = printed + 1;
            end
          end
        end
      tot = 0; f = 0; kn = 0;
      for (opi = 0; opi < 256; opi = opi + 1) begin
        tot = tot + b_tot[opi * 8 + c]; f = f + b_fail[opi * 8 + c]; kn = kn + b_known[opi * 8 + c];
      end
      if (f == 0 && kn == 0) $display("PASS: random %0s: %0d tests (256 opcodes x %0d)", cfgname(c), tot, nit);
      else $display("FAIL: random %0s: %0d of %0d tests failed (%0d more are known F40/F42)", cfgname(c), f, tot, kn);
    end
  end
endtask

function [8*40-1:0] maskname(input [13:0] m);
  reg [8*40-1:0] s;
  begin
    s = "";
    if (m[F_A]) s = { s, " A" };   if (m[F_X]) s = { s, " X" };    if (m[F_Y]) s = { s, " Y" };
    if (m[F_S]) s = { s, " S" };   if (m[F_D]) s = { s, " D" };    if (m[F_DBR]) s = { s, " DBR" };
    if (m[F_PBR]) s = { s, " PBR" }; if (m[F_PC]) s = { s, " PC" }; if (m[F_P]) s = { s, " P" };
    if (m[F_E8]) s = { s, " E8" }; if (m[F_E16]) s = { s, " E16" }; if (m[F_MEM]) s = { s, " mem" };
    if (m[F_OUT]) s = { s, " outcome" };
    if (m[F_ORD]) s = { s, " order" };
    maskname = s;
  end
endfunction

task summary;
  integer opi, c, bi, nb;
  reg [7:0] op;
  begin
    nb = 0;
    for (opi = 0; opi < 256; opi = opi + 1)
      for (c = 0; c < 8; c = c + 1) begin
        bi = opi * 8 + c; op = opi;
        if (b_fail[bi] != 0) begin
          nb = nb + 1;
          $display("INFO: failing bucket $%02x %-12s %-7s: %0d/%0d failed (%0d with an edge case), fields:%0s",
                   op, opname(op), cfgname(c), b_fail[bi], b_tot[bi], b_edgef[bi], maskname(b_mask[bi]));
        end
        if (b_known[bi] != 0)
          $display("INFO: known-bug bucket $%02x %-12s %-7s: %0d/%0d failed [known]", op, opname(op), cfgname(c),
                   b_known[bi], b_tot[bi]);
      end
    $display("INFO: %0d failing (opcode, configuration) buckets", nb);
    for (opi = 0; opi < 256; opi = opi + 1) begin
      op = opi;
      $write("COV: $%02x %-12s", op, opname(op));
      for (c = 0; c < 8; c = c + 1)
        $write(" %0s %0d/%0d ", cfgname(c), b_tot[opi*8+c] - b_fail[opi*8+c] - b_known[opi*8+c], b_tot[opi*8+c]);
      $write("\n");
    end
  end
endtask

integer dk, dop, dbad;
reg [8*96-1:0] dlabel;

// Directed tests. The expected result of each one comes from the same model;
// the label names the rule (docs/w65c832-rules.md) and the case.
task directed_suite;
  begin
    // ---- D01 entering 65832 native mode from reset (R23) ----
    dbase(5); prog(8'h18, 0, 0, 0, 0);                    // CLC
    dtest("D01a reset state, CLC", 0);
    dnext; prog(8'hFB, 0, 0, 0, 0);                       // XCE: 65816 native
    dtest("D01b XCE from emulation with C=0: E8=0, E16=1 (65816 native)", 0);
    dnext; prog(8'h38, 0, 0, 0, 0); dtest("D01c SEC", 0);
    dnext; prog(8'hB8, 0, 0, 0, 0); dtest("D01d CLV", 0);
    dnext; prog(8'h42, 8'hFB, 0, 0, 0);
    dtest("D01e 42 FB with C=1 V=0 in 65816 native: E8=1, E16=0 (65832 native)", 0);
    dnext; prog(8'hC2, 8'h30, 0, 0, 0); dtest("D01f REP #$30: A32/X32", 0);
    dnext; prog(8'hA9, 8'h78, 8'h56, 8'h34, 8'h12);
    dtest("D01g LDA #$12345678 is 5 bytes, 32-bit N/Z (R5)", 0);
    dnext; prog(8'hA2, 8'hEF, 8'hCD, 8'hAB, 8'h89);
    dtest("D01h LDX #$89ABCDEF is 5 bytes, N from bit 31", 0);
    dnext; prog(8'hA0, 8'h01, 8'h00, 8'h00, 8'h00);
    dtest("D01i LDY #$00000001 is 5 bytes", 0);

    // ---- D02-D05 XCE and XFE in and out of the modes (R23, R24) ----
    dbase(6); ip[0] = 1; ip[6] = 0; ia = 32'h11223344; ix = 32'h00005566; iy = 32'h00007788;
    prog(8'hFB, 0, 0, 0, 0);
    dtest("D02 XCE in 65816 native with C=1 V=0: emulation, V stays 0", 0);
    dbase(6); prog(8'hE2, 8'h41, 0, 0, 0);
    dtest("D03a SEP #$41 (C=1 V=1) in 65816 native", 0);
    dnext; prog(8'hFB, 0, 0, 0, 0);
    dtest("D03b XCE with C=1 V=1 in 65816 native: emulation, M=X=1, S=$01xx", 0);
    dbase(0); ip[0] = 1; ip[6] = 1; ia = 32'hCAFEBABE; ix = 32'h12345678; iy = 32'h9ABCDEF0; is_ = 16'h1234;
    prog(8'h42, 8'hFB, 0, 0, 0);
    dtest("D04a 42 FB A32/X32 -> emulation: X/Y[31:8]=0, S=$0134, A kept (R24)", 0);
    dbase(0); ip[0] = 1; ip[6] = 1; ia = 32'hCAFEBABE; ix = 32'h12345678; iy = 32'h9ABCDEF0; is_ = 16'h1234;
    prog(8'hFB, 0, 0, 0, 0);
    dtest("D04b XCE A32/X32 with C=1 V=1: stays A32/X32, all registers kept", 0);
    dbase(6); ip[0] = 0; ip[6] = 0;
    prog(8'h42, 8'hFB, 0, 0, 0);
    dtest("D05a 42 FB in 65816 native with C=0 V=0: E8=0 E16=0 (A16/X32)", 0);
    dnext; prog(8'hA9, 8'h34, 8'h12, 8'hEA, 8'hEA);
    dtest("D05b LDA #$1234 is 3 bytes with E8=0 M=0 (A16)", 0);
    dnext; prog(8'hA2, 8'h78, 8'h56, 8'h34, 8'h12);
    dtest("D05c LDX #$12345678 is 5 bytes with E8=0 X=0 (X32)", 0);

    // ---- D74-D77 FB and 42 xx from every mode (R23, R24) ----
    // Every start: 13 modes (E16, E8, M, X) x C x V, for FB and for 42 FB.
    for (dk = 0; dk < 64; dk = dk + 1)
      if (dk[5:4] != 2'b11 || dk[3:2] == 2'b11)
        for (dop = 0; dop < 2; dop = dop + 1) begin
          dbase(0); { ie16, ie8, ip[5], ip[4], ip[0], ip[6] } = dk[5:0];
          ia = 32'hCAFEBABE; ix = 32'h12345678; iy = 32'h9ABCDEF0; is_ = 16'h1234; id = 16'h5566; idbr = 8'h07;
          if (ie16 && !ie8) begin ix[31:16] = 0; iy[31:16] = 0; end
          if (ie16 && ie8) is_[15:8] = 8'h01;
          if (ip[4]) begin ix[31:8] = 0; iy[31:8] = 0; end
          if (dop) prog(8'h42, 8'hFB, 0, 0, 0); else prog(8'hFB, 0, 0, 0, 0);
          $sformat(dlabel, "%0s from E16=%0d E8=%0d M=%0d X=%0d C=%0d V=%0d", dop ? "D75 42 FB" : "D74 FB",
                   ie16, ie8, ip[5], ip[4], ip[0], ip[6]);
          dtest(dlabel, 0);
        end
    // 42 with each other byte: 2-byte NOP. C and V are not equal to E8 and E16,
    // so a swap would show.
    dbad = d_fail;
    for (dk = 0; dk < 4; dk = dk + 1)
      for (dop = 0; dop < 256; dop = dop + 1)
        if (dop != 8'hFB) begin
          dbase(dk == 0 ? 5 : dk == 1 ? 6 : dk == 2 ? 0 : 3);
          ia = 32'hCAFEBABE; ix = 32'h00000078; iy = 32'h000000F0; ip[0] = !ie8; ip[6] = !ie16;
          prog(8'h42, dop[7:0], 8'hEA, 8'hEA, 8'hEA);
          run_case;
          if (fmask == 0) d_pass = d_pass + 1;
          else begin d_fail = d_fail + 1; if (d_fail < dbad + 4) report("D76 42 xx is a 2-byte NOP", 0, E_NONE); end
        end
    if (d_fail == dbad) $display("PASS: D76 42 xx is a 2-byte NOP: 255 bytes in 4 modes");
    dbase(0); ip[0] = 1; ip[6] = 1; ipc = 16'hFFFF; prog(8'h42, 8'hFB, 0, 0, 0);
    dtest("D77 42 FB at $01FFFF: the second byte comes from $010000", 0);

    // ---- D78 65816 mode has no X/Y[31:16]. X/Y[15:8] and A[31:16] are kept ----
    dbase(0); ip[0] = 0; ip[6] = 1; ia = 32'hCAFEBABE; ix = 32'h12345678; iy = 32'h9ABCDEF0;
    prog(8'h42, 8'hFB, 0, 0, 0);
    dtest("D78a 42 FB A32/X32 -> 65816: X=$5678 Y=$DEF0, A=$CAFEBABE", 0);
    dnext; prog(8'hE8, 0, 0, 0, 0); dtest("D78b INX in 65816 mode", 0);
    dnext; prog(8'h38, 0, 0, 0, 0); dtest("D78c SEC", 0);
    dnext; prog(8'hB8, 0, 0, 0, 0); dtest("D78d CLV", 0);
    dnext; prog(8'h42, 8'hFB, 0, 0, 0);
    dtest("D78e 42 FB back to A32/X32: X=$00005679 Y=$0000DEF0, A=$CAFEBABE", 0);

    // ---- D79 every stack instruction in emulation, at both ends of page 1 (R15) ----
    for (dop = 0; dop < 256; dop = dop + 1) begin
      decode(dop[7:0], mn, am);
      if (am == AM_STK || am == AM_DPPTR || mn == MN_PEA || mn == MN_PER || mn == MN_JSR || mn == MN_JSL ||
          mn == MN_RTS || mn == MN_RTL || mn == MN_RTI || mn == MN_BRK || mn == MN_COP)
        for (dk = 0; dk < 8; dk = dk + 1) begin
          dbase(5); is_ = dk < 4 ? 16'h0100 + dk : 16'h01F8 + dk;
          ia = 32'h0000C3A1; ix = 32'h000000B2; iy = 32'h000000B4; id = 16'h1D2C; idbr = 8'h07;
          prog(dop[7:0], 8'h34, 8'h12, 8'h05, 8'hEA);
          $sformat(dlabel, "D79 %0s in emulation, S = $%04x", opname(dop[7:0]), is_);
          dtest(dlabel, 0);
        end
    end

    // ---- D80 (dp,X) in emulation: the pointer stays in one page (R14) ----
    for (dop = 8'h01; dop < 256; dop = dop + 8'h20)
      for (dk = 0; dk < 4; dk = dk + 1) begin
        dbase(5); id = dk[0] ? 16'h1D37 : 16'h1D00; idbr = 8'h07; ia = 32'h0000C3A1; ip[0] = 1;
        ix = dk[1] ? 32'h000000F0 : 32'h00000003;        // the sum with and without a carry
        o0 = 8'hFF - ix[7:0] - id[7:0];                  // pointer low byte at $xxFF
        prog(dop[7:0], o0, 0, 0, 0);
        $sformat(dlabel, "D80 %0s in emulation, D = $%04x, dp = $%02x, X = $%02x", opname(dop[7:0]), id, o0, ix[7:0]);
        dtest(dlabel, 0);
      end

    // ---- D06 X = 1 clears X/Y[31:8] (R4) ----
    dbase(0); ix = 32'h12345678; iy = 32'h87654321; prog(8'hE2, 8'h10, 0, 0, 0);
    dtest("D06a SEP #$10 with X=$12345678: X=$78, Y=$21", 0);
    dnext; prog(8'hC2, 8'h10, 0, 0, 0);
    dtest("D06b REP #$10 after it: X stays $00000078", 0);
    dbase(0); ix = 32'h12345678; iy = 32'h87654321; is_ = 16'h1EFF; poke(24'h001F00, 8'h10);
    prog(8'h28, 0, 0, 0, 0);
    dtest("D06c PLP pulling X=1 clears X/Y[31:8]", 0);

    // ---- D07-D11 direct page and stack relative stay in bank 0 (R11) ----
    dbase(0); id = 16'hFF00; prog(8'hA5, 8'hFE, 0, 0, 0);
    dtest("D07 LDA dp, 32-bit, D+dp=$FFFE: bytes $00FFFE,$00FFFF,$000000,$000001", 0);
    dbase(0); id = 16'hFF00; ia = 32'h44332211; prog(8'h85, 8'hFE, 0, 0, 0);
    dtest("D08 STA dp, 32-bit, D+dp=$FFFE: writes wrap to $000000", 0);
    dbase(0); id = 16'hFF00; prog(8'hE6, 8'hFF, 0, 0, 0);
    dtest("D09 INC dp, 32-bit RMW at $00FFFF wraps in bank 0", 0);
    dbase(0); is_ = 16'hFFF0; prog(8'hA3, 8'h20, 0, 0, 0);
    dtest("D10 LDA $20,S with S=$FFF0: address $000010 (S+sr wraps in bank 0)", 0);
    dbase(0); is_ = 16'hFFFC; prog(8'hA3, 8'h01, 0, 0, 0);
    dtest("D11 LDA $01,S with S=$FFFC, 32-bit: bytes $FFFD,$FFFE,$FFFF,$0000", 0);
    dbase(1); id = 16'hFFF0; ix = 32'h000000F0; prog(8'hB5, 8'h0E, 0, 0, 0);
    dtest("D12 LDA dp,X (A32/X8) at D+dp+X=$FFFE wraps in bank 0", 0);

    // ---- D13-D20 32-bit indexed addresses (R10, R12) ----
    dbase(0); idbr = 8'h12; prog(8'hAD, 8'hFE, 8'hFF, 0, 0);
    dtest("D13 LDA abs, 32-bit, DBR:$FFFE: bytes carry into bank $13", 0);
    dbase(0); idbr = 8'h02; ix = 32'hFF000010; prog(8'hBD, 8'h00, 8'h10, 0, 0);
    dtest("D14 LDA abs,X with X=$FF000010: X[31:24] not on the bus, EA=$021010", 0);
    dbase(0); idbr = 8'h02; ix = 32'h00FFFFF0; prog(8'hBD, 8'h00, 8'h10, 0, 0);
    dtest("D15 LDA abs,X with X=$00FFFFF0: EA = DBR:abs - $10 (24-bit wrap)", 0);
    dbase(0); idbr = 8'h02; iy = 32'h00010000; prog(8'hB9, 8'h34, 8'h12, 0, 0);
    dtest("D16 LDA abs,Y with Y=$00010000: next bank ($031234)", 0);
    dbase(0); ix = 32'h00123456; prog(8'hBF, 8'h00, 8'h00, 8'h0F, 0);
    dtest("D17 LDA al,X with X=$00123456: EA=$213456", 0);
    dbase(0); idbr = 8'h03; id = 16'h0100; iy = 32'h00100000;
    poke(24'h000110, 8'h00); poke(24'h000111, 8'h20); prog(8'hB1, 8'h10, 0, 0, 0);
    dtest("D18 LDA (dp),Y with Y=$00100000: EA=$132000", 0);
    dbase(0); id = 16'h0100; iy = 32'hFFFFFFFF;
    poke(24'h000110, 8'h00); poke(24'h000111, 8'h20); poke(24'h000112, 8'h05); prog(8'hB7, 8'h10, 0, 0, 0);
    dtest("D19 LDA [dp],Y with Y=$FFFFFFFF: EA = ptr - 1 ($051FFF)", 0);
    dbase(0); idbr = 8'h04; is_ = 16'h1F00; iy = 32'h00020000;
    poke(24'h001F05, 8'h00); poke(24'h001F06, 8'h30); prog(8'hB3, 8'h05, 0, 0, 0);
    dtest("D20 LDA ($05,S),Y with Y=$00020000: EA=$063000", 0);
    dbase(0); id = 16'h0100; ix = 32'hABCD0005;
    poke(24'h000115, 8'h00); poke(24'h000116, 8'h40); prog(8'hA1, 8'h10, 0, 0, 0);
    dtest("D21 LDA (dp,X) with X=$ABCD0005: pointer at D+dp+X[15:0] in bank 0", 0);
    dbase(0); id = 16'h0100; ix = 32'hFFFF0001; prog(8'hB5, 8'h10, 0, 0, 0);
    dtest("D22 LDA dp,X with X=$FFFF0001: D+dp+X[15:0], bank 0", 0);
    dbase(1); idbr = 8'h03; id = 16'h0100; iy = 32'h000000FF;
    poke(24'h000110, 8'h00); poke(24'h000111, 8'h20); prog(8'hB1, 8'h10, 0, 0, 0);
    dtest("D23 LDA (dp),Y A32/X8, Y=$FF: EA=$0320FF", 0);

    // ---- D24-D33 transfers (R16-R19) ----
    dbase(0); ip[7] = 1; is_ = 16'h8001; prog(8'hBA, 0, 0, 0, 0);
    dtest("D24 TSX X32: X=$00008001, N=0 (32-bit)", 0);
    dbase(0); ix = 32'hABCD1234; prog(8'h9A, 0, 0, 0, 0);
    dtest("D25 TXS X32: S=X[15:0]=$1234", 0);
    dbase(0); is_ = 16'h8000; ia = 32'hFFFFFFFF; prog(8'h3B, 0, 0, 0, 0);
    dtest("D26 TSC A32: A=$00008000, N=1 (16-bit N)", 0);
    dbase(2); id = 16'h1234; ia = 32'hAABBCCDD; prog(8'h7B, 0, 0, 0, 0);
    dtest("D27 TDC A8: A[15:0]=D, A[31:16] kept ($AABB1234)", 0);
    dbase(0); ia = 32'h12348000; prog(8'h5B, 0, 0, 0, 0);
    dtest("D28 TCD A32: D=A[15:0]=$8000, N=1", 0);
    dbase(2); ia = 32'hAABBCCDD; prog(8'hAA, 0, 0, 0, 0);
    dtest("D29 TAX A8/X32: X=$AABBCCDD (all 32 bits of A), N=1", 0);
    dbase(1); ia = 32'h11223344; ix = 32'h000000FF; prog(8'h8A, 0, 0, 0, 0);
    dtest("D30 TXA A32/X8: A=$000000FF, N=0 (32-bit)", 0);
    dbase(3); ia = 32'hAAAA5555; iy = 32'h12348000; prog(8'h98, 0, 0, 0, 0);
    dtest("D31 TYA A16/X32: A=$AAAA8000, N=1 (16-bit)", 0);
    dbase(0); ia = 32'h12345678; prog(8'hEB, 0, 0, 0, 0);
    dtest("D32 XBA A32: A=$12347856, N/Z from $56", 0);
    dbase(0); ix = 32'h80000001; prog(8'h9B, 0, 0, 0, 0);
    dtest("D33 TXY X32: Y=$80000001, N=1", 0);

    // ---- D34-D37 stack, 32-bit (R15) ----
    dbase(0); is_ = 16'h0001; ia = 32'h44332211; prog(8'h48, 0, 0, 0, 0);
    dtest("D34 PHA A32 at S=$0001: bytes at $0001,$0000,$FFFF,$FFFE, S=$FFFD", 0);
    dbase(0); is_ = 16'hFFFE; prog(8'h68, 0, 0, 0, 0);
    dtest("D35 PLA A32 at S=$FFFE: bytes $FFFF,$0000,$0001,$0002", 0);
    dbase(0); is_ = 16'h0100; ix = 32'h11223344; prog(8'hDA, 0, 0, 0, 0);
    dtest("D36 PHX X32: 4 bytes, little endian at $00FD-$0100", 0);
    dbase(0); is_ = 16'h1EFB; prog(8'h40, 0, 0, 0, 0); poke(24'h001EFC, 8'h10);
    dtest("D37 RTI native: pulls P, PC, PBR; P.X=1 clears X/Y[31:8]", 0);

    // ---- D38-D39 BRK/COP vectors in 65832 native mode (R21) ----
    dbase(0); poke(24'h00FFD6, 8'h78); poke(24'h00FFD7, 8'h56); poke(24'h00FFE6, 8'h34); poke(24'h00FFE7, 8'h12);
    prog(8'h00, 8'h00, 0, 0, 0);
    dtest("D38 BRK in 65832 native: vector $00FFD6 (datasheet Table 6-2)", 0);
    dbase(3); poke(24'h00FFD4, 8'h78); poke(24'h00FFD5, 8'h56); poke(24'h00FFE4, 8'h34); poke(24'h00FFE5, 8'h12);
    prog(8'h02, 8'h00, 0, 0, 0);
    dtest("D39 COP in 65832 native (A16/X32): vector $00FFD4 (Table 6-2)", 0);

    // ---- D40-D46 block moves (R20) ----
    dbase(0); idbr = 8'h07; ia = 32'h00000003; ix = 32'h00012000; iy = 32'h00034000; prog(8'h54, 8'h11, 8'h22, 0, 0);
    dtest("D40 MVN one-byte form, 4 bytes $012000 -> $034000, DBR kept, A=$FFFFFFFF", 0);
    dbase(0); idbr = 8'h07; ia = 32'h00000003; ix = 32'h00012003; iy = 32'h00034003; prog(8'h44, 8'h11, 8'h22, 0, 0);
    dtest("D41 MVP one-byte form, 4 bytes down from $012003 -> $034003", 0);
    dbase(0); ia = 32'h00000003; ix = 32'h0001FFFE; iy = 32'h0005FFFF; prog(8'h54, 0, 0, 0, 0);
    dtest("D42 MVN one-byte form, X/Y cross $xxFFFF: X/Y step all 32 bits", "F42");
    dbase(0); ia = 32'h00000003; ix = 32'h00020001; iy = 32'h00060000; prog(8'h44, 0, 0, 0, 0);
    dtest("D43 MVP one-byte form, X/Y cross down through $xx0000", "F42");
    dbase(0); ia = 32'h00010001; ix = 32'h00040000; iy = 32'h00060000; prog(8'h54, 0, 0, 0, 0);
    dtest("D44 MVN one-byte form, A32, A=$00010001: 65538 bytes (count is A[31:0])", "F42");
    dbase(3); ia = 32'h12340002; ix = 32'h00012000; iy = 32'h00034000; prog(8'h54, 0, 0, 0, 0);
    dtest("D44b MVN one-byte form, A16/X32: count C=A[15:0], A=$1234FFFF after", "F42");
    dbase(2); ia = 32'h12340002; ix = 32'h00012000; iy = 32'h00034000; prog(8'h44, 0, 0, 0, 0);
    dtest("D44c MVP one-byte form, A8/X32: count C=A[15:0], A=$1234FFFF after", "F42");
    dbase(1); ia = 32'hAAAA0003; ix = 32'h000000FE; iy = 32'h00000010; prog(8'h54, 8'h05, 8'h04, 0, 0);
    dtest("D45 MVN 3-byte form A32/X8, X crosses $FF: X/Y wrap in 8 bits", "F40");
    dbase(1); ia = 32'h12340003; ix = 32'h00000010; iy = 32'h00000020; prog(8'h54, 8'h05, 8'h04, 0, 0);
    dtest("D46 MVN 3-byte form A32/X8: C=A[15:0] ends at $FFFF, A[31:16] kept, DBR=$05", 0);

    // ---- D47-D51 decimal mode, 32 and 16 bits (R7) ----
    dbase(0); ip[3] = 1; ia = 32'h12345678; prog(8'h69, 8'h21, 8'h43, 8'h65, 8'h87);
    dtest("D47 SED ADC #$87654321 32-bit: $99999999, C=0", 0);
    dbase(0); ip[3] = 1; ia = 32'h99999999; prog(8'h69, 8'h01, 8'h00, 8'h00, 8'h00);
    dtest("D48 SED ADC #1 32-bit: $99999999 -> $00000000, C=1, Z=1", 0);
    dbase(0); ip[3] = 1; ip[0] = 1; ia = 32'h00000000; prog(8'hE9, 8'h01, 8'h00, 8'h00, 8'h00);
    dtest("D49 SED SBC #1 32-bit: $00000000 -> $99999999, C=0", 0);
    dbase(0); ip[3] = 1; ip[0] = 1; ia = 32'h50000000; prog(8'hE9, 8'h00, 8'h00, 8'h00, 8'h10);
    dtest("D50 SED SBC #$10000000 32-bit: $40000000, C=1, V=0", 0);
    dbase(3); ip[3] = 1; ia = 32'hAAAA1234; prog(8'h69, 8'h66, 8'h87, 0, 0);
    dtest("D51 SED ADC #$8766 A16: $0000, C=1, A[31:16] kept", 0);

    // ---- D52-D60 other 32-bit operations ----
    dbase(0); ia = 32'h00000001; ip[0] = 1; prog(8'h6A, 0, 0, 0, 0);
    dtest("D52 ROR A 32-bit with C=1: $80000000, C=1, N=1", 0);
    dbase(0); idbr = 8'h09; prog(8'h0E, 8'hFE, 8'hFF, 0, 0);
    dtest("D53 ASL abs 32-bit RMW across a bank boundary ($09FFFE-$0A0001)", 0);
    dbase(0); idbr = 8'h09; ix = 32'h0000FFFE; prog(8'h9E, 8'h00, 8'h00, 0, 0);
    dtest("D54 STZ abs,X 32-bit with X=$FFFE: 4 bytes up to $0A0001", 0);
    dbase(0); ia = 32'h40000001; idbr = 8'h02; poke(24'h021000, 8'h00); poke(24'h021001, 8'h00);
    poke(24'h021002, 8'h00); poke(24'h021003, 8'h40); prog(8'h2C, 8'h00, 8'h10, 0, 0);
    dtest("D55 BIT abs 32-bit: N=bit 31=0, V=bit 30=1, Z from A AND M", 0);
    dbase(0); ix = 32'hFFFFFFFF; prog(8'hE8, 0, 0, 0, 0);
    dtest("D56 INX X32 at $FFFFFFFF: 0, Z=1", 0);
    dbase(0); iy = 32'h00000000; prog(8'h88, 0, 0, 0, 0);
    dtest("D57 DEY Y32 at 0: $FFFFFFFF, N=1", 0);
    dbase(0); ix = 32'h7FFFFFFF; prog(8'hE0, 8'h00, 8'h00, 8'h00, 8'h80);
    dtest("D58 CPX #$80000000 with X=$7FFFFFFF: C=0, N=1", 0);
    dbase(0); ia = 32'h0F0F0F0F; id = 16'h0200; prog(8'h04, 8'h10, 0, 0, 0);
    dtest("D59 TSB dp 32-bit", 0);
    dbase(0); ia = 32'h0F0F0F0F; id = 16'h0200; prog(8'h14, 8'h10, 0, 0, 0);
    dtest("D60 TRB dp 32-bit", 0);
    dbase(0); ix = 32'h12340002; prog(8'h7C, 8'h00, 8'h20, 0, 0);
    dtest("D61 JMP (abs,X) with X=$12340002: pointer at PBR:$2002", 0);
    dbase(0); ix = 32'h12340002; prog(8'hFC, 8'h00, 8'h20, 0, 0);
    dtest("D62 JSR (abs,X) with X=$12340002: pushes 2 bytes, pointer at PBR:$2002", 0);
    dbase(0); prog(8'h22, 8'h00, 8'h30, 8'h05, 0);
    dtest("D63 JSL in 32-bit mode: pushes 3 bytes", 0);
    dbase(0); prog(8'h62, 8'h00, 8'h10, 0, 0);
    dtest("D64 PER in 32-bit mode: pushes 2 bytes", 0);
    dbase(2); ia = 32'h12345678; prog(8'hC2, 8'h20, 0, 0, 0);
    dtest("D65a REP #$20 in A8 with E8=1: A32", 0);
    dnext; prog(8'hA9, 8'h01, 8'h02, 8'h03, 8'h04);
    dtest("D65b LDA # after it is 5 bytes", 0);
    dbase(0); ia = 32'h12345678; prog(8'hE2, 8'h20, 0, 0, 0);
    dtest("D66a SEP #$20 in A32: A8", 0);
    dnext; prog(8'hA9, 8'h9A, 8'hEA, 8'hEA, 8'hEA);
    dtest("D66b LDA #$9A is 2 bytes, A[31:8] kept ($1234569A)", 0);
    // E8=0 with M=1, then REP #$20: A16, not A32
    dbase(3); ip[5] = 1; ia = 32'h12345678; prog(8'hC2, 8'h20, 0, 0, 0);
    dtest("D67a REP #$20 with E8=0: A16", 0);
    dnext; prog(8'hA9, 8'h01, 8'h02, 8'hEA, 8'hEA);
    dtest("D67b LDA # after it is 3 bytes", 0);

    // ---- D68-D71 bank wrap of operand fetches and pointers (R11, R13) ----
    dbase(0); ipbr = 8'h05; ipc = 16'hFFFD; prog(8'hA9, 8'h11, 8'h22, 8'h33, 8'h44);
    dtest("D68 LDA #imm32 at PBR:$FFFD: operand bytes wrap in the program bank (R13)", 0);
    dbase(0); id = 16'hFF00; prog(8'hD4, 8'hFF, 0, 0, 0);
    dtest("D69 PEI with D+dp=$FFFF: word from $00FFFF,$000000", 0);
    dbase(0); id = 16'hFF00; prog(8'hA7, 8'hFE, 0, 0, 0);
    dtest("D70 LDA [dp] with D+dp=$FFFE: pointer bytes $FFFE,$FFFF,$0000", 0);
    dbase(0); prog(8'h6C, 8'hFF, 8'hFF, 0, 0);
    dtest("D71 JMP ($FFFF): pointer bytes $00FFFF,$000000", 0);

    // ---- D72-D73 index loads/compares from memory at the index width (R5),
    // also in 65816 mode (cross-check: the width comes from X, not M) ----
    dbase(6); ip[5] = 1; idbr = 8'h02; prog(8'hAE, 8'h00, 8'h10, 0, 0);
    dtest("D72 LDX abs in 65816 native with M=1, X=0: 2 bytes (16-bit X)", 0);
    dbase(2); idbr = 8'h02; ix = 32'h01020304; prog(8'hEC, 8'h00, 8'h10, 0, 0);
    dtest("D73 CPX abs A8/X32: 4-byte operand", 0);
  end
endtask

// ======================================================================
// Main
// ======================================================================
integer k0;
initial begin
  if ($value$plusargs("nit=%d", nit)) ;
  if ($value$plusargs("seed=%d", seed)) ;
  if ($test$plusargs("verbose")) verbose = 1;
  for (k0 = 0; k0 < MEMSZ; k0 = k0 + 1) begin smem[k0] = bg(k0[23:0]); stamp[k0] = -1; end
  // one real reset, then skip the delay loop
  button_reset = 0;
  repeat (8) @(posedge clk);
  button_reset = 1;
  wait (dut.state == 1);
  @(negedge clk) dut.delay_loop = 0;
  wait (dut.state == 2);
  $display("INFO: tb_65832 seed %0d, %0d random tests per opcode and configuration", seed, nit);

  directed_suite;
  $display("INFO: directed: %0d passed, %0d failed, %0d failed [known F40/F42]", d_pass, d_fail, d_known);
  random_suite;
  summary;
  if (d_fail == 0 && d_known == 0 && printed == 0)
    $display("tb_65832: ALL TESTS PASSED");
  else
    $display("tb_65832: FAILED");
  $finish;
end

endmodule

// ======================================================================
// Memory bus model: same module name and ports as rtl/memory_bus.v, so
// rtl/w65c832.v binds to it. Full 24-bit address; data from tb_65832's
// memory (rd / bus_write). An address with an odd number of 1 bits is slow, all
// others are fast, so the bytes of an operand are both.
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
  input         vblank,      // T20: system copy (unused here)
  input         ps2_clk,     // T31: the system copy's PS/2 inputs (unused here)
  input         ps2_data,
`endif
  input  reset,
  output irq,                // T20: interrupt lines, tied 0 here
  output nmi
);
assign bus_halt = 1'b0;
assign irq = 1'b0, nmi = 1'b0;   // T20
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
// Fast addresses are as RAM and ROM on the chip: the edge that starts an access has the early
// address and does the write, and the data is there in the first clock. Slow addresses are as
// the I/O registers: they see an access in its first clock, and the data is there in the next
// one. In each other clock data_out is a wrong byte, so a CPU that takes data too early fails.
reg       second = 0;              // not the first clock of an access
reg [7:0] fast_data = 0, slow_data = 0;
assign bus_fast = !(^address);
assign data_out = !bus_enable || write_enable || !(bus_fast || second) ? ~fast_data :
                  bus_fast ? fast_data : slow_data;
always @(posedge raw_clk) begin
  second <= bus_enable;
  if (early_write && !(^early_address)) tb_65832.bus_write(early_address, early_data_in);
  else if (bus_enable && write_enable && !bus_fast && !second) tb_65832.bus_write(address, data_in);
  if (!early_write) fast_data <= tb_65832.rd(early_address);
  if (bus_enable && !write_enable && !bus_fast) slow_data <= tb_65832.rd(address);
end
endmodule
