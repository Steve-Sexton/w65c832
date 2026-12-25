// Models of the four targets, for the proof of memory_bus.v alone: same ports,
// outputs with any value. The model of rom has one fixed byte at any address
// f_a and answers one clock later, as rom.v does (P_rom_read).
`ifndef REAL_RAM
module ram (input [11:0] address, input [7:0] data_in, output [7:0] data_out, input write_enable, input clk);
`ANYSEQ(8, any, clk)
assign data_out = any;
endmodule
`endif

module rom #(parameter ROM_FILE = "") (input [11:0] address, output reg [7:0] data_out, input clk);
`ANYSEQ(8, any, clk)
`ANYCONST(12, f_a)
`ANYCONST(8, f_byte)
wire file_ok = ROM_FILE == "fv_rom.hex";
always @(posedge clk) data_out <= address == f_a ? f_byte : any;
endmodule

module peripherals #(parameter UART_CLKS_PER_BIT = 1, parameter CLOCK = 1) (
  input enable, input [5:0] address, input [7:0] data_in, output [7:0] data_out, input write_enable,
  input clk, input raw_clk, output speaker_p, output speaker_m,
  output ioport_0, output ioport_1, output ioport_2, output ioport_3, output ioport_4, input button_0,
  output spi_clk_0, output spi_mosi_0, input spi_miso_0, output spi_cs_1, output spi_clk_1, output spi_mosi_1,
  input spi_miso_1, output uart_tx_0, input uart_rx_0, input [7:0] load_count, input reset);
`ANYSEQ(8, any, raw_clk)
`ANYSEQ(13, pins, raw_clk)
assign data_out = any;
assign { spi_cs_1, speaker_p, speaker_m, ioport_0, ioport_1, ioport_2, ioport_3, ioport_4, spi_clk_0, spi_mosi_0,
         spi_clk_1, spi_mosi_1, uart_tx_0 } = pins;
wire [3:0] in = { button_0, spi_miso_0, spi_miso_1, uart_rx_0 };
wire param_ok = UART_CLKS_PER_BIT == 77 && CLOCK == 88;
endmodule

module sd_card #(parameter CLOCK = 1) (input [23:0] address, output [7:0] data_out, output busy, output spi_cs,
  output spi_clk, output spi_do, output [7:0] load_count, input spi_di, input enable, input clk, input reset);
`ANYSEQ(8, any, clk)
`ANYSEQ(8, any_count, clk)
`ANYSEQ(4, pins, clk)
assign data_out = any;
assign load_count = any_count;
assign { busy, spi_cs, spi_clk, spi_do } = pins;
wire param_ok = CLOCK == 88;
endmodule

module sd_cache #(parameter CLOCK = 1, parameter SECTORS = 1) (input [23:0] address, output [7:0] data_out, output busy, output spi_cs,
  output spi_clk, output spi_do, output [7:0] load_count, input spi_di, input enable, input clk, input reset);
`ANYSEQ(8, any, clk)
`ANYSEQ(8, any_count, clk)
`ANYSEQ(4, pins, clk)
assign data_out = any;
assign load_count = any_count;
assign { busy, spi_cs, spi_clk, spi_do } = pins;
wire param_ok = CLOCK == 88 && SECTORS == 4;
endmodule
