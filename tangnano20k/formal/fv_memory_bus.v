// Formal model of memory_bus: same name, parameters and ports.
// A read returns any value. The harness keeps every value with its address, so
// a proof over this model covers every memory content (RAM, ROM, I/O).
//   default        no stall (bus_halt = 0), and all addresses are fast (bus_fast = 1), so
//                  the core makes a step on each clock
//   FV_STALL       bus_halt and bus_fast are any value on any clock
module memory_bus
#(
  parameter ROM_FILE = "rom.txt",
  parameter UART_CLKS_PER_BIT = 1250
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
  output speaker_p,
  output speaker_m,
  output ioport_0,
  output ioport_1,
  output ioport_2,
  output ioport_3,
  output ioport_4,
  input  button_0,
  output spi_clk_0,
  output spi_mosi_0,
  input  spi_miso_0,
  output spi_cs_1,
  output spi_clk_1,
  output spi_mosi_1,
  input  spi_miso_1,
  output uart_tx_0,
  input  uart_rx_0,
  output sd_card_di,
  input  sd_card_do,
  output sd_card_clk,
  output sd_card_cs,
`ifdef DEBUG_PORT
  input  [23:0] dbg_address,
  input  [7:0]  dbg_data_in,
  input  dbg_write,
  output [7:0]  dbg_data_out,
`endif
  input  reset
);

(* anyseq *) wire [7:0] any_data;
`ifdef FV_OPCODE
// The first read of a proof run returns the opcode of the task. All others
// return any value. (As an assignment, and not as an assumption, it lets the
// solver see the opcode as a constant.)
(* anyconst *) wire [7:0] f_op;
(* anyconst *) wire       f_fixed;   // 0 = the first read returns any value too
reg started = 0;
always @(posedge raw_clk) if (bus_enable && !write_enable) started <= 1;
assign data_out = (f_fixed && !started) ? f_op : any_data;
`else
assign data_out = any_data;
`endif

`ifdef FV_STALL
(* anyseq *) wire any_halt;
assign bus_halt = any_halt;
(* anyseq *) wire any_fast;
assign bus_fast = any_fast;
`else
assign bus_halt = 1'b0;
assign bus_fast = 1'b1;
`endif

assign { speaker_p, speaker_m, ioport_0, ioport_1, ioport_2, ioport_3, ioport_4,
         spi_clk_0, spi_mosi_0, spi_cs_1, spi_clk_1, spi_mosi_1, uart_tx_0,
         sd_card_di, sd_card_clk, sd_card_cs } = 0;

endmodule
