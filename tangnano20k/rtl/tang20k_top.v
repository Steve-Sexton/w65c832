// Tang Nano 20K (GW2AR-LV18QN88C8/I7) top level for the W65C832 core: the pins, the clock
// and tang20k_system.v. build.py sets RAW_CLK_HZ, the clock of the CPU and all parts.
module tang20k_top
#(
  parameter ROM_FILE = "build/rom.txt"
)
(
  input        clk,                   // 27 MHz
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

wire clk_cpu, reset;
cpu_clock #(.CLOCK (`RAW_CLK_HZ)) cpu_clock_0(.clk_27(clk), .clk(clk_cpu), .reset(reset));

tang20k_system #(
  .ROM_FILE (ROM_FILE),
  .CLOCK    (`RAW_CLK_HZ)
) system
(
  .clk            (clk_cpu),
  .reset          (reset),
  .s1             (s1),
  .s2             (s2),
  .led_n          (led_n),
  .uart_tx        (uart_tx),
  .uart_rx        (uart_rx),
  .sd_clk         (sd_clk),
  .sd_cmd         (sd_cmd),
  .sd_dat0        (sd_dat0),
  .sd_dat3        (sd_dat3),
  .program_select (program_select),
  .ioport         (ioport),
  .speaker_p      (speaker_p),
  .speaker_m      (speaker_m),
  .spi_clk_0      (spi_clk_0),
  .spi_mosi_0     (spi_mosi_0),
  .spi_miso_0     (spi_miso_0),
  .spi_cs_1       (spi_cs_1),
  .spi_clk_1      (spi_clk_1),
  .spi_mosi_1     (spi_mosi_1),
  .spi_miso_1     (spi_miso_1),
  .irq_n          (irq_n),
  .nmi_n          (nmi_n),
  .rgb_led        (rgb_led)
);

endmodule
