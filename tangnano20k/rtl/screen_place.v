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
  input         page,             // 0 = page 1
  input   [4:0] row,
  input   [6:0] column,
  output [11:0] place
);

wire [11:0] start;
wire        short;
screen_line line(.page(page), .row(row), .start(start), .short(short));
screen_column in_line(.start(start), .short(short), .column(column), .place(place));

endmodule

// The two halves of the rule. rtl/video/text_core.v has flip-flops between them.
module screen_line
(
  input             page,
  input       [4:0] row,
  output reg [11:0] start,        // place of column 0
  output            short         // the line has only 32 columns
);

wire [11:0] line = { row, 6'd0 } + { row, 4'd0 };
wire [4:0]  low_row = row - 5'd13;
always @*
  if (!page) start = line;
  else if (row < 13) start = 12'd2400 + line;
  else if (row > 28) start = 12'd3440;
  else start = 12'd3520 + { low_row, 5'd0 };
assign short = page && row >= 13 && row <= 28;

endmodule

module screen_column
(
  input  [11:0] start,
  input         short,
  input   [6:0] column,
  output [11:0] place
);

assign place = short && column >= 32 ? 12'd4095 : start + column;

endmodule
