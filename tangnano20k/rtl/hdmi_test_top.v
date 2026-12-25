// HDMI test picture for the Tang Nano 20K. There is no CPU in this design.
//   normal    the drawing of monitor page 1 (tools/layout.py), 80 x 30 characters
//   S2 down   8 color bars: black, blue, green, cyan, red, magenta, yellow, white
//   LED 1     the PLL is locked
//   LED 2     on and off, about 0.5 s each: the pixel clock runs
// The picture is 640 x 480 at 60 Hz, sent as DVI (no sound) on the HDMI connector.
module hdmi_test_top
#(
  parameter TEXT_FILE = "build/page1_text.hex",
  parameter ATTR_FILE = "build/page1_attr.hex"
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

// Text on, no cursor. Nothing writes the text.
wire [7:0] red, green, blue;
wire hsync, vsync, de, vblank;
video_core #(
  .CTRL_RESET (8'h01),
  .TEXT_INIT  (TEXT_FILE),
  .ATTR_INIT  (ATTR_FILE)
) video_core_0(
  .cpu_clk   (clk),
  .cpu_rst   (1'b0),
  .cpu_en    (1'b0),
  .cpu_we    (1'b0),
  .cpu_addr  (15'd0),
  .cpu_wdata (8'd0),
  .cpu_rdata (),
  .cpu_irq   (),
  .pix_clk   (clk_pix),
  .pix_rst   (reset),
  .red       (red),
  .green     (green),
  .blue      (blue),
  .hsync     (hsync),
  .vsync     (vsync),
  .de        (de),
  .vblank    (vblank)
);

// The bars are 80 pixels wide. bar is { red, green, blue }.
reg [1:0] s2_sync = 0;
reg [6:0] bar_x = 0;
reg [2:0] bar = 0;
always @(posedge clk_pix) begin
  s2_sync <= { s2_sync[0], s2 };
  if (!de) begin
    bar_x <= 0;
    bar   <= 0;
  end else if (bar_x == 79) begin
    bar_x <= 0;
    bar   <= bar + 1;
  end else
    bar_x <= bar_x + 1;
end

reg [7:0] out_red = 0, out_green = 0, out_blue = 0;
reg out_hsync = 1, out_vsync = 1, out_de = 0;
always @(posedge clk_pix) begin
  out_red   <= s2_sync[1] ? { 8 { bar[2] } } : red;
  out_green <= s2_sync[1] ? { 8 { bar[1] } } : green;
  out_blue  <= s2_sync[1] ? { 8 { bar[0] } } : blue;
  out_hsync <= hsync;
  out_vsync <= vsync;
  out_de    <= de;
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
