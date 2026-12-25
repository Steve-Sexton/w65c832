// Takes the place of memory_bus.v in the benches: 64 KB of flat memory, bits 23:16 of the
// address do not count. The second port is as in monitor_memory_bus.v: no data (garbage)
// when the CPU wrote in the clock of the address.
module memory_bus
#(
  parameter ROM_FILE = "unused",
  parameter UART_CLKS_PER_BIT = 234
)
(
  input [23:0] address, input [7:0] data_in, output reg [7:0] data_out,
  input bus_enable, input write_enable, output bus_halt, input clk, input raw_clk,
  output speaker_p, output speaker_m,
  output ioport_0, output ioport_1, output ioport_2, output ioport_3, output ioport_4,
  input button_0,
  output spi_clk_0, output spi_mosi_0, input spi_miso_0,
  output spi_cs_1, output spi_clk_1, output spi_mosi_1, input spi_miso_1,
  output uart_tx_0, input uart_rx_0,
  output sd_card_di, input sd_card_do, output sd_card_clk, output sd_card_cs,
  output [23:0] rgb,
  input [23:0] dbg_address, input [7:0] dbg_data_in, input dbg_write, output reg [7:0] dbg_data_out,
  input reset
);
assign bus_halt = 0;
reg [7:0] memory [0:65535];
reg read_only = 0;                 // the bench: ignore the writes of the CPU
always @(posedge raw_clk) begin
  if (write_enable) begin
    if (!read_only) memory[address[15:0]] <= data_in;
  end else
    data_out <= memory[address[15:0]];
  dbg_data_out <= write_enable ? $random : memory[dbg_address[15:0]];
end
endmodule
