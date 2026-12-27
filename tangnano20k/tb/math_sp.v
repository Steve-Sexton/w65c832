// Simulation model of the block RAM SP of the Gowin chip, only as src/math_unit.v uses it: 1024 words
// of 16 bits, WRITE_MODE 2 (read before write), READ_MODE 0. In another mode, or if a pin that must be
// constant is not, the output is x or the write goes to a wrong place. For run_math_tb.py.
`timescale 1ns/1ps
module SP #(
  parameter BIT_WIDTH = 32, READ_MODE = 0, WRITE_MODE = 0, BLK_SEL = 0, RESET_MODE = "SYNC",
  parameter [255:0]
    INIT_RAM_00 = 0, INIT_RAM_01 = 0, INIT_RAM_02 = 0, INIT_RAM_03 = 0,
    INIT_RAM_04 = 0, INIT_RAM_05 = 0, INIT_RAM_06 = 0, INIT_RAM_07 = 0,
    INIT_RAM_08 = 0, INIT_RAM_09 = 0, INIT_RAM_0A = 0, INIT_RAM_0B = 0,
    INIT_RAM_0C = 0, INIT_RAM_0D = 0, INIT_RAM_0E = 0, INIT_RAM_0F = 0,
    INIT_RAM_10 = 0, INIT_RAM_11 = 0, INIT_RAM_12 = 0, INIT_RAM_13 = 0,
    INIT_RAM_14 = 0, INIT_RAM_15 = 0, INIT_RAM_16 = 0, INIT_RAM_17 = 0,
    INIT_RAM_18 = 0, INIT_RAM_19 = 0, INIT_RAM_1A = 0, INIT_RAM_1B = 0,
    INIT_RAM_1C = 0, INIT_RAM_1D = 0, INIT_RAM_1E = 0, INIT_RAM_1F = 0,
    INIT_RAM_20 = 0, INIT_RAM_21 = 0, INIT_RAM_22 = 0, INIT_RAM_23 = 0,
    INIT_RAM_24 = 0, INIT_RAM_25 = 0, INIT_RAM_26 = 0, INIT_RAM_27 = 0,
    INIT_RAM_28 = 0, INIT_RAM_29 = 0, INIT_RAM_2A = 0, INIT_RAM_2B = 0,
    INIT_RAM_2C = 0, INIT_RAM_2D = 0, INIT_RAM_2E = 0, INIT_RAM_2F = 0,
    INIT_RAM_30 = 0, INIT_RAM_31 = 0, INIT_RAM_32 = 0, INIT_RAM_33 = 0,
    INIT_RAM_34 = 0, INIT_RAM_35 = 0, INIT_RAM_36 = 0, INIT_RAM_37 = 0,
    INIT_RAM_38 = 0, INIT_RAM_39 = 0, INIT_RAM_3A = 0, INIT_RAM_3B = 0,
    INIT_RAM_3C = 0, INIT_RAM_3D = 0, INIT_RAM_3E = 0, INIT_RAM_3F = 0
)
(
  input             CLK, CE, OCE, RESET, WRE,
  input      [2:0]  BLKSEL,
  input      [13:0] AD,
  input      [31:0] DI,
  output reg [31:0] DO
);

localparam [0:64*256-1] CONTENTS = {
  INIT_RAM_00, INIT_RAM_01, INIT_RAM_02, INIT_RAM_03, INIT_RAM_04, INIT_RAM_05, INIT_RAM_06, INIT_RAM_07,
  INIT_RAM_08, INIT_RAM_09, INIT_RAM_0A, INIT_RAM_0B, INIT_RAM_0C, INIT_RAM_0D, INIT_RAM_0E, INIT_RAM_0F,
  INIT_RAM_10, INIT_RAM_11, INIT_RAM_12, INIT_RAM_13, INIT_RAM_14, INIT_RAM_15, INIT_RAM_16, INIT_RAM_17,
  INIT_RAM_18, INIT_RAM_19, INIT_RAM_1A, INIT_RAM_1B, INIT_RAM_1C, INIT_RAM_1D, INIT_RAM_1E, INIT_RAM_1F,
  INIT_RAM_20, INIT_RAM_21, INIT_RAM_22, INIT_RAM_23, INIT_RAM_24, INIT_RAM_25, INIT_RAM_26, INIT_RAM_27,
  INIT_RAM_28, INIT_RAM_29, INIT_RAM_2A, INIT_RAM_2B, INIT_RAM_2C, INIT_RAM_2D, INIT_RAM_2E, INIT_RAM_2F,
  INIT_RAM_30, INIT_RAM_31, INIT_RAM_32, INIT_RAM_33, INIT_RAM_34, INIT_RAM_35, INIT_RAM_36, INIT_RAM_37,
  INIT_RAM_38, INIT_RAM_39, INIT_RAM_3A, INIT_RAM_3B, INIT_RAM_3C, INIT_RAM_3D, INIT_RAM_3E, INIT_RAM_3F
};
wire good = BIT_WIDTH == 16 && READ_MODE == 0 && WRITE_MODE == 2 && CE && OCE && !RESET && BLKSEL == BLK_SEL;

reg [15:0] memory [0:1023];
integer row, place;
initial begin
  for (row = 0; row < 64; row = row + 1)
    for (place = 0; place < 16; place = place + 1)
      memory[16 * row + place] = CONTENTS[256 * row + 16 * (15 - place) +: 16];
end

always @(posedge CLK) begin
  DO <= good ? { 16'd0, memory[AD[13:4]] } : 32'hx;
  if (WRE && good) begin
    if (AD[0]) memory[AD[13:4]][7:0]  <= DI[7:0];
    if (AD[1]) memory[AD[13:4]][15:8] <= DI[15:8];
  end
end

endmodule
