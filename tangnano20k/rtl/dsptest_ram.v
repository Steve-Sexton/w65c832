// The RAM part of the test design dsptest. Four one port block RAMs (SP, 1024 x 16 bits, write
// mode 2, byte enables constant 1) get addresses in the order of the math unit. The output is
// compared in each clock, but not in the clock after a write: the math unit must not use it then.
//
// The memory is the program of the math unit: 512 words of 32 bits, two halves each. Words 0 to 255
// change in each round. Words 256 to 511 (the library) keep the bits of the bitstream.
// One round:
//   LOAD    4 bytes for each word, one byte in 2 to 5 clocks. Byte 1 and byte 3 write a half. After
//           the write of a half the address goes to the next half. The address in the clocks without
//           a write changes from round to round:
//             0  the half that is written next (math unit, CONTROL bit 6 = 0)
//             1  the same half of the library. Address bit 9 changes in the clock of the write, and
//                back after it (math unit, CONTROL bit 6 = 1)
//             2  any half
//             3  the half that is written next, with one address bit changed
//           So a write that changes the word of the clock before is found too
//   FETCH0, FETCH1, READ, RUN, WAIT   the states of the math unit, with jumps to any word
//   VERIFY  all 1024 halves, one in each clock. This finds a write that changed another address
module dsptest_ram
(
  input                      clk,
  input                      clear,         // counters to 0
  input                      look,          // one VERIFY, no write
  input                      go,            // rounds until this is 0. The last round ends as always
  input                      plant,         // change one bit in 64 reads of each VERIFY
  output                     idle,
  output reg          [31:0] accesses = 0,  // of each block: one in each clock
  output reg          [31:0] writes = 0,
  output reg          [15:0] round = 0,     // number of the content of words 0 to 255
  output reg          [63:0] signature = 0, // of the last VERIFY: 32 bits for each pair of blocks
  output             [127:0] wrong          // wrong bytes of each block
);

localparam BLOCKS = 4;
localparam IDLE = 0, VERIFY = 1, LOAD = 2, FETCH0 = 3, FETCH1 = 4, READ = 5, RUN = 6, WAIT = 7;

// The content. Each address has another value. Round 0 is the content of the bitstream.
// tools/dsptest_board.py has the same function in Python.
function [15:0] content(input [9:0] address, input [15:0] number);
  content = { address, 6'd0 } ^ { 3'd0, address, 3'd0 } ^ { 6'd0, address } ^ 16'hA5C3
            ^ (address[9] ? 16'd0 : {16{number[0]}} ^ { number[8:1], number[8:1] });
endfunction

function [15:0] of_block(input [1:0] k);
  of_block = { k, k, k, k, k, k, k, k };
endfunction

function [255:0] image(input [1:0] k, input [5:0] row);
  integer n;
  for (n = 0; n < 16; n = n + 1) image[n * 16 +: 16] = content({ row, 4'd0 } + n, 16'd0) ^ of_block(k);
endfunction

reg  [2:0] state = IDLE;
reg  [8:0] pc = 0;
reg  [9:0] count = 0;
reg  [7:0] paddr = 0;
reg  [1:0] pbyte = 0;
reg  [2:0] gap = 0;
reg [11:0] time_left = 0;
reg  [2:0] work = 0;
reg [31:0] random = 32'h1D872B41;   // xorshift32
wire [31:0] random_1 = random ^ (random << 13);
wire [31:0] random_2 = random_1 ^ (random_1 >> 17);

assign idle = state == IDLE;
wire [8:0]  pc_next = pc + 1'd1;
wire        strobe = state == LOAD && gap == 0;
wire        write = strobe && pbyte[0];
wire [15:0] round_next = round + 1'd1;
wire  [9:0] target = { 1'b0, paddr, pbyte[1] };
reg   [9:0] address, address_load;
always @*
  if (write) address_load = target;
  else case (round[1:0])
    0: address_load = target;
    1: address_load = target ^ 10'h200;
    2: address_load = random[24:15];
    3: address_load = target ^ (10'd1 << random[28:25]);     // 10 to 15: no change
  endcase
always @*
  case (state)
    VERIFY:  address = count;
    FETCH0:  address = { pc, 1'b0 };
    READ:    address = { pc_next, 1'b0 };
    FETCH1, RUN, WAIT: address = { pc, 1'b1 };
    default: address = address_load;
  endcase
wire [15:0] data_in = content(address, round_next);

always @(posedge clk) begin
  random <= random_2 ^ (random_2 << 5);
  time_left <= time_left - (time_left != 0);
  case (state)
    IDLE: begin
      count <= 0;
      if (go) state <= LOAD;
      else if (look) state <= VERIFY;
    end
    VERIFY: begin
      count <= count + 1'd1;
      if (&count) state <= go ? LOAD : IDLE;
    end
    LOAD: begin
      gap <= strobe ? { 1'b0, round[3:2] } + 1'd1 : gap - 1'd1;
      if (strobe) { paddr, pbyte } <= { paddr, pbyte } + 1'd1;
      if (strobe && (&{ paddr, pbyte })) begin
        round <= round_next;
        pc <= 0;
        time_left <= 12'hFFF;
        state <= FETCH0;
      end
    end
    FETCH0: state <= FETCH1;
    FETCH1: state <= READ;
    READ: begin
      pc <= pc_next;
      work <= random[5:3];
      if (time_left == 0) state <= VERIFY;
      else if (random[2:0] == 0) begin pc <= random[14:6]; state <= FETCH0; end
      else state <= random[2:0] == 1 ? FETCH1 : RUN;
    end
    RUN: state <= WAIT;
    WAIT: begin
      work <= work - 1'd1;
      if (work == 0) state <= READ;
    end
  endcase

  if (clear) begin
    accesses <= 0;
    writes <= 0;
  end else begin
    accesses <= accesses + (state != IDLE);
    writes <= writes + write;
  end
end

// ---- what the output must be: address and round of the clock before, then one more register ----
reg  [9:0] address_1 = 0;
reg [15:0] round_1 = 0, right_2 = 0;
reg        written_1 = 0;           // LOAD wrote this half before: it has the content of the next round
reg        valid_1 = 0, valid_2 = 0, verify_1 = 0, verify_2 = 0, first_2 = 0;
reg  [3:0] plant_bit = 0;
reg  [3:0] plant_block = 0;
always @(posedge clk) begin
  address_1 <= address;
  round_1 <= round;
  written_1 <= state == LOAD && address < target;
  valid_1 <= state != IDLE && !write;
  verify_1 <= state == VERIFY;
  right_2 <= content(address_1, round_1 + written_1);
  valid_2 <= valid_1;
  verify_2 <= verify_1;
  first_2 <= address_1 == 0;
  plant_bit <= address_1[3:0];
  plant_block <= plant && verify_1 && address_1[9:6] == 0 ? 4'd1 << address_1[5:4] : 4'd0;
end

wire [63:0] seen;
genvar k;
generate
  for (k = 0; k < BLOCKS; k = k + 1) begin : block
    wire [31:0] out;
    SP #(
      .INIT_RAM_00 (image(k, 6'h00)), .INIT_RAM_01 (image(k, 6'h01)), .INIT_RAM_02 (image(k, 6'h02)), .INIT_RAM_03 (image(k, 6'h03)),
      .INIT_RAM_04 (image(k, 6'h04)), .INIT_RAM_05 (image(k, 6'h05)), .INIT_RAM_06 (image(k, 6'h06)), .INIT_RAM_07 (image(k, 6'h07)),
      .INIT_RAM_08 (image(k, 6'h08)), .INIT_RAM_09 (image(k, 6'h09)), .INIT_RAM_0A (image(k, 6'h0A)), .INIT_RAM_0B (image(k, 6'h0B)),
      .INIT_RAM_0C (image(k, 6'h0C)), .INIT_RAM_0D (image(k, 6'h0D)), .INIT_RAM_0E (image(k, 6'h0E)), .INIT_RAM_0F (image(k, 6'h0F)),
      .INIT_RAM_10 (image(k, 6'h10)), .INIT_RAM_11 (image(k, 6'h11)), .INIT_RAM_12 (image(k, 6'h12)), .INIT_RAM_13 (image(k, 6'h13)),
      .INIT_RAM_14 (image(k, 6'h14)), .INIT_RAM_15 (image(k, 6'h15)), .INIT_RAM_16 (image(k, 6'h16)), .INIT_RAM_17 (image(k, 6'h17)),
      .INIT_RAM_18 (image(k, 6'h18)), .INIT_RAM_19 (image(k, 6'h19)), .INIT_RAM_1A (image(k, 6'h1A)), .INIT_RAM_1B (image(k, 6'h1B)),
      .INIT_RAM_1C (image(k, 6'h1C)), .INIT_RAM_1D (image(k, 6'h1D)), .INIT_RAM_1E (image(k, 6'h1E)), .INIT_RAM_1F (image(k, 6'h1F)),
      .INIT_RAM_20 (image(k, 6'h20)), .INIT_RAM_21 (image(k, 6'h21)), .INIT_RAM_22 (image(k, 6'h22)), .INIT_RAM_23 (image(k, 6'h23)),
      .INIT_RAM_24 (image(k, 6'h24)), .INIT_RAM_25 (image(k, 6'h25)), .INIT_RAM_26 (image(k, 6'h26)), .INIT_RAM_27 (image(k, 6'h27)),
      .INIT_RAM_28 (image(k, 6'h28)), .INIT_RAM_29 (image(k, 6'h29)), .INIT_RAM_2A (image(k, 6'h2A)), .INIT_RAM_2B (image(k, 6'h2B)),
      .INIT_RAM_2C (image(k, 6'h2C)), .INIT_RAM_2D (image(k, 6'h2D)), .INIT_RAM_2E (image(k, 6'h2E)), .INIT_RAM_2F (image(k, 6'h2F)),
      .INIT_RAM_30 (image(k, 6'h30)), .INIT_RAM_31 (image(k, 6'h31)), .INIT_RAM_32 (image(k, 6'h32)), .INIT_RAM_33 (image(k, 6'h33)),
      .INIT_RAM_34 (image(k, 6'h34)), .INIT_RAM_35 (image(k, 6'h35)), .INIT_RAM_36 (image(k, 6'h36)), .INIT_RAM_37 (image(k, 6'h37)),
      .INIT_RAM_38 (image(k, 6'h38)), .INIT_RAM_39 (image(k, 6'h39)), .INIT_RAM_3A (image(k, 6'h3A)), .INIT_RAM_3B (image(k, 6'h3B)),
      .INIT_RAM_3C (image(k, 6'h3C)), .INIT_RAM_3D (image(k, 6'h3D)), .INIT_RAM_3E (image(k, 6'h3E)), .INIT_RAM_3F (image(k, 6'h3F)),
      .BIT_WIDTH (16), .READ_MODE (1'b0), .WRITE_MODE (2'b10), .BLK_SEL (3'b000), .RESET_MODE ("SYNC")
    ) ram (
      .CLK (clk), .CE (1'b1), .OCE (1'b1), .RESET (1'b0), .BLKSEL (3'b000), .WRE (write),
      .AD ({ address, 4'b0011 }), .DI ({ 16'd0, data_in ^ of_block(k) }), .DO (out)
    );
    reg [15:0] out_2 = 0, differs = 0;
    reg        valid_3 = 0;
    reg  [1:0] bad = 0;
    reg [31:0] count_wrong = 0;
    always @(posedge clk) begin
      out_2 <= out[15:0];
      differs <= out_2 ^ right_2 ^ of_block(k) ^ (plant_block[k] ? 16'd1 << plant_bit : 16'd0);
      valid_3 <= valid_2;
      bad <= valid_3 ? { differs[15:8] != 0, differs[7:0] != 0 } : 2'd0;
      count_wrong <= clear ? 32'd0 : count_wrong + bad[0] + bad[1];
    end
    assign seen[k * 16 +: 16] = out_2;
    assign wrong[k * 32 +: 32] = count_wrong;
  end
endgenerate

// Turn left by 1 bit, then add. The sum has carries, so two faults do not hide each other as with EOR.
always @(posedge clk)
  if (verify_2) begin
    signature[63:32] <= (first_2 ? 32'd0 : { signature[62:32], signature[63] }) + seen[63:32];
    signature[31:0]  <= (first_2 ? 32'd0 : { signature[30:0], signature[31] }) + seen[31:0];
  end

endmodule
