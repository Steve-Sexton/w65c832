// Test build for the parts around the CPU. The system design (tang20k_system.v) runs
// unchanged, on the same clock, and this file plays the devices that are not connected to the board.
// Every signal between the two goes through its pin: the driver of a pin is on,
// and the other side reads the level of the pin itself (IOBUF). A level needs a large part
// of a clock for the way out and in, so a register takes it first (_r).
//   SD card   answers CMD0, CMD1 and CMD17. Every byte is made from its address,
//             except the vectors and a JMP at 0x00c000 (sd_byte below).
//   SPI 0     MOSI is connected to MISO.
//   SPI 1     The same while CS is 1. While CS is 0 it sends a measured value, 24
//             bits, high byte first. PORT0 bit 0 and PORT1 bit 0 select it:
//             0 0  speaker period (clocks between two rising edges). Bit 23 is set
//                  if speaker_m did not go from 1 to 0 at the last one.
//             1 0  SPI 0 clock: number of pulses (12 bits), then the clocks
//                  between the last two (12 bits)
//             0 1  SPI 1 clock, the same, while CS is 1
//             1 1  LED pins, 6 bits each: was high, was low, 0, was wrong
//             With PORT1 bit 3 = 1, for the color LED (PORT0 bit 0 selects):
//             0    color of the last frame on its pin: red, green, blue
//             1    number of frames (8 bits), of frames with a wrong time or
//                  length (8 bits, stops at 255), 0
//   PORT1     bit 3 = IRQ, bit 2 = NMI, bit 1 = reset the CPU and start it from the
//             SD card, as with the program select button.
// The pins of S1 and S2 are only read: a pressed button connects them to 3.3 V.
module iotest_top
#(
  parameter ROM_FILE = "build/iotest.txt",
  parameter CLOCK = `RAW_CLK_HZ,
  parameter UART_CLKS_PER_BIT = (CLOCK + 57600) / 115200
)
(
  input        clk,                   // 27 MHz
  input        s1,
  input        s2,
  inout  [5:0] led_n,
  output       uart_tx,
  input        uart_rx,
  inout        sd_clk,
  inout        sd_cmd,
  inout        sd_dat0,
  inout        sd_dat3,
  inout        program_select,
  inout  [4:0] ioport,
  inout        speaker_p,
  inout        speaker_m,
  inout        spi_clk_0,
  inout        spi_mosi_0,
  inout        spi_miso_0,
  inout        spi_cs_1,
  inout        spi_clk_1,
  inout        spi_mosi_1,
  inout        spi_miso_1,
  inout        irq_n,
  inout        nmi_n,
  inout        rgb_led
);

wire clk_cpu, reset;
cpu_clock #(.CLOCK (CLOCK)) cpu_clock_0(.clk_27(clk), .clk(clk_cpu), .reset(reset));

// _d is driven onto the pin, _p is read from the pin.
wire [5:0] led_d, led_p;
wire [4:0] ioport_d, ioport_p;
wire sd_clk_d, sd_cmd_d, sd_dat0_d, sd_dat3_d, sd_clk_p, sd_cmd_p, sd_dat0_p, sd_dat3_p;
wire speaker_p_d, speaker_m_d, speaker_p_p, speaker_m_p;
wire spi_clk_0_d, spi_mosi_0_d, spi_miso_0_d, spi_clk_0_p, spi_mosi_0_p, spi_miso_0_p;
wire spi_cs_1_d, spi_clk_1_d, spi_mosi_1_d, spi_miso_1_d;
wire spi_cs_1_p, spi_clk_1_p, spi_mosi_1_p, spi_miso_1_p;
wire program_select_p, irq_n_p, nmi_n_p;
wire rgb_led_d, rgb_led_p;
reg  from_sd = 0;

IOBUF pin_led[5:0]    (.IO(led_n),          .I(led_d),        .O(led_p),            .OEN(1'b0));
IOBUF pin_ioport[4:0] (.IO(ioport),         .I(ioport_d),     .O(ioport_p),         .OEN(1'b0));
IOBUF pin_sd_clk      (.IO(sd_clk),         .I(sd_clk_d),     .O(sd_clk_p),         .OEN(1'b0));
IOBUF pin_sd_cmd      (.IO(sd_cmd),         .I(sd_cmd_d),     .O(sd_cmd_p),         .OEN(1'b0));
IOBUF pin_sd_dat0     (.IO(sd_dat0),        .I(sd_dat0_d),    .O(sd_dat0_p),        .OEN(1'b0));
IOBUF pin_sd_dat3     (.IO(sd_dat3),        .I(sd_dat3_d),    .O(sd_dat3_p),        .OEN(1'b0));
IOBUF pin_speaker_p   (.IO(speaker_p),      .I(speaker_p_d),  .O(speaker_p_p),      .OEN(1'b0));
IOBUF pin_speaker_m   (.IO(speaker_m),      .I(speaker_m_d),  .O(speaker_m_p),      .OEN(1'b0));
IOBUF pin_spi_clk_0   (.IO(spi_clk_0),      .I(spi_clk_0_d),  .O(spi_clk_0_p),      .OEN(1'b0));
IOBUF pin_spi_mosi_0  (.IO(spi_mosi_0),     .I(spi_mosi_0_d), .O(spi_mosi_0_p),     .OEN(1'b0));
IOBUF pin_spi_miso_0  (.IO(spi_miso_0),     .I(spi_miso_0_d), .O(spi_miso_0_p),     .OEN(1'b0));
IOBUF pin_spi_cs_1    (.IO(spi_cs_1),       .I(spi_cs_1_d),   .O(spi_cs_1_p),       .OEN(1'b0));
IOBUF pin_spi_clk_1   (.IO(spi_clk_1),      .I(spi_clk_1_d),  .O(spi_clk_1_p),      .OEN(1'b0));
IOBUF pin_spi_mosi_1  (.IO(spi_mosi_1),     .I(spi_mosi_1_d), .O(spi_mosi_1_p),     .OEN(1'b0));
IOBUF pin_spi_miso_1  (.IO(spi_miso_1),     .I(spi_miso_1_d), .O(spi_miso_1_p),     .OEN(1'b0));
IOBUF pin_select      (.IO(program_select), .I(~from_sd),     .O(program_select_p), .OEN(1'b0));
IOBUF pin_irq_n       (.IO(irq_n),          .I(~ioport_p[4]), .O(irq_n_p),          .OEN(1'b0));
IOBUF pin_nmi_n       (.IO(nmi_n),          .I(~ioport_p[3]), .O(nmi_n_p),          .OEN(1'b0));
IOBUF pin_rgb_led     (.IO(rgb_led),        .I(rgb_led_d),    .O(rgb_led_p),        .OEN(1'b0));

reg [1:0] start_sync = 0;
reg [7:0] reset_count = 8'hff;

always @(posedge clk_cpu) begin
  start_sync <= { start_sync[0], ioport_p[2] };
  if (reset) begin
    from_sd <= 0;
    reset_count <= 8'hff;
  end else if (start_sync[1] && !from_sd) begin
    from_sd <= 1;
    reset_count <= 8'hff;
  end else if (reset_count != 0)
    reset_count <= reset_count - 1;
end

tang20k_system #(
  .ROM_FILE          (ROM_FILE),
  .CLOCK             (CLOCK),
  .UART_CLKS_PER_BIT (UART_CLKS_PER_BIT)
) system
(
  .clk            (clk_cpu),
  .reset          (reset),
  .s1             (s1 || reset_count != 0),
  .s2             (s2),
  .led_n          (led_d),
  .uart_tx        (uart_tx),
  .uart_rx        (uart_rx),
  .sd_clk         (sd_clk_d),
  .sd_cmd         (sd_cmd_d),
  .sd_dat0        (sd_dat0_p),
  .sd_dat3        (sd_dat3_d),
  .program_select (program_select_p),
  .ioport         (ioport_d),
  .speaker_p      (speaker_p_d),
  .speaker_m      (speaker_m_d),
  .spi_clk_0      (spi_clk_0_d),
  .spi_mosi_0     (spi_mosi_0_d),
  .spi_miso_0     (spi_miso_0_p),
  .spi_cs_1       (spi_cs_1_d),
  .spi_clk_1      (spi_clk_1_d),
  .spi_mosi_1     (spi_mosi_1_d),
  .spi_miso_1     (spi_miso_1_p),
  .irq_n          (irq_n_p),
  .nmi_n          (nmi_n_p),
  .rgb_led        (rgb_led_d)
);

// The levels of the pins that the test devices use.
reg [4:0] ioport_r = 0;
reg sd_clk_r = 0, sd_cmd_r = 0, sd_dat3_r = 1, speaker_p_r = 0, speaker_m_r = 0, rgb_led_r = 0;
reg spi_clk_0_r = 0, spi_clk_1_r = 0, spi_cs_1_r = 0;
always @(posedge clk_cpu) begin
  ioport_r <= ioport_p;
  { sd_clk_r, sd_cmd_r, sd_dat3_r } <= { sd_clk_p, sd_cmd_p, sd_dat3_p };
  { speaker_p_r, speaker_m_r, rgb_led_r } <= { speaker_p_p, speaker_m_p, rgb_led_p };
  { spi_clk_0_r, spi_clk_1_r, spi_cs_1_r } <= { spi_clk_0_p, spi_clk_1_p, spi_cs_1_p };
end

// LED pins against ../README.md: on = low, PORT0 bit 0, PORT1 bits 0 to 3, SD card
// selected. Wrong = different for two clocks.
reg [5:0] led_r = 6'h3f, led_now = 6'h3f, led_want = 6'h3f, led_diff = 0;
reg [5:0] led_high = 0, led_low = 0, led_wrong = 0;

always @(posedge clk_cpu) begin
  led_r <= led_p;
  led_now <= led_r;
  led_want <= { sd_dat3_r, ~ioport_r };
  led_diff <= led_now ^ led_want;
  led_high <= led_high | led_now;
  led_low <= led_low | ~led_now;
  if (reset_count == 0) led_wrong <= led_wrong | (led_diff & (led_now ^ led_want));
end

// Color LED.
wire [23:0] rgb_color;
wire [7:0]  rgb_frames, rgb_bad;
ws2812_meter #(.CLOCK (CLOCK)) meter_rgb(
  .clk(clk_cpu), .din(rgb_led_r), .color(rgb_color), .frames(rgb_frames), .bad(rgb_bad)
);

// SPI clocks.
wire [23:0] sclk_0, sclk_1;
sclk_meter meter_0(.clk(clk_cpu), .sclk(spi_clk_0_r), .value(sclk_0));
sclk_meter meter_1(.clk(clk_cpu), .sclk(spi_clk_1_r && spi_cs_1_r), .value(sclk_1));

// Speaker period.
reg        speaker_before = 0;
reg [22:0] period_count = 0;
reg [22:0] period = 0;
reg        same = 0;            // speaker_m was wrong
reg        m_before = 0;
reg        sclk_before = 0;
reg [23:0] shift = 0;

always @(posedge clk_cpu) begin
  speaker_before <= speaker_p_r;
  period_count <= period_count + 1;
  m_before <= speaker_m_r;
  if (speaker_p_r && !speaker_before) begin
    same <= !m_before || speaker_m_r;
    period <= period_count + 1;
    period_count <= 0;
  end

  sclk_before <= spi_clk_1_r;
  if (spi_cs_1_r)
    case ({ ioport_r[4], ioport_r[1:0] })
      0: shift <= { same, period };
      1: shift <= sclk_0;
      2: shift <= sclk_1;
      3: shift <= { led_high, led_low, 6'b0, led_wrong };
      4: shift <= rgb_color;
      5: shift <= { rgb_frames, rgb_bad, 8'h00 };
      default: shift <= 0;
    endcase
  else if (sclk_before && !spi_clk_1_r) shift <= shift << 1;
end

assign spi_miso_0_d = spi_mosi_0_p;
assign spi_miso_1_d = spi_cs_1_p ? spi_mosi_1_p : shift[23];

sd_device sd_device_0(
  .clk(clk_cpu), .cs(sd_dat3_r), .sclk(sd_clk_r), .in(sd_cmd_r), .out(sd_dat0_d)
);

endmodule

// Pulses of sclk so far, and clocks between the last two rising edges.
module sclk_meter
(
  input clk,
  input sclk,
  output [23:0] value
);

reg        last = 0;
reg [11:0] pulses = 0;
reg [11:0] count = 0;
reg [11:0] period = 0;
assign value = { pulses, period };

always @(posedge clk) begin
  last <= sclk;
  count <= count + 1;
  if (sclk && !last) begin
    pulses <= pulses + 1;
    period <= count + 1;
    count <= 0;
  end
end

endmodule

// What a WS2812B sees on its pin. The limits are those of the data sheet: bit 0
// high 250 to 550 ns and low 700 to 1000 ns, bit 1 high 650 to 950 ns and low 300 to
// 600 ns, a frame ends after 300 us low. A frame is 24 bits: green, red, blue.
// bad counts wrong times and frames of another length.
module ws2812_meter
#(
  parameter CLOCK = 27000000    // clk in Hz
)
(
  input             clk,
  input             din,
  output reg [23:0] color = 0,    // red, green, blue
  output reg [7:0]  frames = 0,
  output reg [7:0]  bad = 0
);

localparam KHZ = CLOCK / 1000;
localparam END_CLKS = 300 * KHZ / 1000;
// Whole clocks inside the limits: nanoseconds to clocks, rounded up and down.
localparam H0_MIN = (250 * KHZ + 999999) / 1000000, H0_MAX = 550 * KHZ / 1000000;
localparam L0_MIN = (700 * KHZ + 999999) / 1000000, L0_MAX = 1000 * KHZ / 1000000;
localparam H1_MIN = (650 * KHZ + 999999) / 1000000, H1_MAX = 950 * KHZ / 1000000;
localparam L1_MIN = (300 * KHZ + 999999) / 1000000, L1_MAX = 600 * KHZ / 1000000;

reg        last = 0;
reg [$clog2(END_CLKS):0] count = 0;     // clocks at this level
reg        one = 0;             // the last bit was 1
reg [4:0]  bits = 0;
reg [23:0] shift = 0;
reg        wrong;

wire rise = din && !last;
wire fall = !din && last;
wire frame_end = !din && !last && count == END_CLKS;

always @* begin
  wrong = 0;
  if (fall) wrong = !((count >= H0_MIN && count <= H0_MAX) || (count >= H1_MIN && count <= H1_MAX));
  if (rise && bits != 0)
    wrong = one ? !(count >= L1_MIN && count <= L1_MAX) : !(count >= L0_MIN && count <= L0_MAX);
  if (frame_end) wrong = bits != 0 && bits != 24;
end

always @(posedge clk) begin
  last <= din;
  if (din != last) count <= 1;
  else if (count != END_CLKS + 1) count <= count + 1;

  if (fall) begin
    one   <= count >= H1_MIN;
    shift <= { shift[22:0], count >= H1_MIN };
    if (bits != 25) bits <= bits + 1;
  end

  if (frame_end) begin
    if (bits == 24) begin
      color  <= { shift[15:8], shift[23:16], shift[7:0] };
      frames <= frames + 1;
    end
    bits <= 0;
  end

  if (wrong && bad != 8'hff) bad <= bad + 1;
end

endmodule

// SD card in SPI mode, as much as ../src/sd_card.v uses. It ignores the first
// CMD0, checks the checksum of the next one, is busy for the first two CMD1, and
// sends 3 bytes before the data of a sector, as real cards may.
module sd_device
(
  input clk,
  input cs,
  input sclk,
  input in,
  output out
);

// Vectors of bank 0 (0x00ffd0 to 0x00ffff): entry n is 0x4e00 + 4 * n.
// 0x00c000: JMP 0x4e80.
function [7:0] sd_byte(input [23:0] a);
  reg [16:0] mix;
  begin
  mix = a[23:16] * { a[7:0], 1'b1 };       // each bit of the bank changes many bytes
  if (a >= 24'h00ffd0 && a <= 24'h00ffff)
    sd_byte = a[0] ? 8'h4e : { 1'b0, a[5:1] - 5'd8, 2'b00 };
  else if (a >= 24'h00c000 && a <= 24'h00c002)
    sd_byte = a[1:0] == 0 ? 8'h4c : a[1:0] == 1 ? 8'h80 : 8'h4e;
  else
    sd_byte = (a[7:0] * 8'd29 + a[15:8] * 8'd7 + 8'h35) ^ (mix[11:4] + (a[7:0] & a[15:8]));
  end
endfunction

reg        sclk_before = 0;
reg [2:0]  bits = 0;
reg [7:0]  in_shift = 0;
reg [7:0]  out_shift = 8'hff;
reg [2:0]  command_bytes = 0;   // bytes of the command so far
reg [5:0]  command = 0;
reg [31:0] argument = 0;
reg [7:0]  check = 0;           // last byte of the command
reg [9:0]  answer = 0;          // bytes sent after the command
reg        answering = 0;
reg        reset_seen = 0;      // the first CMD0 was ignored
reg        idle = 0;            // CMD0 was accepted
reg [1:0]  init_count = 0;
wire [7:0] in_byte = { in_shift[6:0], in };
reg  [7:0] r1;
assign out = cs ? 1'b1 : out_shift[7];

always @* case (command)
  0:  r1 = !reset_seen ? 8'hff : check == 8'h95 ? 8'h01 : 8'h09;
  1:  r1 = !idle ? 8'h05 : init_count == 2 ? 8'h00 : 8'h01;
  17: r1 = idle && init_count == 2 && argument[31:24] == 0 && argument[8:0] == 0 ? 8'h00 : 8'h40;
  default: r1 = 8'h04;
endcase

wire [9:0] data_index = answer - 10'd5;

always @(posedge clk) begin
  sclk_before <= sclk;
  if (cs) begin
    bits <= 0;
    out_shift <= 8'hff;
    command_bytes <= 0;
    answering <= 0;
    answer <= 0;
  end else if (sclk && !sclk_before) begin
    in_shift <= in_byte;
    bits <= bits + 1;
    if (bits == 7 && !answering) begin
      if (command_bytes == 0) begin
        if (in_byte[7:6] == 2'b01) begin
          command <= in_byte[5:0];
          command_bytes <= 1;
        end
      end else begin
        if (command_bytes <= 4) argument <= { argument[23:0], in_byte };
        else check <= in_byte;
        command_bytes <= command_bytes + 1;
        if (command_bytes == 5) answering <= 1;
      end
    end
  end else if (!sclk && sclk_before) begin
    out_shift <= { out_shift[6:0], 1'b1 };
    if (bits == 0) begin
      out_shift <= 8'hff;
      if (answering) begin
        if (answer != 10'h3ff) answer <= answer + 1;
        if (answer == 1) begin
          out_shift <= r1;
          if (command == 0) begin reset_seen <= 1; if (reset_seen && check == 8'h95) idle <= 1; end
          if (command == 1 && idle && init_count != 2) init_count <= init_count + 1;
        end
        if (command == 17 && answer == 4) out_shift <= 8'hfe;
        if (command == 17 && answer >= 5 && answer < 5 + 512)
          out_shift <= sd_byte({ argument[23:9], data_index[8:0] });
      end
    end
  end
end

endmodule
