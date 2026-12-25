// Puts the color LCD into the picture of page 2: 96 x 64 pixels, each 7 x 7 dots, in the
// middle of the place that the text has for it (row 13, column 31, 48 x 16 characters =
// 864 x 480 dots). Everything comes out one clock later than it comes in. x and y of a dot
// come 8 clocks before its color at the input, as in video/text_core.v.
module monitor_window
#(
  parameter SCALE = 7,
  parameter LEFT = 31 * 18 + (48 * 18 - 96 * SCALE) / 2,
  parameter TOP = 13 * 30 + (16 * 30 - 64 * SCALE) / 2
)
(
  input             pix_clk,
  input             page,         // 1 = page 2. Changes only in the vertical blank
  input      [10:0] x,
  input      [10:0] y,
  output reg  [6:0] lcd_x = 0,    // to lcd_ssd1331.v
  output reg  [5:0] lcd_y = 0,
  input      [15:0] lcd_color,    // 3 clocks later
  input       [7:0] red_in,
  input       [7:0] green_in,
  input       [7:0] blue_in,
  input             hsync_in,
  input             vsync_in,
  input             de_in,
  output reg  [7:0] red = 0,
  output reg  [7:0] green = 0,
  output reg  [7:0] blue = 0,
  output reg        hsync = 0,
  output reg        vsync = 1,
  output reg        de = 0
);

// The lines: once in each line, soon after its start.
reg       new_line = 0, top = 0;
reg       in_y = 0;
reg [2:0] part_y = 0;             // dot in the LCD pixel
always @(posedge pix_clk) begin
  new_line <= x == 0;
  top <= y == TOP;
  if (new_line) begin
    if (top) begin
      in_y   <= page;
      lcd_y  <= 0;
      part_y <= 0;
    end else if (part_y == SCALE - 1) begin
      part_y <= 0;
      lcd_y  <= lcd_y + 6'd1;
      if (lcd_y == 63) in_y <= 0;
    end else
      part_y <= part_y + 3'd1;
  end
end

// The dots. lcd_x is ready 5 clocks after x, so lcd_color comes together with red_in.
reg       left = 0;
reg       in_x = 0;
reg [2:0] part_x = 0;
reg [3:1] in_window = 0;
always @(posedge pix_clk) begin
  left <= x == LEFT + 3;
  if (left) begin
    in_x   <= in_y;
    lcd_x  <= 0;
    part_x <= 0;
  end else if (part_x == SCALE - 1) begin
    part_x <= 0;
    lcd_x  <= lcd_x + 7'd1;
    if (lcd_x == 95) in_x <= 0;
  end else
    part_x <= part_x + 3'd1;
  in_window <= { in_window[2:1], in_x };

  red    <= in_window[3] ? { lcd_color[15:11], lcd_color[15:13] } : red_in;
  green  <= in_window[3] ? { lcd_color[10:5], lcd_color[10:9] } : green_in;
  blue   <= in_window[3] ? { lcd_color[4:0], lcd_color[4:2] } : blue_in;
  hsync  <= hsync_in;
  vsync  <= vsync_in;
  de     <= de_in;
end

endmodule
