// W65C832 FPGA Soft Processor
// License: MIT
//
// Math unit: a small fixed point calculator beside the CPU. It has 32 registers of 32 bits, a sum
// of 64 bits, and a memory for programs of its own. The CPU writes numbers, starts a program, and
// reads the results. While a program runs, the CPU can do other work.
//
//   address   read                              write
//   0 to 3    DATA: register RP, low byte       DATA: byte 3 stores register WP, WP + 1
//             first. Byte 3: RP + 1
//   4 to 7    STATUS, the same at 4 addresses   only 4: 1 in bit 7 is STOP, 1 in bit 6, 2 or 1
//             7 BUSY, 6 DONE, 2 OVERFLOW,       sets that bit to 0
//             1 ERROR, 0 FLAG
//   8         CONTROL, as written               7 automatic start, 6 page (1 = library),
//                                               5 interrupt on, 4:0 LAST
//   9         REG: WP                           sets WP and RP
//   10, 11    no meaning                        START, START_LIB: starts the program at this
//                                               address of the user page or of the library
//   12        AUTO_PC                           address of the automatic start
//   13        PROGRAM: next byte of the page    PROGRAM: next byte, always of the user page
//             in CONTROL
//   14        no meaning                        PADDR: word address for PROGRAM
//   15        ID: 0x31                          nothing
//
// - STATUS and ID never wait. For all other accesses halt is 1 until the program has ended. The
//   access is then done in the third clock after it.
// - One access has one effect, also if it lasts longer than the CPU needs.
// - Automatic start: the write of register LAST starts the program, and WP goes to 0.
// - A start sets DONE to 0. The end of a program sets it to 1, STOP does not. If the unit sets
//   DONE, OVERFLOW or ERROR in the clock in which the CPU sets it to 0, it is 1. STOP wins.
// - irq is 1 while DONE and "interrupt on" are 1.
// - reset stops the program and sets all to 0, but not the 32 registers and not the memory.
// - DATA and PROGRAM share the place for the low bytes: do not mix them inside of one number.
//
// Timing of data_out: it is the byte of address in the same clock. It is right in the first clock
// of an access without halt, or in the last clock before halt ends. So store it in each clock of
// the access, as peripherals.v does, and use the stored byte in the first clock without halt.
//
// The operations, their exact rules and their clocks are in tangnano20k/tb/math_model.py.
// tangnano20k/tools/math_asm.py makes the programs, and the two files with the library.
module math_unit
#(
  parameter PROGRAM_FILE = "math_program.txt",  // only for the simulation
  // Clocks from the registers a and b through the multiplier blocks to product, 2 or more.
  // nextpnr does not check the time of this path.
  parameter MUL_CLOCKS = 3,
  parameter TIME_BITS = 20,                     // a program can use 2^TIME_BITS clocks, less 1
  // 1: the decoding of address for halt has a register. halt is then 0 in the first clock of an
  // access and the same in all others. The CPU does not look at it in the first clock of an I/O
  // access. address must not change in an access. For 67.5 MHz.
  parameter HALT_REGISTER = 0
)
(
  input            clk,
  input            reset,
  input            enable,
  input            write_enable,
  input      [3:0] address,
  input      [7:0] data_in,
  output reg [7:0] data_out,
  output           halt,
  output           irq
);

localparam DATA_3 = 3, STATUS = 4, CONTROL = 8, REG = 9, AUTO_PC = 12, PROGRAM = 13, PADDR = 14, ID = 15;

localparam END = 0, MUL = 1, ADD = 2, SUB = 3, CMP = 4, MACC = 5, MOV = 6, RND = 7, SHR = 8, SHL = 9,
           LOOP = 10, BF = 11, JMP = 12, CNT = 13, MULU = 14, LDC = 15, AND = 16, OR = 17, EOR = 18,
           ABS = 19, MIN = 20, MAX = 21, CLZ = 22, SHRV = 23, SHLV = 24, BNF = 25, CAL = 28, RET = 29;

// The unit reads the next word while it calculates. Only a jump and LDC go back to FETCH_LOW.
localparam IDLE = 0, FETCH_LOW = 1, FETCH_HIGH = 2, READ = 3, RUN = 4, STORE = 5;
reg [2:0] state = IDLE;
wire busy = state != IDLE;

// ---- bus ----

reg       auto_on = 0, auto_page = 0, irq_on = 0;
reg [4:0] last = 0;
reg [7:0] auto_pc = 0;
reg [4:0] wp = 0, rp = 0;
reg [7:0] paddr = 0;
reg [1:0] pbyte = 0;
reg [23:0] low = 0;                 // the first 3 bytes of DATA or PROGRAM
reg       done = 0, overflow = 0, error = 0, flag = 0;

// After a program it takes two clocks until the byte of the program memory is there.
reg [1:0] busy_last = 0;
reg       taken = 0;                // this access has had its effect
wire idle = !busy && busy_last == 0;
wire never_waits = address[3:2] == 1 || address == ID;
wire act = enable && !taken && (never_waits || idle);
wire put = act && write_enable;
reg can_wait = 0;                   // for HALT_REGISTER: the access can wait, one clock later
always @(posedge clk) can_wait <= enable && !never_waits;
assign halt = enable && !taken && (HALT_REGISTER ? can_wait : !never_waits) && !idle;
assign irq = done && irq_on;

wire put_register = put && address == DATA_3;
wire put_program  = put && address == PROGRAM;
wire clear        = put && address == STATUS;
wire stop         = clear && data_in[7];
wire start_auto   = put_register && auto_on && wp == last;
wire start        = start_auto || put && address[3:1] == 5;

// ---- program memory ----

// One block RAM of 1024 x 16 bits with one port. 512 words, the low half first. Words 0 to 255 are
// the user page, 256 to 511 the library. The rules for this block: docs/fpga-memory.md.
reg  [8:0] pc = 0;
wire [8:0] pc_next = pc + 1'd1;
wire       program_write = put_program && pbyte[0];
wire       page = auto_page && !write_enable;
wire [9:0] program_address = !busy         ? { page, paddr, pbyte[1] } :
                             state == READ ? { pc_next, 1'b0 } : { pc, state != FETCH_LOW };
wire [15:0] program_in = { data_in, pbyte[1] ? low[23:16] : low[7:0] };

// yosys sets SYNTHESIS. The primitive is necessary: from the plain memory yosys makes byte enables
// that are not constant, and tb/check_netlist.py does not allow them.
`ifdef SYNTHESIS
wire [15:0] half, not_used;
SP #(
`include "math_init.vh"
  .BIT_WIDTH (16), .READ_MODE (1'b0), .WRITE_MODE (2'b10), .BLK_SEL (3'b000), .RESET_MODE ("SYNC")
) code (
  .CLK (clk), .CE (1'b1), .OCE (1'b1), .RESET (1'b0), .BLKSEL (3'b000), .WRE (program_write),
  .AD ({ program_address, 4'b0011 }), .DI ({ 16'd0, program_in }), .DO ({ not_used, half })
);
`else
reg [15:0] code [1023:0];
reg [15:0] half = 0;
initial $readmemh(PROGRAM_FILE, code);
always @(posedge clk) begin
  half <= code[program_address];
  if (program_write) code[program_address] <= program_in;
end
`endif

// word is complete in READ. For LDC, the word after it is complete in STORE.
reg        half_is_low = 0;
reg [15:0] low_half = 0;
wire [31:0] word = { half, low_half };
always @(posedge clk) begin
  half_is_low <= !program_address[0];
  if (half_is_low) low_half <= half;
end

// ---- registers ----

reg [25:0] now = 0;                 // the word of the operation in RUN and STORE
wire [4:0] op = now[4:0];
reg [31:0] result = 0;
wire put_result = state == STORE && op != CMP && op != MACC;

reg [31:0] registers [31:0];
integer n;
initial for (n = 0; n < 32; n = n + 1) registers[n] = 0;
always @(posedge clk)
  if (put_register || put_result)
    registers[put_register ? wp : now[9:5]] <= put_register ? { data_in, low } : op == LDC ? word : result;

wire [31:0] read_a = registers[busy ? word[14:10] : rp];
wire [31:0] read_b = registers[word[19:15]];

// ---- calculation ----

// a, b and now change only at the end of READ.
reg  [31:0] a = 0, b = 0;
wire        with_sign = op != MULU;
wire [65:0] times = $signed({ with_sign && a[31], a }) * $signed({ with_sign && b[31], b });
reg  [63:0] product = 0;
reg  [63:0] sum = 0;

wire multiplies = op == MUL || op == MULU || op == MACC;
reg [$clog2(MUL_CLOCKS + 1) - 1:0] wait_clocks = 0;     // clocks of RUN after this one
always @(posedge clk) if (state == RUN && multiplies && wait_clocks == 1) product <= times[63:0];

// One shifter to the right for all. A << n is { 0, A, 31 zeros } >> (31 - n). The distance has a
// register: with it in the same clock, the way from b to result was the slowest of the design.
wire        left = op == SHL || op == SHLV;
wire        by_register = op == SHRV || op == SHLV;
wire [4:0]  small_distance = by_register ? b[4:0] - now[24:20] : now[24:20];
reg  [5:0]  distance = 0;
always @(posedge clk)
  distance <= op == MUL || op == MULU || op == RND ? now[25:20] : { 1'b0, left ? ~small_distance : small_distance };
wire [63:0] from = op == MUL || op == MULU ? product : op == RND ? sum :
                   left ? { 1'b0, a, 31'd0 } : { { 32{ a[31] } }, a };
wire [63:0] moved = $signed({ with_sign && from[63], from }) >>> distance;

reg [5:0] zeros;                    // at the top of a
integer k;
always @* begin
  zeros = 32;
  for (k = 0; k < 32; k = k + 1) if (a[k]) zeros = 31 - k;
end

wire less = $signed(a) < $signed(b);
reg [31:0] high = 0;                // the bits of moved that result does not have
always @(posedge clk) begin
  high <= moved[63:32];
  case (op)
    ADD:     result <= a + b;
    SUB:     result <= a - b;
    CMP:     result <= less;
    MOV:     result <= b;
    AND:     result <= a & b;
    OR:      result <= a | b;
    EOR:     result <= a ^ b;
    ABS:     result <= a[31] ? -a : a;
    MIN:     result <= less ? a : b;
    MAX:     result <= less ? b : a;
    CLZ:     result <= zeros;
    default: result <= moved[31:0];
  endcase
end
wire too_large = (op == MUL || op == MULU || op == RND) && high != { 32{ with_sign && result[31] } };

// ---- control ----

reg  [8:0] count = 0;               // of LOOP
reg  [8:0] back = 0;                // return address of CAL
reg  [TIME_BITS-1:0] clocks = 0;    // of this program, before this clock
wire late  = busy && &clocks;
wire wrong = state == READ && word[4:3] == 3 && word[1];        // operation 26, 27, 30 or 31

always @(posedge clk) begin
  busy_last <= { busy_last[0], busy };
  taken <= enable && (taken || act);
  clocks <= busy ? clocks + 1'd1 : 0;

  if (act && !write_enable) begin
    if (address == DATA_3)  rp <= rp + 1'd1;
    if (address == PROGRAM) { paddr, pbyte } <= { paddr, pbyte } + 1'd1;
  end
  if (put)
    case (address)
      DATA_3:  wp <= start_auto ? 5'd0 : wp + 1'd1;
      CONTROL: { auto_on, auto_page, irq_on, last } <= data_in;
      REG:     begin wp <= data_in[4:0]; rp <= data_in[4:0]; end
      AUTO_PC: auto_pc <= data_in;
      PROGRAM: { paddr, pbyte } <= { paddr, pbyte } + 1'd1;
      PADDR:   { paddr, pbyte } <= { data_in, 2'd0 };
    endcase
  if (put && address[3:2] == 0 || put_program)
    case (put_program ? pbyte : address[1:0])
      0: low[7:0]   <= data_in;
      1: low[15:8]  <= data_in;
      2: low[23:16] <= data_in;
    endcase
  if (clear && data_in[6]) done <= 0;
  if (clear && data_in[2]) overflow <= 0;
  if (clear && data_in[1]) error <= 0;

  case (state)
    FETCH_LOW:  state <= FETCH_HIGH;
    FETCH_HIGH: state <= READ;
    READ: begin
      now <= word[25:0];
      a <= read_a;
      b <= read_b;
      pc <= pc_next;
      state <= FETCH_HIGH;
      wait_clocks <= 0;
      case (word[4:0])
        END:  begin rp <= word[9:5]; done <= 1; state <= IDLE; end
        CNT:  count <= word[28:20];
        LOOP: begin
          count <= count - 1'd1;
          if (count != 1) begin pc <= word[28:20]; state <= FETCH_LOW; end
        end
        BF:   if (flag)  begin pc <= word[28:20]; state <= FETCH_LOW; end
        BNF:  if (!flag) begin pc <= word[28:20]; state <= FETCH_LOW; end
        JMP:  begin pc <= word[28:20]; state <= FETCH_LOW; end
        CAL:  begin back <= pc_next; pc <= word[28:20]; state <= FETCH_LOW; end
        RET:  begin pc <= back; state <= FETCH_LOW; end
        MUL, MULU, MACC:            begin wait_clocks <= MUL_CLOCKS; state <= RUN; end
        RND, SHR, SHL, SHRV, SHLV:  begin wait_clocks <= 1; state <= RUN; end
        default: state <= RUN;
      endcase
    end
    RUN: begin
      wait_clocks <= wait_clocks - 1'd1;
      if (wait_clocks == 0) state <= STORE;
    end
    STORE: begin
      if (op == CMP) flag <= result[0];
      if (op == MACC) sum <= sum + product;
      if (op == RND) sum <= 0;
      if (too_large && !stop) overflow <= 1;
      state <= READ;
      if (op == LDC) begin pc <= pc_next; state <= FETCH_LOW; end
    end
  endcase

  if (start) begin
    pc <= start_auto ? { auto_page, auto_pc } : { address[0], data_in };
    sum <= 0;
    flag <= 0;
    count <= 0;
    back <= 0;
    done <= 0;
    state <= FETCH_LOW;
  end
  if (stop) begin
    done <= 0;
    state <= IDLE;
  end else if (late || wrong) begin
    error <= 1;
    done <= 1;
    state <= IDLE;
  end
  if (reset) begin
    { auto_on, auto_page, irq_on, last } <= 0;
    auto_pc <= 0;
    wp <= 0;
    rp <= 0;
    paddr <= 0;
    pbyte <= 0;
    { done, overflow, error, flag } <= 0;
    state <= IDLE;
  end
end

always @*
  case (address)
    4, 5, 6, 7: data_out = { busy, done, 3'd0, overflow, error, flag };
    CONTROL:    data_out = { auto_on, auto_page, irq_on, last };
    REG:        data_out = wp;
    AUTO_PC:    data_out = auto_pc;
    PROGRAM:    data_out = pbyte[0] ? half[15:8] : half[7:0];
    ID:         data_out = 8'h31;
    default:    data_out = read_a[8 * address[1:0] +: 8];
  endcase

endmodule
