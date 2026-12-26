// Test wrapper for the SingleStepTests 65816 vectors.
// - Replaces module memory_bus with a model that calls the C++ memory
//   (synchronous on raw_clk with the early address, same as src/ram.v). No bus
//   stalls and no wait clocks.
// - On posedge load it writes the CPU registers and puts the state machine at
//   STATE_FETCH_OP_0. The reset delay is not run.
// The CPU source is not changed.

module sst_top
(
  input raw_clk,
  input load,
  input [15:0] i_pc, input [15:0] i_s, input [7:0] i_p, input i_e,
  input [15:0] i_a, input [15:0] i_x, input [15:0] i_y,
  input [7:0] i_dbr, input [15:0] i_d, input [7:0] i_pbr,
  output [5:0] o_state, output [7:0] o_ir,
  output [15:0] o_pc, output [15:0] o_s, output [10:0] o_flags,
  output [31:0] o_a, output [31:0] o_x, output [31:0] o_y,
  output [7:0] o_dbr, output [15:0] o_d, output [7:0] o_pbr
);

wire [14:0] unused;

w65c832 dut
(
  .raw_clk(raw_clk),
  .sd_card_di(unused[0]), .sd_card_do(1'b0), .sd_card_clk(unused[1]),
  .sd_card_cs(unused[2]), .speaker_p(unused[3]), .speaker_m(unused[4]),
  .ioport_0(unused[5]), .ioport_1(unused[6]), .ioport_2(unused[7]),
  .ioport_3(unused[8]), .ioport_4(unused[9]),
  .button_reset(1'b1), .button_halt(1'b1), .button_program_select(1'b1),
  .button_0(1'b1),
  .spi_clk_0(unused[10]), .spi_mosi_0(unused[11]), .spi_miso_0(1'b0),
  .spi_cs_1(unused[12]), .spi_clk_1(unused[13]), .spi_mosi_1(unused[14]),
  .spi_miso_1(1'b0), .uart_tx_0(), .uart_rx_0(1'b1)
);

always @(posedge load) begin
  dut.waited           <= 1;
  dut.state            <= dut.STATE_FETCH_OP_0;
  dut.mem_bus_enable   <= 0;
  dut.mem_write_enable <= 0;
  dut.pc    <= i_pc;
  dut.sp    <= i_s;
  dut.flags <= { 1'b0, 1'b1, i_e, i_p }; // pending = 0, E16 = 1, E8 = e
  dut.reg_a <= { 16'h0000, i_a };
  dut.reg_x <= { 16'h0000, i_x };
  dut.reg_y <= { 16'h0000, i_y };
  dut.dbr   <= i_dbr;
  dut.dr    <= i_d;
  dut.pbr   <= i_pbr;
end

assign o_state = dut.state;
assign o_ir    = dut.instruction;
assign o_pc    = dut.pc;
assign o_s     = dut.sp;
assign o_flags = dut.flags;
assign o_a     = dut.reg_a;
assign o_x     = dut.reg_x;
assign o_y     = dut.reg_y;
assign o_dbr   = dut.dbr;
assign o_d     = dut.dr;
assign o_pbr   = dut.pbr;

endmodule

module memory_bus
#(
  parameter ROM_FILE = "",         // not used
  parameter UART_CLKS_PER_BIT = 1  // not used
)
(
  input [23:0] address,
  input  [7:0] data_in,
  output [7:0] data_out,
  input  bus_enable,
  input  write_enable,
  output bus_halt,
  input [23:0] early_address,
  input  [7:0] early_data_in,
  input  early_write,
  output bus_fast,
  input  clk,
  input  raw_clk,
  output speaker_p, output speaker_m,
  output ioport_0, output ioport_1, output ioport_2, output ioport_3,
  output ioport_4,
  input  button_0,
  output spi_clk_0, output spi_mosi_0, input spi_miso_0,
  output spi_cs_1, output spi_clk_1, output spi_mosi_1, input spi_miso_1,
  output uart_tx_0, input uart_rx_0,
  output sd_card_di, input sd_card_do, output sd_card_clk, output sd_card_cs,
  input  reset
);

import "DPI-C" function int  sst_peek(input int address);   // the byte
import "DPI-C" function void sst_read(input int address);   // the CPU has read it
import "DPI-C" function void sst_write(input int address, input int data);

assign bus_halt = 0;
assign bus_fast = 1;
assign { speaker_p, speaker_m, ioport_0, ioport_1, ioport_2, ioport_3,
         ioport_4, spi_clk_0, spi_mosi_0, spi_cs_1, spi_clk_1, spi_mosi_1,
         uart_tx_0, sd_card_di, sd_card_clk, sd_card_cs } = 0;

// The core must not use read data without bus_enable: a wrong byte.
reg [7:0] read_data;
assign data_out = bus_enable && !write_enable ? read_data : ~read_data;

// Each write is one call of sst_write, and each clock of a read is one of sst_read.
always @(posedge raw_clk) begin
  if (early_write)
    sst_write({ 8'h00, early_address }, { 24'h000000, early_data_in });
  else
    read_data <= 8'(sst_peek({ 8'h00, early_address }));
  if (bus_enable && !write_enable)
    sst_read({ 8'h00, address });
end

endmodule
