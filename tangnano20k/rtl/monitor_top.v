// The CPU monitor on the Tang Nano 20K: the CPU runs a program, and the HDMI screen shows
// its registers, flags, counters, stack and memory. Page 2 shows the text of the program and
// two LCDs. They are not real parts: they are made here, on the SPI ports of the CPU.
//   s1, s2            IRQ and NMI, both for 1 second: reset (high when pressed)
//   led_n[0]          PORT0 bit 0 (0x8008), led_n[4:1] PORT1 bits 3:0
//   led_n[5]          SD card selected
//   uart_tx, uart_rx  serial port to the PC, 1,000,000 baud, for tools/monitor.py
//   sd_*              microSD slot in SPI mode (0x010000 and up)
//   rgb_led           color LED (WS2812), registers 0x8014 to 0x8016
//   tmds_*            HDMI, 640 x 480 at 60 Hz, sent as DVI
module monitor_top
#(
  parameter ROM_FILE = "build/monitor_demo"
)
(
  input        clk,
  input        s1,
  input        s2,
  output [5:0] led_n,
  output       uart_tx,
  input        uart_rx,
  output       sd_clk,
  output       sd_cmd,
  input        sd_dat0,
  output       sd_dat3,
  output       rgb_led,
  output       tmds_clk_p,
  output       tmds_clk_n,
  output [2:0] tmds_d_p,
  output [2:0] tmds_d_n
);

wire [4:0] ioport;
assign led_n = ~{ ~sd_dat3, ioport };

wire [23:0] rgb;
ws2812 ws2812_0(.clk(clk), .rgb(rgb), .out(rgb_led));

wire vblank;
wire text_write, text_page, page;
wire [12:0] text_address;
wire [7:0]  text_data;
wire [12:0] screen_address;
reg  [7:0]  screen_data = 0;
wire reset, lcd_clk, lcd_mosi;
monitor_system #(.ROM_FILE (ROM_FILE)) monitor(
  .clk            (clk),
  .s1             (s1),
  .s2             (s2),
  .vblank         (vblank),
  .text_write     (text_write),
  .text_page      (text_page),
  .text_address   (text_address),
  .text_data      (text_data),
  .page_shown     (page),
  .screen_address (screen_address),
  .screen_data    (screen_data),
  .reset          (reset),
  .lcd_clk        (lcd_clk),
  .lcd_mosi       (lcd_mosi),
  .ioport         (ioport),
  .rgb            (rgb),
  .uart_tx        (uart_tx),
  .uart_rx        (uart_rx),
  .sd_clk         (sd_clk),
  .sd_cmd         (sd_cmd),
  .sd_dat0        (sd_dat0),
  .sd_dat3        (sd_dat3)
);

// The PC reads the text memory in the clocks without a write. Its address stays for 270
// clocks before it takes the data, and the painter never writes for so long.
wire [7:0] screen_out;
reg screen_read = 0;
always @(posedge clk) begin
  screen_read <= !text_write;
  if (screen_read) screen_data <= screen_out;
end

// One memory has the text and the colors of both pages.
wire [12:0] address = text_write ? text_address : screen_address;
wire [11:0] address_place;
screen_place screen_place_0(
  .page   (text_write ? text_page : page),
  .row    (address[11:7]),
  .column (address[6:0]),
  .place  (address_place)
);

wire clk_ser, clk_pix, locked;
video_clocks video_clocks_0(
  .clk_27  (clk),
  .clk_ser (clk_ser),
  .clk_pix (clk_pix),
  .locked  (locked)
);

reg [3:0] reset_shift = 4'hf;
wire reset_pix = reset_shift[3];
always @(posedge clk_pix or negedge locked)
  if (!locked) reset_shift <= 4'hf;
  else         reset_shift <= { reset_shift[2:0], 1'b0 };

wire [7:0] text_red, text_green, text_blue;
wire text_hsync, text_vsync, text_de, page_shown;
wire [10:0] x;
wire [9:0]  y;
video_core #(
  .PAGES      (2),
  .CTRL_RESET (8'h01),
  .TEXT_INIT  ("build/monitor_text"),
  .ATTR_INIT  ("build/monitor_attr")
) video_core_0(
  .cpu_clk    (clk),
  .cpu_rst    (1'b0),
  .cpu_en     (1'b1),
  .cpu_we     (text_write),
  .cpu_addr   ({ 2'b00, address[12], address_place }),
  .cpu_wdata  (text_data),
  .cpu_rdata  (screen_out),
  .cpu_irq    (),
  .pix_clk    (clk_pix),
  .pix_rst    (reset_pix),
  .red        (text_red),
  .green      (text_green),
  .blue       (text_blue),
  .hsync      (text_hsync),
  .vsync      (text_vsync),
  .de         (text_de),
  .vblank     (vblank),
  .page       (page),
  .page_shown (page_shown),
  .x          (x),
  .y          (y)
);

wire [6:0]  lcd_x;
wire [5:0]  lcd_y;
wire [15:0] lcd_color;
lcd_ssd1331 color_lcd(
  .clk      (clk),
  .reset    (reset),
  .spi_clk  (lcd_clk),
  .spi_mosi (lcd_mosi),
  .dc       (ioport[2]),
  .cs       (ioport[3]),
  .reset_n  (ioport[1]),
  .pix_clk  (clk_pix),
  .x        (lcd_x),
  .y        (lcd_y),
  .color    (lcd_color)
);

wire [7:0] red, green, blue;
wire hsync, vsync, de;
monitor_window window(
  .pix_clk   (clk_pix),
  .page      (page_shown),
  .x         (x),
  .y         (y),
  .lcd_x     (lcd_x),
  .lcd_y     (lcd_y),
  .lcd_color (lcd_color),
  .red_in    (text_red),
  .green_in  (text_green),
  .blue_in   (text_blue),
  .hsync_in  (text_hsync),
  .vsync_in  (text_vsync),
  .de_in     (text_de),
  .red       (red),
  .green     (green),
  .blue      (blue),
  .hsync     (hsync),
  .vsync     (vsync),
  .de        (de)
);

wire [9:0] symbol0, symbol1, symbol2;
tmds_encoder encoder_blue(
  .clk  (clk_pix),
  .rst  (reset_pix),
  .de   (de),
  .ctrl ({ vsync, hsync }),
  .d    (blue),
  .q    (symbol0)
);
tmds_encoder encoder_green(
  .clk  (clk_pix),
  .rst  (reset_pix),
  .de   (de),
  .ctrl (2'b00),
  .d    (green),
  .q    (symbol1)
);
tmds_encoder encoder_red(
  .clk  (clk_pix),
  .rst  (reset_pix),
  .de   (de),
  .ctrl (2'b00),
  .d    (red),
  .q    (symbol2)
);

hdmi_phy hdmi_phy_0(
  .clk_pix    (clk_pix),
  .clk_ser    (clk_ser),
  .rst        (reset_pix),
  .tmds0      (symbol0),
  .tmds1      (symbol1),
  .tmds2      (symbol2),
  .tmds_clk_p (tmds_clk_p),
  .tmds_clk_n (tmds_clk_n),
  .tmds_d_p   (tmds_d_p),
  .tmds_d_n   (tmds_d_n)
);

endmodule
