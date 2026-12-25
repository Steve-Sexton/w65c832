// Puts the color LCD into the picture of page 2: 96 x 64 pixels, each 4 x 4, at column 31 and
// row 13 of the text (48 x 16 characters). Everything comes out one clock later than it
// comes in. x and y of the pixel are 4 clocks before its color at the input, as in
// video_core.v.
module monitor_window
#(
  parameter LEFT = 31 * 8,
  parameter TOP = 13 * 16
)
(
  input             pix_clk,
  input             page,         // 1 = page 2. Changes only in the vertical blank
  input      [10:0] x,
  input       [9:0] y,
  output reg  [6:0] lcd_x = 0,    // to lcd_ssd1331.v
  output reg  [5:0] lcd_y = 0,
  input      [15:0] lcd_color,    // 2 clocks later
  input       [7:0] red_in,
  input       [7:0] green_in,
  input       [7:0] blue_in,
  input             hsync_in,
  input             vsync_in,
  input             de_in,
  output reg  [7:0] red = 0,
  output reg  [7:0] green = 0,
  output reg  [7:0] blue = 0,
  output reg        hsync = 1,
  output reg        vsync = 1,
  output reg        de = 0
);

wire [10:0] dx = x - LEFT;
wire [9:0]  dy = y - TOP;
reg  [3:0]  in_window = 0;
reg  [15:0] color = 0;

always @(posedge pix_clk) begin
  lcd_x  <= dx[8:2];
  lcd_y  <= dy[7:2];
  in_window <= { in_window[2:0], page && dx < 384 && dy < 256 };
  color  <= lcd_color;
  red    <= in_window[3] ? { color[15:11], color[15:13] } : red_in;
  green  <= in_window[3] ? { color[10:5], color[10:9] } : green_in;
  blue   <= in_window[3] ? { color[4:0], color[4:2] } : blue_in;
  hsync  <= hsync_in;
  vsync  <= vsync_in;
  de     <= de_in;
end

endmodule
