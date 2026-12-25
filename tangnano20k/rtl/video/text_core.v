// The text picture: 80 x 30 characters on 1440 x 900 dots, two pages.
//
// Each character has a code (code page 437) and a color: 16 * background + foreground, the
// 16 colors of a PC. The memory has 4096 places, see ../screen_place.v. The other clock
// writes and reads it: address bit 12 = 1 is the color, and data_out comes one clock later,
// but not after a clock with a write.
//
// A cell has 18 x 30 dots. A glyph of the font has 16 x 32: its first 2 rows are not shown,
// and it has 1 empty dot to its left and right. The line drawing codes 0xB0 to 0xDF go on to
// the edges of the cell, so that lines have no gaps.
//
// Font: 256 glyphs in 8 ROMs of 1024 x 16 bits. Address = glyph * 32 + row, bit 15 = left
// dot. 16 bits wide and always enabled, see ../../../docs/hdmi-monitor.md ("Block RAM").
//
// In the vertical blank the picture reads only place 4095, which nobody writes. So all
// other places can change in all of this time.
//
// Written for this board after video_core.v of the TangNano9K project (MIT, Copyright (c)
// 2026 Steve Sexton, see LICENSE).
`default_nettype none
module text_core
#(
  parameter FONT_INIT = "rtl/video/font",       // <name>_0.hex to <name>_7.hex
  parameter TEXT_INIT = "",                     // <name>_0.hex and <name>_1.hex
  parameter ATTR_INIT = ""
)
(
  input  wire        clk,
  input  wire        write,
  input  wire [12:0] address,
  input  wire [7:0]  data_in,
  output wire [7:0]  data_out,

  input  wire        pix_clk,
  input  wire        pix_rst,
  input  wire        page,        // 1 = page 2, any clock. Shown from the next vertical
                                  // blank on, so never inside a picture
  output reg         page_shown = 0,
  output wire [10:0] x,           // 8 clocks before the color of this dot
  output wire [10:0] y,
  output reg  [7:0]  red = 0,
  output reg  [7:0]  green = 0,
  output reg  [7:0]  blue = 0,
  output reg         hsync = 0,
  output reg         vsync = 1,
  output reg         de = 0,
  output reg         vblank = 1
);
localparam CELL_W = 18, GLYPH_W = 16, CELL_H = 30, GLYPH_SKIP = 2;
localparam LEFT = (CELL_W - GLYPH_W) / 2;

wire hs0, vs0, de0, vb0;
video_timing u_timing(
  .clk (pix_clk), .rst (pix_rst), .hcount (x), .vcount (y),
  .hsync (hs0), .vsync (vs0), .de (de0), .vblank (vb0)
);

reg page_meta = 0;
always @(posedge pix_clk) begin
  page_meta <= page;
  vblank    <= vb0;
  if (vb0 && !vblank) page_shown <= page_meta;
end

// Row, column, and place in the cell, of the same dot as de0.
reg [4:0] cx = 0, cy = 0, row = 0;
reg [6:0] col = 0;
reg       de_last = 0;
always @(posedge pix_clk) begin
  de_last <= de0;
  if (!de0) begin
    cx  <= 0;
    col <= 0;
  end else if (cx == CELL_W - 1) begin
    cx  <= 0;
    col <= col + 7'd1;
  end else
    cx <= cx + 5'd1;
  if (vb0) begin
    cy  <= 0;
    row <= 0;
  end else if (de_last && !de0) begin
    if (cy == CELL_H - 1) begin
      cy  <= 0;
      row <= row + 5'd1;
    end else
      cy <= cy + 5'd1;
  end
end

// These values are the same for a whole line. They are ready long before it.
wire [11:0] start_now;
wire        short_now;
screen_line line(.page (page_shown), .row (row), .start (start_now), .short (short_now));
reg [11:0] start = 0;
reg        short = 0;
reg [4:0]  glyph_row = 0;
always @(posedge pix_clk) begin
  start     <= start_now;
  short     <= short_now;
  glyph_row <= cy + GLYPH_SKIP;
end

wire [11:0] place0;
screen_column in_line(.start (start), .short (short), .column (col), .place (place0));

reg  [11:0] place1 = 12'd4095;
wire [7:0]  text_a, attr_a, char2, attr2;
vid_dpram #(.AW (12), .DEPTH (4096), .INIT (TEXT_INIT)) u_text(
  .clka (clk), .ena (1'b1), .wea (write && !address[12]), .addra (address[11:0]), .dina (data_in), .douta (text_a),
  .clkb (pix_clk), .addrb (place1), .doutb (char2)
);
vid_dpram #(.AW (12), .DEPTH (4096), .INIT (ATTR_INIT)) u_attr(
  .clka (clk), .ena (1'b1), .wea (write && address[12]), .addra (address[11:0]), .dina (data_in), .douta (attr_a),
  .clkb (pix_clk), .addrb (place1), .doutb (attr2)
);
reg read_attr = 0;
always @(posedge clk) read_attr <= address[12];
assign data_out = read_attr ? attr_a : text_a;

// The steps. The number in a name is the clock after x and y:
// 1 place. 2 text memory. 3 its data in flip-flops. 4 font memory. 5 row of the glyph.
// 6 one dot. 7 color number. 8 color.
reg [3:0] dot1 = 0, dot2 = 0, dot3 = 0, dot4 = 0, dot5 = 0;
reg       in1 = 0, in2 = 0, in3 = 0, in4 = 0, in5 = 0;    // the dot is inside the glyph
reg [7:0] char3 = 0, attr3 = 0, attr4 = 0, attr5 = 0, attr6 = 0;
reg [2:0] part4 = 0;
reg [15:0] dots5 = 0;
reg       on6 = 0;
reg [3:0] color7 = 0;
reg [7:1] hs = 0, vs = 7'h7f, den = 0;
wire      line_char = char3 >= 8'hb0 && char3 < 8'he0;

wire [15:0] font_out [0:7];
genvar i;
generate
  for (i = 0; i < 8; i = i + 1) begin : font
    font_rom #(.FILE ({ FONT_INIT, "_", 8'd48 + i[7:0], ".hex" })) rom(
      .clk (pix_clk), .address ({ char3[4:0], glyph_row }), .data (font_out[i]));
  end
endgenerate

// The 16 colors, 4 bits for each of red, green and blue. Number 6 is brown, not dark yellow.
function [3:0] level(input on, input bright);
  level = { on, bright, on, bright };
endfunction
wire [11:0] rgb = color7 == 6 ? 12'ha50 :
                  { level(color7[2], color7[3]), level(color7[1], color7[3]), level(color7[0], color7[3]) };

always @(posedge pix_clk) begin
  hs  <= { hs[6:1], hs0 };
  vs  <= { vs[6:1], vs0 };
  den <= { den[6:1], de0 };

  place1 <= vb0 ? 12'd4095 : place0;
  dot1   <= cx < LEFT ? 4'd0 : cx >= LEFT + GLYPH_W ? 4'd15 : cx - LEFT;
  in1    <= cx >= LEFT && cx < LEFT + GLYPH_W;

  dot2 <= dot1;
  in2  <= in1;

  char3 <= char2;
  attr3 <= attr2;
  dot3  <= dot2;
  in3   <= in2;

  part4 <= char3[7:5];
  attr4 <= attr3;
  dot4  <= dot3;
  in4   <= in3 || line_char;

  dots5 <= font_out[part4];
  attr5 <= attr4;
  dot5  <= dot4;
  in5   <= in4;

  on6   <= dots5[~dot5] && in5;
  attr6 <= attr5;

  color7 <= on6 ? attr6[3:0] : attr6[7:4];

  red   <= den[7] ? { 2 { rgb[11:8] } } : 8'h00;
  green <= den[7] ? { 2 { rgb[7:4] } } : 8'h00;
  blue  <= den[7] ? { 2 { rgb[3:0] } } : 8'h00;
  hsync <= hs[7];
  vsync <= vs[7];
  de    <= den[7];
end
endmodule

module font_rom
#(
  parameter FILE = ""
)
(
  input  wire        clk,
  input  wire [9:0]  address,
  output reg  [15:0] data
);
reg [15:0] memory [0:1023];
initial $readmemh(FILE, memory);
always @(posedge clk) data <= memory[address];
endmodule
`default_nettype wire
