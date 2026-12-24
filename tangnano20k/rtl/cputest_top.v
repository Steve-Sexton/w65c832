// Test builds for the Tang Nano 20K: the CPU of ../src with one of two
// replacements for memory_bus.v that a PC controls over USB:
//   cputest_memory_bus.v  64 KB of RAM, runs whole programs
//   sst_memory_bus.v      runs single instructions from test vectors
module cputest_top
(
  input        clk,
  output [5:0] led_n,
  output       uart_tx,
  input        uart_rx,
  output       rgb_led
);

wire run, busy, irq, nmi;
reg [24:0] blink = 0;
reg [1:0]  rx_sync = 2'b11;

always @(posedge clk) begin
  blink   <= blink + 1;
  rx_sync <= { rx_sync[0], uart_rx };
end

assign led_n = ~{ blink[24], 1'b0, nmi, irq, busy, run };

// Color LED (WS2812): the command 'L' of the memory module sets it.
wire [23:0] rgb;
ws2812 ws2812_0(.clk(clk), .rgb(rgb), .out(rgb_led));

w65c832 #(.UART_CLKS_PER_BIT (27)) w65c832_0
(
  .raw_clk               (clk),
  .sd_card_do            (1'b1),
  .ioport_0              (run),   // the memory module holds the CPU in reset
  .ioport_1              (busy),
  .ioport_2              (irq),   // and drives the interrupt inputs
  .ioport_3              (nmi),
  .irq                   (irq),
  .nmi                   (nmi),
  .button_reset          (run),
  .button_halt           (1'b1),
  .button_program_select (1'b1),
  .button_0              (1'b1),
  .spi_miso_0            (1'b1),
  .spi_miso_1            (1'b1),
  .uart_tx_0             (uart_tx),
  .rgb                   (rgb),
  .uart_rx_0             (rx_sync[1])
);

endmodule
