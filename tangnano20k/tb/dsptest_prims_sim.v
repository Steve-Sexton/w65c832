// Models of the two parts that the design dsptest tests: MULT36X36 without its registers, and SP
// (one port block RAM). cells_sim.v of yosys has only empty modules for them. The models can have faults:
//   +delay=<ps>      time of the path through each multiplier block. Default 1000
//   +slow=<block>    only this block has it, the others have 1000. The number counts from 0
//   +fault=<name>    see run_dsptest_tb.py
// The real delay is not known. So a simulation cannot say how many clocks the chip needs.
`timescale 1ps / 1ps

module MULT36X36 (A, B, ASIGN, BSIGN, CE, CLK, RESET, DOUT);
input      [35:0] A, B;
input             ASIGN, BSIGN, CE, CLK, RESET;
output reg [71:0] DOUT;
parameter AREG = 1'b0, BREG = 1'b0, OUT0_REG = 1'b0, OUT1_REG = 1'b0, PIPE_REG = 1'b0, ASIGN_REG = 1'b0, BSIGN_REG = 1'b0;
parameter MULT_RESET_MODE = "SYNC";

integer delay = 1000, slow = -1, number;
reg [8*16-1:0] fault = "";
initial begin
  if (!$value$plusargs("delay=%d", delay)) delay = 1000;
  if (!$value$plusargs("slow=%d", slow)) slow = -1;
  if (!$value$plusargs("fault=%s", fault)) fault = "";
  number = tb_dsptest.multipliers;
  tb_dsptest.multipliers = tb_dsptest.multipliers + 1;
  if (slow >= 0 && slow != number) delay = 1000;
  if (AREG | BREG | OUT0_REG | OUT1_REG | PIPE_REG | ASIGN_REG | BSIGN_REG) begin
    $display("MULT36X36: this model has no registers");
    $finish;
  end
end

wire signed [71:0] a = { {36{ASIGN & A[35]}}, A };
wire signed [71:0] b = { {36{BSIGN & B[35]}}, B };
wire        [71:0] right = a * b;
reg         [71:0] result;
always @* begin
  result = right;
  if (number == 5 && fault == "top_bit") result[63] = 0;
  if (number == 11 && fault == "one_value" && A[31:0] == 32'h80000000 && B[31:0] == 32'h80000000) result[62] = !right[62];
end
// A change goes through also when the next one comes before its end.
always @(result) DOUT <= #(delay) result;
endmodule

module SP (DO, DI, BLKSEL, AD, WRE, CLK, CE, OCE, RESET);
output reg [31:0] DO = 0;
input      [31:0] DI;
input       [2:0] BLKSEL;
input      [13:0] AD;
input             WRE, CLK, CE, OCE, RESET;
parameter READ_MODE = 1'b0, WRITE_MODE = 2'b00, BIT_WIDTH = 32, BLK_SEL = 3'b000, RESET_MODE = "SYNC";
parameter INIT_RAM_00 = 256'd0, INIT_RAM_01 = 256'd0, INIT_RAM_02 = 256'd0, INIT_RAM_03 = 256'd0;
parameter INIT_RAM_04 = 256'd0, INIT_RAM_05 = 256'd0, INIT_RAM_06 = 256'd0, INIT_RAM_07 = 256'd0;
parameter INIT_RAM_08 = 256'd0, INIT_RAM_09 = 256'd0, INIT_RAM_0A = 256'd0, INIT_RAM_0B = 256'd0;
parameter INIT_RAM_0C = 256'd0, INIT_RAM_0D = 256'd0, INIT_RAM_0E = 256'd0, INIT_RAM_0F = 256'd0;
parameter INIT_RAM_10 = 256'd0, INIT_RAM_11 = 256'd0, INIT_RAM_12 = 256'd0, INIT_RAM_13 = 256'd0;
parameter INIT_RAM_14 = 256'd0, INIT_RAM_15 = 256'd0, INIT_RAM_16 = 256'd0, INIT_RAM_17 = 256'd0;
parameter INIT_RAM_18 = 256'd0, INIT_RAM_19 = 256'd0, INIT_RAM_1A = 256'd0, INIT_RAM_1B = 256'd0;
parameter INIT_RAM_1C = 256'd0, INIT_RAM_1D = 256'd0, INIT_RAM_1E = 256'd0, INIT_RAM_1F = 256'd0;
parameter INIT_RAM_20 = 256'd0, INIT_RAM_21 = 256'd0, INIT_RAM_22 = 256'd0, INIT_RAM_23 = 256'd0;
parameter INIT_RAM_24 = 256'd0, INIT_RAM_25 = 256'd0, INIT_RAM_26 = 256'd0, INIT_RAM_27 = 256'd0;
parameter INIT_RAM_28 = 256'd0, INIT_RAM_29 = 256'd0, INIT_RAM_2A = 256'd0, INIT_RAM_2B = 256'd0;
parameter INIT_RAM_2C = 256'd0, INIT_RAM_2D = 256'd0, INIT_RAM_2E = 256'd0, INIT_RAM_2F = 256'd0;
parameter INIT_RAM_30 = 256'd0, INIT_RAM_31 = 256'd0, INIT_RAM_32 = 256'd0, INIT_RAM_33 = 256'd0;
parameter INIT_RAM_34 = 256'd0, INIT_RAM_35 = 256'd0, INIT_RAM_36 = 256'd0, INIT_RAM_37 = 256'd0;
parameter INIT_RAM_38 = 256'd0, INIT_RAM_39 = 256'd0, INIT_RAM_3A = 256'd0, INIT_RAM_3B = 256'd0;
parameter INIT_RAM_3C = 256'd0, INIT_RAM_3D = 256'd0, INIT_RAM_3E = 256'd0, INIT_RAM_3F = 256'd0;

reg [15:0] memory [1023:0];
integer n, number, writes = 0;
reg [9:0] last = 0;
reg       once = 0;
reg [8*16-1:0] fault = "";
initial begin
  for (n = 0; n < 16; n = n + 1) begin memory[0 + n] = INIT_RAM_00[n * 16 +: 16]; memory[16 + n] = INIT_RAM_01[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[32 + n] = INIT_RAM_02[n * 16 +: 16]; memory[48 + n] = INIT_RAM_03[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[64 + n] = INIT_RAM_04[n * 16 +: 16]; memory[80 + n] = INIT_RAM_05[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[96 + n] = INIT_RAM_06[n * 16 +: 16]; memory[112 + n] = INIT_RAM_07[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[128 + n] = INIT_RAM_08[n * 16 +: 16]; memory[144 + n] = INIT_RAM_09[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[160 + n] = INIT_RAM_0A[n * 16 +: 16]; memory[176 + n] = INIT_RAM_0B[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[192 + n] = INIT_RAM_0C[n * 16 +: 16]; memory[208 + n] = INIT_RAM_0D[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[224 + n] = INIT_RAM_0E[n * 16 +: 16]; memory[240 + n] = INIT_RAM_0F[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[256 + n] = INIT_RAM_10[n * 16 +: 16]; memory[272 + n] = INIT_RAM_11[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[288 + n] = INIT_RAM_12[n * 16 +: 16]; memory[304 + n] = INIT_RAM_13[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[320 + n] = INIT_RAM_14[n * 16 +: 16]; memory[336 + n] = INIT_RAM_15[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[352 + n] = INIT_RAM_16[n * 16 +: 16]; memory[368 + n] = INIT_RAM_17[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[384 + n] = INIT_RAM_18[n * 16 +: 16]; memory[400 + n] = INIT_RAM_19[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[416 + n] = INIT_RAM_1A[n * 16 +: 16]; memory[432 + n] = INIT_RAM_1B[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[448 + n] = INIT_RAM_1C[n * 16 +: 16]; memory[464 + n] = INIT_RAM_1D[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[480 + n] = INIT_RAM_1E[n * 16 +: 16]; memory[496 + n] = INIT_RAM_1F[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[512 + n] = INIT_RAM_20[n * 16 +: 16]; memory[528 + n] = INIT_RAM_21[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[544 + n] = INIT_RAM_22[n * 16 +: 16]; memory[560 + n] = INIT_RAM_23[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[576 + n] = INIT_RAM_24[n * 16 +: 16]; memory[592 + n] = INIT_RAM_25[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[608 + n] = INIT_RAM_26[n * 16 +: 16]; memory[624 + n] = INIT_RAM_27[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[640 + n] = INIT_RAM_28[n * 16 +: 16]; memory[656 + n] = INIT_RAM_29[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[672 + n] = INIT_RAM_2A[n * 16 +: 16]; memory[688 + n] = INIT_RAM_2B[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[704 + n] = INIT_RAM_2C[n * 16 +: 16]; memory[720 + n] = INIT_RAM_2D[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[736 + n] = INIT_RAM_2E[n * 16 +: 16]; memory[752 + n] = INIT_RAM_2F[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[768 + n] = INIT_RAM_30[n * 16 +: 16]; memory[784 + n] = INIT_RAM_31[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[800 + n] = INIT_RAM_32[n * 16 +: 16]; memory[816 + n] = INIT_RAM_33[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[832 + n] = INIT_RAM_34[n * 16 +: 16]; memory[848 + n] = INIT_RAM_35[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[864 + n] = INIT_RAM_36[n * 16 +: 16]; memory[880 + n] = INIT_RAM_37[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[896 + n] = INIT_RAM_38[n * 16 +: 16]; memory[912 + n] = INIT_RAM_39[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[928 + n] = INIT_RAM_3A[n * 16 +: 16]; memory[944 + n] = INIT_RAM_3B[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[960 + n] = INIT_RAM_3C[n * 16 +: 16]; memory[976 + n] = INIT_RAM_3D[n * 16 +: 16]; end
  for (n = 0; n < 16; n = n + 1) begin memory[992 + n] = INIT_RAM_3E[n * 16 +: 16]; memory[1008 + n] = INIT_RAM_3F[n * 16 +: 16]; end
  if (!$value$plusargs("fault=%s", fault)) fault = "";
  number = tb_dsptest.rams;
  tb_dsptest.rams = tb_dsptest.rams + 1;
  if (number == 2 && fault == "init_bit") memory[777][3] = !memory[777][3];
  if (BIT_WIDTH != 16 || READ_MODE != 0 || WRITE_MODE != 2 || BLK_SEL != 0) begin
    $display("SP: this model has only the form of the math unit");
    $finish;
  end
end

wire [9:0] address = AD[13:4];
always @(posedge CLK) if (CE && BLKSEL == BLK_SEL) begin
  DO <= #1000 { 16'd0, memory[address] };           // the old content, also in a write
  last <= address;
  if (WRE) begin
    writes <= writes + 1;
    if (!(number == 1 && writes == 3000 && fault == "lost_write")) begin
      if (AD[0]) memory[address][7:0] <= DI[7:0];
      if (AD[1]) memory[address][15:8] <= DI[15:8];
    end
    // Like the fault of the two port blocks: a write changes a bit at another address.
    if (number == 3 && writes == 3000 && fault == "other_address") memory[last ^ 10'h200][8] <= !memory[last ^ 10'h200][8];
    // The same fault, in the address order of the math unit: it changes the word of the clock before.
    if (number == 3 && fault == "word_before" && last != address) memory[last][8] <= !memory[last][8];
    if (number == 3 && fault == "library_before" && last == (address ^ 10'h200) && writes > 1000 && !once) begin
      once <= 1;
      memory[last][8] <= !memory[last][8];
    end
  end
end
endmodule
