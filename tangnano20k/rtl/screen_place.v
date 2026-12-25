// The place of a character of the two pages in one memory of 4096 characters.
//
//   page 1                                row * 80 + column    0 to 2399
//   page 2, rows 0 to 12                  2400 + the same      to 3439
//   page 2, row 29                                             3440 to 3519
//   page 2, rows 13 to 28, columns 0 to 31                     3520 to 4031
//   page 2, rows 13 to 28, other columns  4095: always a space. The color LCD is there
//
// tools/layout.py (memory_place) has the same rule.
module screen_place
(
  input             page,         // 0 = page 1
  input       [4:0] row,
  input       [6:0] column,
  output reg [11:0] place
);

wire [11:0] line = { row, 6'd0 } + { row, 4'd0 } + column;
wire [4:0]  low_row = row - 5'd13;
always @*
  if (!page) place = line;
  else if (row < 13) place = 12'd2400 + line;
  else if (row > 28) place = 12'd3440 + column;
  else if (column < 32) place = 12'd3520 + { low_row, column[4:0] };
  else place = 12'd4095;

endmodule
