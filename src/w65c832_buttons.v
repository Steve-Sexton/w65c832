// The top module of the builds of ../Makefile (iceFUN and tang_nano): the W65C832 with
// two registers behind the reset button and behind the halt button.
//
// The buttons can change at any time. In the core they reach the address and the write
// signal of the RAM with no register between, so a change at a clock edge could write a
// wrong byte. Two registers in a row give the core a value that changes only at the clock
// edge. A press comes 2 clocks later. The other two buttons do not reach these signals.
//
// The designs of tangnano20k/rtl do not use this file: they have their own registers.
module w65c832_buttons
(
`ifndef TANG_NANO
  output [7:0] leds,
  output [3:0] column,
`endif
  input  raw_clk,
  output sd_card_di,
  input  sd_card_do,
  output sd_card_clk,
  output sd_card_cs,
  output speaker_p,
  output speaker_m,
  output ioport_0,
  output ioport_1,
  output ioport_2,
  output ioport_3,
  output ioport_4,
  input  button_reset,
  input  button_halt,
  input  button_program_select,
  input  button_0,
  output spi_clk_0,
  output spi_mosi_0,
  input  spi_miso_0,
  output spi_cs_1,
  output spi_clk_1,
  output spi_mosi_1,
  input  spi_miso_1,
  output uart_tx_0,
  input  uart_rx_0
);

// 0 = pressed. The start value 0 holds the core in reset for the first two clocks.
reg [1:0] reset_sync = 0;
reg [1:0] halt_sync = 0;

always @(posedge raw_clk) begin
  reset_sync <= { reset_sync[0], button_reset };
  halt_sync  <= { halt_sync[0], button_halt };
end

w65c832 core(
`ifndef TANG_NANO
  .leds                  (leds),
  .column                (column),
`endif
  .raw_clk               (raw_clk),
  .sd_card_di            (sd_card_di),
  .sd_card_do            (sd_card_do),
  .sd_card_clk           (sd_card_clk),
  .sd_card_cs            (sd_card_cs),
  .speaker_p             (speaker_p),
  .speaker_m             (speaker_m),
  .ioport_0              (ioport_0),
  .ioport_1              (ioport_1),
  .ioport_2              (ioport_2),
  .ioport_3              (ioport_3),
  .ioport_4              (ioport_4),
  .button_reset          (reset_sync[1]),
  .button_halt           (halt_sync[1]),
  .button_program_select (button_program_select),
  .button_0              (button_0),
  .spi_clk_0             (spi_clk_0),
  .spi_mosi_0            (spi_mosi_0),
  .spi_miso_0            (spi_miso_0),
  .spi_cs_1              (spi_cs_1),
  .spi_clk_1             (spi_clk_1),
  .spi_mosi_1            (spi_mosi_1),
  .spi_miso_1            (spi_miso_1),
  .uart_tx_0             (uart_tx_0),
  .uart_rx_0             (uart_rx_0)
);

endmodule
