// HDMI test picture for the Tang Nano 20K. There is no CPU in this design.
//   normal    the drawing of monitor page 1 (tools/layout.py), 80 x 30 characters, with
//             a white frame, 1 dot wide, at the edge of the picture. The lower half of its
//             left side is missing: on black, a wrong first dot is easy to see. And
//             3 test fields in the lower right corner (row 28, columns 56 to 79):
//             columns, lines and a chess board of 1 dot, black and white
//   S2 down   8 color bars: black, blue, green, cyan, red, magenta, yellow, white
//   LED 1     the PLL was locked at the start
//   LED 2     on and off, about 0.5 s each: the pixel clock runs
// The picture is 1280 x 720 at 60 Hz, sent as DVI (no sound) on the HDMI connector.
module hdmi_test_top
#(
  parameter TEXT_FILE = "build/page1_text",
  parameter ATTR_FILE = "build/page1_attr"
)
(
  input        clk,
  input        s2,
  output [5:0] led_n,
  output       tmds_clk_p,
  output       tmds_clk_n,
  output [2:0] tmds_d_p,
  output [2:0] tmds_d_n
);
localparam WIDTH = 1280, HEIGHT = 720, CELL_W = 16, CELL_H = 24;

wire clk_ser, clk_pix, locked;
video_clocks video_clocks_0(
  .clk_27  (clk),
  .clk_ser (clk_ser),
  .clk_pix (clk_pix),
  .locked  (locked)
);

reg [3:0] reset_shift = 4'hf;
wire reset = reset_shift[3];
always @(posedge clk_pix or negedge locked)
  if (!locked) reset_shift <= 4'hf;
  else         reset_shift <= { reset_shift[2:0], 1'b0 };

// Nothing writes the text.
wire [7:0] red, green, blue;
wire hsync, vsync, de, vblank;
text_core #(
  .TEXT_INIT (TEXT_FILE),
  .ATTR_INIT (ATTR_FILE)
) text_core_0(
  .clk        (clk),
  .write      (1'b0),
  .address    (13'd0),
  .data_in    (8'd0),
  .data_out   (),
  .pix_clk    (clk_pix),
  .pix_rst    (reset),
  .page       (1'b0),
  .page_shown (),
  .x          (),
  .y          (),
  .red        (red),
  .green      (green),
  .blue       (blue),
  .hsync      (hsync),
  .vsync      (vsync),
  .de         (de),
  .vblank     (vblank)
);

// Place of the dot that comes out of text_core.
reg [10:0] x = 0, y = 0;
reg        de_last = 0;
always @(posedge clk_pix) begin
  de_last <= de;
  x <= de ? x + 11'd1 : 11'd0;
  if (vblank) y <= 0;
  else if (de_last && !de) y <= y + 11'd1;
end

// The bars are 160 dots wide. bar is { red, green, blue }.
reg [1:0] s2_sync = 0;
reg [7:0] bar_x = 0;
reg [2:0] bar = 0;
always @(posedge clk_pix) begin
  s2_sync <= { s2_sync[0], s2 };
  if (!de) begin
    bar_x <= 0;
    bar   <= 0;
  end else if (bar_x == WIDTH / 8 - 1) begin
    bar_x <= 0;
    bar   <= bar + 3'd1;
  end else
    bar_x <= bar_x + 8'd1;
end

// First step: where is the dot. Second step: its color.
// Fields: columns 56 to 62, 64 to 70 and 72 to 79. Columns 63 and 71 are black.
reg field_row = 0, field_any = 0, field0 = 0, field1 = 0, field2 = 0, edge_dot = 0, x0 = 0, y0 = 0;
reg de1 = 0, hsync1 = 0, vsync1 = 1;
reg [2:0]  bar1 = 0;
reg [23:0] rgb1 = 0;
always @(posedge clk_pix) begin
  field_row <= y >= 28 * CELL_H && y < 29 * CELL_H;
  field_any <= x >= 56 * CELL_W;
  field0    <= x >= 56 * CELL_W && x < 63 * CELL_W;
  field1    <= x >= 64 * CELL_W && x < 71 * CELL_W;
  field2    <= x >= 72 * CELL_W;
  edge_dot  <= (x == 0 && y < HEIGHT / 2) || x == WIDTH - 1 || y == 0 || y == HEIGHT - 1;
  x0        <= x[0];
  y0        <= y[0];
  bar1      <= bar;
  rgb1      <= { red, green, blue };
  de1       <= de;
  hsync1    <= hsync;
  vsync1    <= vsync;
end

wire field_dot = field0 ? x0 : field1 ? y0 : field2 && (x0 ^ y0);
reg [7:0] out_red = 0, out_green = 0, out_blue = 0;
reg       out_hsync = 0, out_vsync = 1, out_de = 0;
always @(posedge clk_pix) begin
  { out_red, out_green, out_blue } <=
    s2_sync[1] ? { { 8 { bar1[2] } }, { 8 { bar1[1] } }, { 8 { bar1[0] } } } :
    edge_dot ? 24'hffffff :
    field_row && field_any ? { 24 { field_dot } } : rgb1;
  out_hsync <= hsync1;
  out_vsync <= vsync1;
  out_de    <= de1;
end

wire [9:0] symbol0, symbol1, symbol2;
tmds_encoder encoder_blue(
  .clk  (clk_pix),
  .rst  (reset),
  .de   (out_de),
  .ctrl ({ out_vsync, out_hsync }),
  .d    (out_blue),
  .q    (symbol0)
);
tmds_encoder encoder_green(
  .clk  (clk_pix),
  .rst  (reset),
  .de   (out_de),
  .ctrl (2'b00),
  .d    (out_green),
  .q    (symbol1)
);
tmds_encoder encoder_red(
  .clk  (clk_pix),
  .rst  (reset),
  .de   (out_de),
  .ctrl (2'b00),
  .d    (out_red),
  .q    (symbol2)
);

hdmi_phy hdmi_phy_0(
  .clk_pix    (clk_pix),
  .clk_ser    (clk_ser),
  .rst        (reset),
  .tmds0      (symbol0),
  .tmds1      (symbol1),
  .tmds2      (symbol2),
  .tmds_clk_p (tmds_clk_p),
  .tmds_clk_n (tmds_clk_n),
  .tmds_d_p   (tmds_d_p),
  .tmds_d_n   (tmds_d_n)
);

reg vblank_last = 1;
reg [5:0] frames = 0;
always @(posedge clk_pix) begin
  vblank_last <= vblank;
  if (vblank && !vblank_last) frames <= frames + 1;
end

assign led_n = ~{ 3'b000, frames[5], locked, 1'b0 };

endmodule
