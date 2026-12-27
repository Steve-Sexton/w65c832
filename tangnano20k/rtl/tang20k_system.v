// The W65C832 core of ../src and the parts of the Tang Nano 20K around it, on one clock.
// tang20k_top.v and iotest_top.v make the clock and the reset.
//
//   S1 (high when pressed)  CPU reset
//   S2 (high when pressed)  BUTTON, bit 0 of 0x8000
//   led_n[0]                PORT0 bit 0 (0x8008), led_n[4:1] PORT1 bits 3:0
//   led_n[5]                SD card selected
//   uart_tx / uart_rx       USB serial port, 115200 baud, 8N1
//   sd_*                    microSD slot in SPI mode (bank 3 and up)
//   rgb_led           color LED (WS2812), registers 0x8014 to 0x8016
//   irq_n / nmi_n           interrupt requests on header pins 27 and 28, low =
//                           request. The vectors are in bank 3, on the SD card.
//                           The math unit (define MATH_UNIT) has the same IRQ. irq_n is a level,
//                           so the handler looks at DONE of the unit, and no request is lost
// The SPI, speaker and I/O pins are the ones of ../tangnano20k.cst, but
// spi_clk_1 is on pin 72: the color LED has pin 79.
module tang20k_system
#(
  parameter ROM_FILE = "build/rom.txt",
  parameter CLOCK = 27000000,         // clk in Hz
  parameter UART_CLKS_PER_BIT = (CLOCK + 57600) / 115200
)
(
  input        clk,
  input        reset,                 // synchronous to clk
  input        s1,
  input        s2,
  output [5:0] led_n,
  output       uart_tx,
  input        uart_rx,
  output       sd_clk,
  output       sd_cmd,
  input        sd_dat0,
  output       sd_dat3,
  input        program_select,
  output [4:0] ioport,
  output       speaker_p,
  output       speaker_m,
  output       spi_clk_0,
  output       spi_mosi_0,
  input        spi_miso_0,
  output       spi_cs_1,
  output       spi_clk_1,
  output       spi_mosi_1,
  input        spi_miso_1,
  input        irq_n,
  input        nmi_n,
  output       rgb_led
);

// The buttons, interrupt pins and the serial input are not synchronous to clk.
reg [1:0] s1_sync = 2'b11; // start in reset
reg [1:0] s2_sync = 0;
reg [1:0] rx_sync = 2'b11;
reg [1:0] irq_sync = 0;
reg [1:0] nmi_sync = 0;

always @(posedge clk) begin
  s1_sync <= { s1_sync[0], s1 };
  s2_sync <= { s2_sync[0], s2 };
  rx_sync <= { rx_sync[0], uart_rx };
  irq_sync <= { irq_sync[0], ~irq_n };
  nmi_sync <= { nmi_sync[0], ~nmi_n };
end

assign led_n = ~{ ~sd_dat3, ioport };

// Color LED (WS2812): the registers 0x8014 to 0x8016.
wire [23:0] rgb;
ws2812 #(.CLOCK (CLOCK)) ws2812_0(.clk(clk), .rgb(rgb), .out(rgb_led));

// The IRQ of the CPU: the pin, or the math unit.
`ifdef MATH_UNIT
wire math_irq;
wire cpu_irq = irq_sync[1] || math_irq;
`else
wire cpu_irq = irq_sync[1];
`endif

w65c832 #(
  .ROM_FILE          (ROM_FILE),
  .UART_CLKS_PER_BIT (UART_CLKS_PER_BIT)
) w65c832_0
(
  .raw_clk               (clk),
  .sd_card_di            (sd_cmd),
  .sd_card_do            (sd_dat0),
  .sd_card_clk           (sd_clk),
  .sd_card_cs            (sd_dat3),
  .speaker_p             (speaker_p),
  .speaker_m             (speaker_m),
  .ioport_0              (ioport[0]),
  .ioport_1              (ioport[1]),
  .ioport_2              (ioport[2]),
  .ioport_3              (ioport[3]),
  .ioport_4              (ioport[4]),
  .button_reset          (~(s1_sync[1] || reset)),
  .button_halt           (1'b1),
  .button_program_select (program_select),
  .button_0              (~s2_sync[1]),
  .spi_clk_0             (spi_clk_0),
  .spi_mosi_0            (spi_mosi_0),
  .spi_miso_0            (spi_miso_0),
  .spi_cs_1              (spi_cs_1),
  .spi_clk_1             (spi_clk_1),
  .spi_mosi_1            (spi_mosi_1),
  .spi_miso_1            (spi_miso_1),
  .uart_tx_0             (uart_tx),
  .irq                   (cpu_irq),
  .nmi                   (nmi_sync[1]),
`ifdef MATH_UNIT
  .math_irq              (math_irq),
`endif
  .rgb                   (rgb),
  .uart_rx_0             (rx_sync[1])
);

endmodule
