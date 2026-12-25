// The monitor without the video: the CPU with its memory, run control, the values for the
// screen, and the painter. The output is a write port for the text memory of video_core.
module monitor_system
#(
  parameter ROM_FILE = "build/monitor_demo",
  parameter TABLE_FILE = "build/monitor_table",
  parameter CLOCK = 27000000,
  parameter UART_CLKS_PER_BIT = 234
)
(
  input         clk,
  input         reset,
  input  [2:0]  speed,            // see monitor_run.v
  input         irq,
  input         nmi,
  input         vblank,           // from the pixel clock
  output        text_write,
  output [12:0] text_address,
  output [7:0]  text_data,
  output [4:0]  ioport,
  output [23:0] rgb,
  output        uart_tx,
  input         uart_rx,
  output        sd_clk,
  output        sd_cmd,
  input         sd_dat0,
  output        sd_dat3
);

wire [229:0] dbg;
wire stop, full, copy, step, first, paint, painting, fetch, start;
wire [347:0] digits;
wire [24:0] changed, unused;
wire [30:0] facts;
wire [15:0] stack, window;
wire [2:0]  writes;
wire [95:0] write_address;
wire [15:0] mem_address;
wire [7:0]  mem_data;

monitor_run #(.CLOCK (CLOCK)) run(
  .clk      (clk),
  .reset    (reset),
  .speed    (speed),
  .vblank   (vblank),
  .fetch    (fetch),
  .start    (start),
  .stop     (stop),
  .full     (full),
  .copy     (copy),
  .step     (step),
  .first    (first),
  .paint    (paint),
  .painting (painting)
);

monitor_values values(
  .clk           (clk),
  .reset         (reset),
  .dbg           (dbg),
  .irq           (irq),
  .full          (full),
  .speed         (speed),
  .copy          (copy),
  .step          (step),
  .first         (first),
  .fetch         (fetch),
  .start         (start),
  .digits        (digits),
  .changed       (changed),
  .unused        (unused),
  .facts         (facts),
  .stack         (stack),
  .window        (window),
  .writes        (writes),
  .write_address (write_address)
);

monitor_paint #(.TABLE_FILE (TABLE_FILE)) painter(
  .clk           (clk),
  .start         (paint),
  .painting      (painting),
  .digits        (digits),
  .changed       (changed),
  .unused        (unused),
  .facts         (facts),
  .stack         (stack),
  .window        (window),
  .writes        (writes),
  .write_address (write_address),
  .mem_address   (mem_address),
  .mem_data      (mem_data),
  .cpu_write     (dbg[228]),
  .text_write    (text_write),
  .text_address  (text_address),
  .text_data     (text_data)
);

w65c832 #(
  .ROM_FILE          (ROM_FILE),
  .UART_CLKS_PER_BIT (UART_CLKS_PER_BIT)
) cpu(
  .raw_clk               (clk),
  .sd_card_di            (sd_cmd),
  .sd_card_do            (sd_dat0),
  .sd_card_clk           (sd_clk),
  .sd_card_cs            (sd_dat3),
  .speaker_p             (),
  .speaker_m             (),
  .ioport_0              (ioport[0]),
  .ioport_1              (ioport[1]),
  .ioport_2              (ioport[2]),
  .ioport_3              (ioport[3]),
  .ioport_4              (ioport[4]),
  .button_reset          (!reset),
  .button_halt           (1'b1),
  .button_program_select (1'b1),
  .button_0              (1'b1),
  .spi_clk_0             (),
  .spi_mosi_0            (),
  .spi_miso_0            (1'b1),
  .spi_cs_1              (),
  .spi_clk_1             (),
  .spi_mosi_1            (),
  .spi_miso_1            (1'b1),
  .uart_tx_0             (uart_tx),
  .irq                   (irq),
  .nmi                   (nmi),
  .rgb                   (rgb),
  .dbg_stop              (stop),
  .dbg                   (dbg),
  .dbg_mem_address       ({ 8'd0, mem_address }),
  .dbg_mem_data_in       (8'd0),
  .dbg_mem_write         (1'b0),
  .dbg_mem_data_out      (mem_data),
  .uart_rx_0             (uart_rx)
);

endmodule
