// What one W65C832 instruction (or an IRQ/NMI entry) must do. Combinational.
// Written from README.md, the 65816 rules and rules R1-R25 of
// docs/w65c832-rules.md, not from src/w65c832.v. It shares no code and no tables with the core.
//
// rd holds the bytes that memory returned, byte i = the i-th read. The outputs
// say which address each read and each write must use, in order, and the new
// registers. MVN and MVP are specified in fv_move.v, and WAI and STP only
// as far as "PC + 1, nothing else changes".

module spec65832 (
  input      [1:0]  kind,          // 0 = instruction, 1 = IRQ, 2 = NMI
  input             e16, e8,
  input      [7:0]  p,             // N V M X D I Z C
  input      [31:0] a, x_raw, y_raw,
  input      [15:0] s, d, pc,
  input      [7:0]  dbr, pbr,
  input      [71:0] rd,
  output reg [3:0]   nr,           // number of reads
  output reg [3:0]   nrb,          // number of reads that come before the writes
  output reg [215:0] ra,           // 9 read addresses
  output reg [2:0]   nw,           // number of writes
  output reg [95:0]  wa,           // 4 write addresses
  output reg [31:0]  wd,           // 4 write bytes
  output reg         o_e16, o_e8,
  output reg [7:0]   o_p,
  output reg [31:0]  o_a, o_x, o_y,
  output reg [15:0]  o_s, o_d, o_pc,
  output reg [7:0]   o_dbr, o_pbr,
  output reg         o_mask        // IRQ is masked at the next boundary
);

`include "optable_params.vh"

wire [7:0]  op = rd[7:0];
wire [23:0] o  = rd[31:8];         // operand bytes, low byte first
wire [12:0] info = op_info(op);
wire [7:0]  mn = { 1'b0, info[12:6] };
wire [5:0]  am = info[5:0];

wire emu = e16 && e8;
// R1: register widths in bytes.
wire [2:0] wm = (emu || p[5]) ? 3'd1 : (!e16 && e8) ? 3'd4 : 3'd2;
wire [2:0] wx = (emu || p[4]) ? 3'd1 : e16 ? 3'd2 : 3'd4;
// R2: with an 8-bit index the high bytes are 0.
wire [31:0] x = wx == 1 ? { 24'd0, x_raw[7:0] } : x_raw;
wire [31:0] y = wx == 1 ? { 24'd0, y_raw[7:0] } : y_raw;
// The index as it is added to an address. Hidden bits do not take part.
wire [31:0] xi = wx == 2 ? { 16'd0, x[15:0] } : x;
wire [31:0] yi = wx == 2 ? { 16'd0, y[15:0] } : y;

function [31:0] mask(input [2:0] w);
  mask = w == 1 ? 32'h000000ff : w == 2 ? 32'h0000ffff : 32'hffffffff;
endfunction
// R3, R4: write w bytes, keep the rest.
function [31:0] put(input [31:0] old, input [31:0] v, input [2:0] w);
  put = (old & ~mask(w)) | (v & mask(w));
endfunction
function msb(input [31:0] v, input [2:0] w);
  msb = w == 1 ? v[7] : w == 2 ? v[15] : v[31];
endfunction
// R6.
function [7:0] nz(input [7:0] f, input [31:0] v, input [2:0] w);
  nz = { msb(v, w), f[6:2], (v & mask(w)) == 0, f[0] };
endfunction

// ---- decimal ADC and SBC, B. Clark, "Decimal Mode", appendix A, for w bytes ----
// Whole-word arithmetic on the partly summed accumulator, as he writes it.
// Result { V, C, value }. For the 65816: V of ADC from the signed sum before the
// last adjust; C and V of SBC from the binary subtraction.
function [33:0] dec_adc(input [31:0] m, input [31:0] n, input c, input [2:0] w);
  integer i;
  reg [35:0] t, unit;
  reg signed [35:0] top;
  reg v;
  begin
    t = { 35'd0, c };
    v = 0;
    for (i = 0; i < 8; i = i + 1)
      if (i < 2 * w) begin
        unit = 36'd1 << (4 * i);
        if (i == 2 * w - 1) begin
          // signed sum of the top digits plus what came from below
          top = $signed({ {4{msb(m, w)}}, sx(m, w) & (32'hffffffff << (4 * i)) })
              + $signed({ {4{msb(n, w)}}, sx(n, w) & (32'hffffffff << (4 * i)) }) + $signed(t);
          v = w == 1 ? (top < -36'sd128 || top > 36'sd127) :
              w == 2 ? (top < -36'sd32768 || top > 36'sd32767) :
                       (top < -36'sd2147483648 || top > 36'sd2147483647);
        end
        // t is below 2 * unit here: only the carry into this digit can be set there
        t = (m & (32'hf << (4 * i))) + (n & (32'hf << (4 * i))) + t;
        if (t >= (unit * 10))
          t = (((t - (t & (unit - 1))) + unit * 6) & (unit * 15)) + unit * 16 + (t & (unit - 1));
      end
    dec_adc = { v, w == 1 ? t[8] : w == 2 ? t[16] : t[32], t[31:0] };
  end
endfunction
function [31:0] sx(input [31:0] v, input [2:0] w);
  sx = w == 1 ? { {24{v[7]}}, v[7:0] } : w == 2 ? { {16{v[15]}}, v[15:0] } : v;
endfunction
function [31:0] dec_sbc(input [31:0] m, input [31:0] n, input c, input [2:0] w);
  integer i;
  reg signed [35:0] t;
  begin
    // t is the partly subtracted accumulator; below 0 = a borrow is due.
    t = c ? 36'sd0 : -36'sd1;
    for (i = 0; i < 8; i = i + 1)
      if (i < 2 * w) begin
        t = $signed({ 4'd0, m & (32'hf << (4 * i)) }) - $signed({ 4'd0, n & (32'hf << (4 * i)) }) + t;
        if (t < 0)
          // ((T - 6) AND 0F) - 10 at this digit, lower digits kept
          t = $signed({ 4'd0, (t[31:0] - (32'd6 << (4 * i))) & ((32'd16 << (4 * i)) - 32'd1) })
            - $signed(36'd16 << (4 * i));
      end
    dec_sbc = t[31:0];
  end
endfunction

// ---- operand address (R10-R14) ----
reg [2:0]  ol;                     // operand bytes
reg [1:0]  np;                     // pointer bytes
reg [15:0] pp;                     // pointer address, bank 0
reg        page;                   // pointer or index wraps inside the page
reg [23:0] ea;
reg        bank0;                  // operand bytes wrap inside bank 0
reg [23:0] ptr;
reg [2:0]  w;                      // width of the memory operand
reg        reads, writes;
reg [31:0] m;                      // the memory operand
reg [3:0]  di;                     // index of its first byte in rd
reg [31:0] r;
reg [32:0] sum;
reg [33:0] dsum;
reg        taken, link;
reg        wide;                   // S counts in 16 bits, in emulation too
reg [2:0]  npush, npull;
reg [31:0] pushv, pullv;
integer i, k;

function [15:0] pushaddr(input [15:0] sp, input [2:0] k);
  pushaddr = emu && !wide ? { 8'h01, sp[7:0] - { 5'd0, k } } : sp - { 13'd0, k };
endfunction
function [15:0] pulladdr(input [15:0] sp, input [2:0] k);
  pulladdr = emu && !wide ? { 8'h01, sp[7:0] + { 5'd0, k } } : sp + { 13'd0, k };
endfunction

always @* begin
  o_e16 = e16; o_e8 = e8; o_p = p; o_a = a; o_x = x; o_y = y;
  o_s = s; o_d = d; o_pc = pc; o_dbr = dbr; o_pbr = pbr;
  nr = 0; nw = 0; ra = 0; wa = 0; wd = 0; nrb = 0;
  r = 0; sum = 0; dsum = 0; taken = 0; link = 0; ptr = 0; pp = 0;
  npush = 0; npull = 0; pushv = 0; pullv = 0;

  // ---- length of the operand ----
  case (am)
    AM_none, AM_acc: ol = 0;
    AM_im: ol = wm;
    AM_ix: ol = wx;
    AM_a, AM_ax, AM_ay, AM_ai, AM_ail, AM_aix, AM_r16, AM_i16: ol = 2;
    AM_al, AM_alx: ol = 3;
    default: ol = 1;
  endcase

  // ---- width and direction of the memory operand ----
  w = wm; reads = 0; writes = 0;
  case (mn)
    MN_ORA, MN_AND, MN_EOR, MN_ADC, MN_LDA, MN_CMP, MN_SBC, MN_BIT: reads = 1;
    MN_LDX, MN_LDY, MN_CPX, MN_CPY: begin reads = 1; w = wx; end
    MN_STA, MN_STZ: writes = 1;
    MN_STX, MN_STY: begin writes = 1; w = wx; end
    MN_TSB, MN_TRB: begin reads = 1; writes = 1; end
    MN_ASL, MN_ROL, MN_LSR, MN_ROR, MN_INC, MN_DEC:
      if (am != AM_acc) begin reads = 1; writes = 1; end
    MN_PEI: begin reads = 1; w = 2; end
    default: ;
  endcase

  // ---- effective address ----
  // 6502 page wrap: emulation mode with DL = 0, 6502 addressing modes only.
  page = emu && d[7:0] == 0;
  np = 0; ea = 0; bank0 = 0;
  case (am)
    AM_d:  begin ea = { 8'd0, d + { 8'd0, o[7:0] } }; bank0 = 1; end
    AM_dx: begin ea = { 8'd0, page ? { d[15:8], o[7:0] + x[7:0] } : d + { 8'd0, o[7:0] } + xi[15:0] }; bank0 = 1; end
    AM_dy: begin ea = { 8'd0, page ? { d[15:8], o[7:0] + y[7:0] } : d + { 8'd0, o[7:0] } + yi[15:0] }; bank0 = 1; end
    AM_s:  begin ea = { 8'd0, s + { 8'd0, o[7:0] } }; bank0 = 1; end
    AM_a:  ea = { dbr, o[15:0] };
    AM_ax: ea = { dbr, o[15:0] } + xi[23:0];
    AM_ay: ea = { dbr, o[15:0] } + yi[23:0];
    AM_al: ea = o;
    AM_alx: ea = o + xi[23:0];
    AM_di, AM_diy: begin np = 2; pp = d + { 8'd0, o[7:0] }; end
    // (dp,X) in emulation: the high byte of the pointer comes from the page of the
    // low byte, for any D. Two test suites for real chips ask for this (Acid800,
    // gilyon/snes-tests); the data sheet does not say it (docs/research/12-judge2.md,
    // check 2).
    AM_dix: begin np = 2; pp = page ? { d[15:8], o[7:0] + x[7:0] } : d + { 8'd0, o[7:0] } + xi[15:0]; page = emu; end
    AM_dl, AM_dly: begin np = 3; pp = d + { 8'd0, o[7:0] }; page = 0; end
    AM_siy: begin np = 2; pp = s + { 8'd0, o[7:0] }; page = 0; end
    default: ;
  endcase
  if (np != 0) begin
    ptr = np == 3 ? rd[39:16] : { dbr, rd[31:16] };
    ea = ptr + ((am == AM_diy || am == AM_dly || am == AM_siy) ? yi[23:0] : 24'd0);
  end

  // ---- reads: opcode, operand, pointer, data ----
  if (kind == 0) begin
    for (i = 0; i < 5; i = i + 1)
      if (i <= ol) ra[24 * i +: 24] = { pbr, pc + i[15:0] };   // R13: wraps in the bank
    nr = 1 + ol;
    if (np != 0) begin                                          // ol = 1
      for (i = 0; i < 3; i = i + 1)
        if (i < np) ra[24 * (2 + i) +: 24] = { 8'd0, page ? { pp[15:8], pp[7:0] + i[7:0] } : pp + i[15:0] };
      nr = nr + np;
    end
    o_pc = pc + 16'd1 + { 13'd0, ol };
  end
  di = (am == AM_im || am == AM_ix) ? 4'd1 : nr;
  if (kind == 0 && reads && am != AM_im && am != AM_ix) begin
    for (i = 0; i < 4; i = i + 1)
      if (i < w) ra[24 * (nr + i) +: 24] = bank0 ? { 8'd0, ea[15:0] + i[15:0] } : ea + i[23:0];
    nr = nr + w;
  end
  m = (rd >> (8 * di)) & mask(w);

  // ---- the operation ----
  if (kind == 0)
  case (mn)
    MN_ORA: begin r = a | m; o_a = put(a, r, wm); o_p = nz(p, r, wm); end
    MN_AND: begin r = a & m; o_a = put(a, r, wm); o_p = nz(p, r, wm); end
    MN_EOR: begin r = a ^ m; o_a = put(a, r, wm); o_p = nz(p, r, wm); end
    MN_LDA: begin r = m; o_a = put(a, r, wm); o_p = nz(p, r, wm); end
    MN_LDX: begin o_x = put(x, m, wx); o_p = nz(p, m, wx); end
    MN_LDY: begin o_y = put(y, m, wx); o_p = nz(p, m, wx); end
    MN_STA: r = a;
    MN_STX: r = x;
    MN_STY: r = y;
    MN_STZ: r = 0;
    MN_ADC: begin                                               // R6, R7
        sum = { 1'b0, a & mask(wm) } + { 1'b0, m } + { 32'd0, p[0] };
        r = sum[31:0];
        o_p[0] = wm == 1 ? sum[8] : wm == 2 ? sum[16] : sum[32];
        o_p[6] = msb(a, wm) == msb(m, wm) && msb(r, wm) != msb(a, wm);
        if (p[3]) begin
          dsum = dec_adc(a & mask(wm), m, p[0], wm);
          r = dsum[31:0]; o_p[0] = dsum[32]; o_p[6] = dsum[33];
        end
        o_a = put(a, r, wm); o_p = nz(o_p, r, wm);
      end
    MN_SBC: begin
        r = a - m - { 31'd0, !p[0] };
        o_p[0] = { 1'b0, a & mask(wm) } >= { 1'b0, m } + { 32'd0, !p[0] };   // no borrow
        o_p[6] = msb(a, wm) != msb(m, wm) && msb(r, wm) != msb(a, wm);
        if (p[3]) r = dec_sbc(a & mask(wm), m, p[0], wm);
        o_a = put(a, r, wm); o_p = nz(o_p, r, wm);
      end
    MN_CMP: begin o_p = nz(p, a - m, wm); o_p[0] = (a & mask(wm)) >= m; end
    MN_CPX: begin o_p = nz(p, x - m, wx); o_p[0] = (x & mask(wx)) >= m; end
    MN_CPY: begin o_p = nz(p, y - m, wx); o_p[0] = (y & mask(wx)) >= m; end
    MN_BIT: begin                                               // R8
        o_p[1] = (a & m) == 0;
        if (am != AM_im) begin o_p[7] = msb(m, wm); o_p[6] = msb(m << 1, wm); end
      end
    MN_TSB: begin r = m | a;  o_p[1] = (a & m) == 0; end
    MN_TRB: begin r = m & ~a; o_p[1] = (a & m) == 0; end
    MN_ASL, MN_ROL, MN_LSR, MN_ROR, MN_INC, MN_DEC: begin
        if (am == AM_acc) m = a & mask(wm);
        case (mn)
          MN_ASL: r = m << 1;
          MN_ROL: r = (m << 1) | { 31'd0, p[0] };
          MN_LSR: r = m >> 1;
          MN_ROR: r = (m >> 1) | (p[0] ? mask(wm) ^ (mask(wm) >> 1) : 32'd0);
          MN_INC: r = m + 1;
          default: r = m - 1;
        endcase
        o_p = nz(p, r, wm);
        if (mn == MN_ASL || mn == MN_ROL) o_p[0] = msb(m, wm);
        if (mn == MN_LSR || mn == MN_ROR) o_p[0] = m[0];
        if (am == AM_acc) o_a = put(a, r, wm);
      end
    MN_INX: begin o_x = put(x, x + 1, wx); o_p = nz(p, x + 1, wx); end
    MN_INY: begin o_y = put(y, y + 1, wx); o_p = nz(p, y + 1, wx); end
    MN_DEX: begin o_x = put(x, x - 1, wx); o_p = nz(p, x - 1, wx); end
    MN_DEY: begin o_y = put(y, y - 1, wx); o_p = nz(p, y - 1, wx); end
    // R16-R19: transfers
    MN_TAX: begin o_x = put(x, a, wx); o_p = nz(p, a, wx); end
    MN_TAY: begin o_y = put(y, a, wx); o_p = nz(p, a, wx); end
    MN_TXA: begin o_a = put(a, x, wm); o_p = nz(p, x, wm); end
    MN_TYA: begin o_a = put(a, y, wm); o_p = nz(p, y, wm); end
    MN_TXY: begin o_y = put(y, x, wx); o_p = nz(p, x, wx); end
    MN_TYX: begin o_x = put(x, y, wx); o_p = nz(p, y, wx); end
    MN_TSX: begin o_x = put(x, { 16'd0, s }, wx); o_p = nz(p, { 16'd0, s }, wx); end
    MN_TXS: o_s = emu ? { 8'h01, x[7:0] } : x[15:0];            // X[15:8] = 0 with an 8-bit X
    MN_TCS: o_s = emu ? { 8'h01, a[7:0] } : a[15:0];
    MN_TCD: begin o_d = a[15:0]; o_p = nz(p, a, 2); end
    MN_TSC: begin o_a = { wm == 4 ? 16'd0 : a[31:16], s }; o_p = nz(p, { 16'd0, s }, 2); end
    MN_TDC: begin o_a = { wm == 4 ? 16'd0 : a[31:16], d }; o_p = nz(p, { 16'd0, d }, 2); end
    MN_XBA: begin o_a = { a[31:16], a[7:0], a[15:8] }; o_p = nz(p, { 24'd0, a[15:8] }, 1); end
    // stack
    MN_PHA: begin npush = wm; pushv = a; end
    MN_PHX: begin npush = wx; pushv = x; end
    MN_PHY: begin npush = wx; pushv = y; end
    MN_PHP: begin npush = 1; pushv = { 24'd0, p | (emu ? 8'h30 : 8'h00) }; end
    MN_PHB: begin npush = 1; pushv = { 24'd0, dbr }; end
    MN_PHK: begin npush = 1; pushv = { 24'd0, pbr }; end
    MN_PHD: begin npush = 2; pushv = { 16'd0, d }; end
    MN_PEA: begin npush = 2; pushv = { 16'd0, o[15:0] }; end
    MN_PEI: begin npush = 2; pushv = m; end
    MN_PER: begin npush = 2; pushv = { 16'd0, pc + 16'd3 + o[15:0] }; end
    MN_PLA: npull = wm;
    MN_PLX, MN_PLY: npull = wx;
    MN_PLP, MN_PLB: npull = 1;
    MN_PLD, MN_RTS: npull = 2;
    MN_RTL: npull = 3;
    MN_RTI: npull = emu ? 3 : 4;
    // control flow
    MN_BPL, MN_BMI, MN_BVC, MN_BVS, MN_BCC, MN_BCS, MN_BNE, MN_BEQ, MN_BRA: begin
        case (mn)
          MN_BPL: taken = !p[7];
          MN_BMI: taken = p[7];
          MN_BVC: taken = !p[6];
          MN_BVS: taken = p[6];
          MN_BCC: taken = !p[0];
          MN_BCS: taken = p[0];
          MN_BNE: taken = !p[1];
          MN_BEQ: taken = p[1];
          default: taken = 1;
        endcase
        o_pc = pc + 16'd2 + (taken ? { {8{o[7]}}, o[7:0] } : 16'd0);
      end
    MN_BRL: o_pc = pc + 16'd3 + o[15:0];
    MN_JMP, MN_JML, MN_JSR, MN_JSL: begin
        link = mn == MN_JSR || mn == MN_JSL;
        // JSR and JSL push the address of the last byte of the instruction.
        if (mn == MN_JSR) begin npush = 2; pushv = { 16'd0, pc + 16'd2 }; end
        if (mn == MN_JSL) begin npush = 3; pushv = { 8'd0, pbr, pc + 16'd3 }; end
        case (am)
          AM_a:  o_pc = o[15:0];
          AM_al: begin o_pc = o[15:0]; o_pbr = o[23:16]; end
          AM_ai, AM_ail: begin                                  // pointer in bank 0
              ra[24 * 3 +: 24] = { 8'd0, o[15:0] };
              ra[24 * 4 +: 24] = { 8'd0, o[15:0] + 16'd1 };
              nr = 5; o_pc = rd[39:24];
              if (am == AM_ail) begin
                ra[24 * 5 +: 24] = { 8'd0, o[15:0] + 16'd2 };
                nr = 6; o_pbr = rd[47:40];
              end
            end
          default: begin                                        // (a,x): in the program bank
              ra[24 * 3 +: 24] = { pbr, o[15:0] + xi[15:0] };
              ra[24 * 4 +: 24] = { pbr, o[15:0] + xi[15:0] + 16'd1 };
              nr = 5; o_pc = rd[39:24];
            end
        endcase
      end
    // flags
    MN_CLC: o_p[0] = 0;
    MN_SEC: o_p[0] = 1;
    MN_CLI: o_p[2] = 0;
    MN_SEI: o_p[2] = 1;
    MN_CLD: o_p[3] = 0;
    MN_SED: o_p[3] = 1;
    MN_CLV: o_p[6] = 0;
    MN_REP: o_p = (p & ~o[7:0]) | (emu ? 8'h30 : 8'h00);
    MN_SEP: o_p = p | o[7:0];
    // R23, R24. FB = XCE: C <-> E8, in all modes (data sheet Table 6-4).
    // 42 FB = XFE: C <-> E8 and V <-> E16, in all modes. 42 with another byte:
    // 2-byte NOP. The second byte is read in each case.
    MN_XCE, MN_WDM:
      if (mn == MN_XCE || o[7:0] == 8'hfb) begin
        o_e8 = p[0]; o_p[0] = e8;
        if (mn == MN_WDM) begin o_e16 = p[6]; o_p[6] = e16; end
        if (o_e8 && o_e16) begin o_p[5:4] = 2'b11; o_s[15:8] = 8'h01; end
      end
    default: ;                                                  // NOP WAI STP
  endcase

  // ---- BRK, COP, IRQ and NMI (R21) ----
  if (kind != 0 || mn == MN_BRK || mn == MN_COP) begin
    // The signature byte is skipped. The core does not read it.
    if (kind == 0) nr = 1;
    npush = emu ? 3 : 4;
    pushv = { pbr, kind != 0 ? pc : pc + 16'd2,
              !emu ? p : kind != 0 ? (p & 8'hcf) | 8'h20 : p | 8'h30 };
    o_p[2] = 1; o_p[3] = 0; o_pbr = 0;
    ptr = { 8'd0, emu ? 12'hfff : e16 ? 12'hffe : 12'hffd,
            kind == 2 ? 4'ha : kind == 1 ? 4'he :
            mn == MN_COP ? 4'h4 : emu ? 4'he : 4'h6 };
    nrb = nr;
    ra[24 * nr +: 24] = ptr;
    ra[24 * (nr + 1) +: 24] = ptr + 24'd1;
    o_pc = kind == 0 ? rd[23:8] : rd[15:0];
    nr = nr + 2;
  end

  // ---- stack traffic ----
  // In emulation the 6502 instructions and the interrupts stay in page 1. The
  // instructions that are new on the 65816 leave it (data sheet 8.1), and S is
  // in page 1 again at the end.
  wide = kind == 0 && (mn == MN_JSL || mn == MN_RTL || mn == MN_PHD || mn == MN_PLD || mn == MN_PLB ||
                       mn == MN_PEA || mn == MN_PEI || mn == MN_PER || (mn == MN_JSR && am == AM_aix));
  for (i = 0; i < 4; i = i + 1)
    if (i < npush) begin                                        // high byte first
      wa[24 * i +: 24] = { 8'd0, pushaddr(s, i[2:0]) };
      wd[8 * i +: 8] = pushv >> (8 * (npush - 1 - i));
    end
  if (npush != 0) begin nw = npush; o_s = pushaddr(s, npush); end

  if (npull != 0) begin                                         // low byte first
    for (i = 0; i < 4; i = i + 1)
      if (i < npull) ra[24 * (1 + i) +: 24] = { 8'd0, pulladdr(s, i[2:0] + 3'd1) };
    nr = 1 + npull;
    o_s = pulladdr(s, npull);
    pullv = rd[39:8] & mask(npull == 3 ? 3'd4 : npull);
    case (mn)
      MN_PLA: begin o_a = put(a, pullv, wm); o_p = nz(p, pullv, wm); end
      MN_PLX: begin o_x = put(x, pullv, wx); o_p = nz(p, pullv, wx); end
      MN_PLY: begin o_y = put(y, pullv, wx); o_p = nz(p, pullv, wx); end
      MN_PLB: begin o_dbr = pullv[7:0]; o_p = nz(p, pullv, 1); end
      MN_PLD: begin o_d = pullv[15:0]; o_p = nz(p, pullv, 2); end
      MN_PLP: o_p = pullv[7:0] | (emu ? 8'h30 : 8'h00);
      MN_RTS: o_pc = pullv[15:0] + 16'd1;
      MN_RTL: begin o_pc = pullv[15:0] + 16'd1; o_pbr = pullv[23:16]; end
      default: begin                                            // RTI
          o_p = pullv[7:0] | (emu ? 8'h30 : 8'h00);
          o_pc = pullv[23:8];
          if (!emu) o_pbr = pullv[31:24];
        end
    endcase
  end

  if ((npush != 0 || npull != 0) && emu) o_s[15:8] = 8'h01;

  // ---- writes to the operand ----
  // A store writes the low byte first. Read-modify-write writes the highest byte
  // first (data sheet Table 6-5, rows 2b, 4b, 10b and 12b: "Bytes 3-1", then
  // "Byte 0"). The table has one line for bytes 3-1: it does not say more about
  // their order, so 3, 2, 1 is this project's reading of it.
  if (kind == 0 && writes) begin
    for (i = 0; i < 4; i = i + 1)
      if (i < w) begin
        k = reads ? w - 1 - i : i;
        wa[24 * i +: 24] = bank0 ? { 8'd0, ea[15:0] + k[15:0] } : ea + k[23:0];
        wd[8 * i +: 8] = r >> (8 * k);
      end
    nw = w;
  end
  if (nrb == 0 && kind == 0) nrb = nr;

  // An IRQ is masked while I = 1. A change of I by CLI, SEI, PLP, REP or SEP
  // counts one instruction later; any other change counts at once (RTI, BRK,
  // COP, IRQ and NMI entry), as on the 6502 and 65816.
  o_mask = o_p[2];
  if (kind == 0 && (mn == MN_CLI || mn == MN_SEI || mn == MN_PLP || mn == MN_REP || mn == MN_SEP))
    o_mask = p[2];

  // R2: an instruction that ends with an 8-bit index clears the high bytes.
  if (o_p[4]) begin o_x[31:8] = 0; o_y[31:8] = 0; end
  // A 65816 has 16-bit X and Y: bits 31:16 are 0 all the time in its mode.
  if (o_e16) begin o_x[31:16] = 0; o_y[31:16] = 0; end
end

endmodule
