// Test design without a CPU for the math unit. It answers two questions on the real chip:
//   dsptest_multiply.v  does a MULT36X36 give the right product after 1, 2 or 3 clocks?
//   dsptest_ram.v       does a one port block RAM keep its data in the access order of the math unit?
//
// It starts alone, 2 seconds after the load, and sends one line for each case, 115200 baud. It needs
// no command. tools/dsptest_board.py loads it, reads the lines and judges them.
//
//   case  multiplier                     RAM
//   0     stands still                   reads the content of the bitstream
//   1     3 clocks, planted differences  rounds, planted differences. This case must count them all
//   2     stands still                   rounds
//   3     3 clocks                       rounds
//   4     2 clocks                       rounds
//   5     1 clock                        rounds
//
// One line: D, 32 numbers of 8 hex digits, CR LF. The numbers are in the list `words` below.
//
// Clocks: clk is the crystal, 27 MHz. The serial port and the LEDs use it. clk_test is the clock of
// the test, from the PLL. build.py makes one file for each clock. Only the PLL is different in them:
// placement and wires are the same. So nothing here may depend on a number for clk_test.
//
// LEDs, on: 0 blinks while the test clock runs, 1 all cases ended, 2 a product was wrong with 3 clocks,
// 3 with 2 clocks, 4 with 1 clock, 5 a RAM byte was wrong, or case 1 did not find a planted difference.
// Color LED: blue = works. At the end green, or red if one of the LEDs 2, 3 or 5 is on.
module dsptest_top
#(
  parameter PAIRS   = 28,           // 2^PAIRS products of each block in case 3 to 5
  parameter PLANT   = 10,           // case 1: 2^(PLANT + 10) products of each block
  parameter ALONE   = 27,           // case 2: 2^ALONE clocks
  parameter TICK    = 2700000,      // clocks of clk in which the test clocks are counted: 0.1 s
  parameter START   = 54000000,     // clocks of clk before case 0
  parameter BIT_CLKS = 234          // 27 MHz / 115200
)
(
  input        clk,
  output [5:0] led_n,
  output       uart_tx,
  output       rgb_led
);

localparam BLOCKS = 12, CASES = 6;

wire clk_test, reset;
cpu_clock #(.CLOCK (67500000)) cpu_clock_0(.clk_27 (clk), .clk (clk_test), .reset (reset));

// ---- signals between the clocks: each goes through two flip-flops ----
reg        awake = 0, tick = 0, sent = 0;               // of clk
reg        finished = 0;                                // of clk_test: changes when a case ends
reg  [1:0] awake_sync = 0, sent_sync = 0, finished_sync = 0;
reg  [2:0] tick_sync = 0;

// ---- the cases ----
localparam BEGIN = 0, CLEAR = 1, WORK = 2, FLUSH = 3, REPORT = 4, END = 5;
reg  [2:0] state = BEGIN;
reg  [2:0] number = 0;
reg  [7:0] pause = 0;
reg [27:0] timer = 0;
reg        multiply = 0, ram_go = 0, ram_look = 0, clear = 1, plant = 0;
reg  [1:0] clocks = 3;
reg [28:0] count = 0;

wire               multiply_done, ram_idle;
wire        [28:0] pairs;
wire        [63:0] sum, wrong_bits, signature;
wire        [95:0] wrong_kind;
wire [BLOCKS*32-1:0] wrong;
wire        [31:0] accesses, writes;
wire        [15:0] round;
wire       [127:0] wrong_ram;

dsptest_multiply #(.BLOCKS (BLOCKS), .PLANT (PLANT)) multiply_0(
  .clk (clk_test), .clear (clear), .clocks (clocks), .run (multiply), .plant (plant), .count (count), .done (multiply_done),
  .pairs (pairs), .sum (sum), .wrong_bits (wrong_bits), .wrong_kind (wrong_kind), .wrong (wrong));

dsptest_ram ram_0(
  .clk (clk_test), .clear (clear), .look (ram_look), .go (ram_go), .plant (plant), .idle (ram_idle),
  .accesses (accesses), .writes (writes), .round (round), .signature (signature), .wrong (wrong_ram));

reg [27:0] speed_count = 0, speed = 0;
reg  [2:0] led_wrong = 0;           // products, with 1, 2 and 3 clocks
reg        led_other = 0, all_done = 0;
reg [24:0] blink = 0;

always @(posedge clk_test) begin
  awake_sync <= { awake_sync[0], awake };
  sent_sync <= { sent_sync[0], sent };
  tick_sync <= { tick_sync[1:0], tick };
  blink <= blink + 1'd1;

  speed_count <= speed_count + 1'd1;
  if (tick_sync[2] != tick_sync[1]) begin
    if (state != REPORT) speed <= speed_count;      // the line has it
    speed_count <= 1;
  end

  pause <= pause + 1'd1;
  case (state)
    BEGIN: if (awake_sync[1]) state <= CLEAR;
    CLEAR: begin                    // 256 clocks with everything at rest
      clear <= 1;
      clocks <= number == 5 ? 2'd1 : number == 4 ? 2'd2 : 2'd3;
      count <= number == 1 ? 29'd1 << (PLANT + 10) : 29'd1 << PAIRS;
      plant <= number == 1;
      timer <= 0;
      if (&pause) begin
        clear <= 0;
        multiply <= number != 0 && number != 2;
        ram_go <= number != 0;
        ram_look <= number == 0;
        state <= WORK;
      end
    end
    WORK: begin
      timer <= timer + 1'd1;
      ram_look <= 0;
      if (number == 0 ? timer[11] : number == 2 ? timer[ALONE] : multiply_done) begin
        multiply <= 0;
        ram_go <= 0;
        pause <= 0;
        state <= FLUSH;
      end
    end
    FLUSH: if (!ram_idle) pause <= 0;               // the RAM ends its round
      else if (&pause) begin
        if (number == 1) led_other <= led_other || !(&wrong_bits) || wrong_ram[31:0] == 0 || wrong_ram[63:32] == 0
                                      || wrong_ram[95:64] == 0 || wrong_ram[127:96] == 0;
        else begin
          led_other <= led_other || wrong_ram != 0;
          if (wrong_bits != 0) led_wrong[clocks - 1] <= 1;
        end
        all_done <= number == CASES - 1;
        finished <= !finished;
        state <= REPORT;
      end
    REPORT: if (sent_sync[1] == finished) begin     // the line is out
      pause <= 0;
      number <= number + 1'd1;
      state <= number == CASES - 1 ? END : CLEAR;
    end
  endcase
  if (reset) begin
    state <= BEGIN;
    number <= 0;
    clear <= 1;
    multiply <= 0;
    ram_go <= 0;
    ram_look <= 0;
    finished <= 0;
    all_done <= 0;
  end
end

// ---- the line ----
wire [1023:0] words;                // all of them stand still while the line goes out
assign words[  0 +: 32] = { 5'd0, number, 6'd0, clocks, 7'd0, plant, 8'd12 };
assign words[ 32 +: 32] = speed;            // clocks of clk_test in TICK clocks of clk
assign words[ 64 +: 32] = pairs;            // products of each block
assign words[ 96 +: 32] = sum[63:32];       // of all right products
assign words[128 +: 32] = sum[31:0];
assign words[160 +: 32] = wrong_bits[63:32];
assign words[192 +: 32] = wrong_bits[31:0];
assign words[224 +: 96] = wrong_kind;       // wrong products: random, worst change, edge values
assign words[320 +: 384] = wrong;           // wrong products of block 0 to 11
assign words[704 +: 32] = accesses;         // of each RAM block
assign words[736 +: 32] = writes;           // of each RAM block
assign words[768 +: 32] = round;
assign words[800 +: 32] = signature[31:0];  // of the last look at all addresses
assign words[832 +: 32] = signature[63:32];
assign words[864 +: 128] = wrong_ram;       // wrong bytes of RAM block 0 to 3

reg [31:0] check = 0;               // the last number: all others with EOR
wire [4:0]  word_number;
wire [31:0] word = &word_number ? check : words[word_number * 32 +: 32];
assign words[992 +: 32] = 0;

reg [25:0] start_count = 0;
reg [21:0] tick_count = 0;
reg  [8:0] place = 0;               // 0: D, then 9 places for each number: a space and 8 digits
reg  [3:0] digit = 0;
reg  [5:0] index = 0;
reg        sending = 0;
reg  [7:0] bit_time = 0;
reg  [3:0] bits = 0;
reg  [8:0] shift = 9'h1FF;
assign word_number = index[4:0];
assign uart_tx = shift[0];

wire [3:0] nibble = word[(8 - digit) * 4 +: 4];
wire [7:0] letter = index == 32 ? (digit == 0 ? 8'h0D : 8'h0A) : digit == 0 ? 8'h20 : nibble < 10 ? 8'h30 + nibble : 8'h37 + nibble;

always @(posedge clk) begin
  finished_sync <= { finished_sync[0], finished };
  if (start_count == START) awake <= 1; else start_count <= start_count + 1'd1;
  tick_count <= tick_count == TICK - 1 ? 22'd0 : tick_count + 1'd1;
  if (tick_count == 0) tick <= !tick;

  if (bits != 0) begin
    bit_time <= bit_time == BIT_CLKS - 1 ? 8'd0 : bit_time + 1'd1;
    if (bit_time == BIT_CLKS - 1) begin
      bits <= bits - 1'd1;
      shift <= { 1'b1, shift[8:1] };
    end
  end else if (!sending) begin
    index <= 0;
    digit <= 0;
    check <= 0;
    if (finished_sync[1] != sent) begin
      sending <= 1;
      shift <= { 8'h44, 1'b0 };     // D
      bits <= 10;
    end
  end else if (index == 32 && digit == 2) begin
    sending <= 0;
    sent <= finished_sync[1];
  end else begin
    shift <= { letter, 1'b0 };
    bits <= 10;
    if (digit == 8) begin
      digit <= 0;
      index <= index + 1'd1;
      check <= check ^ word;
    end else
      digit <= digit + 1'd1;
  end
end

// ---- LEDs ----
wire red = led_wrong[2] || led_wrong[1] || led_other;
assign led_n = ~{ led_other, led_wrong[0], led_wrong[1], led_wrong[2], all_done, blink[24] };
ws2812 ws2812_0(.clk (clk), .rgb (!all_done ? 24'h000010 : red ? 24'h100000 : 24'h001000), .out (rgb_led));

endmodule
