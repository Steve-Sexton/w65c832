// Test wrapper for tb/compare/run.py: one CPU with the ports of its memory on the outside.
// The old and the new CPU each get their own copy of it. cmp_main.cpp is the memory.
//
// The defines come from run.py, which looks at the source of the CPU:
//   EARLY_PORTS   memory_bus has early_address, early_data_in, early_write and bus_fast

module cmp_top
(
  input raw_clk,
  input reset,                  // 1 = the reset button is pressed
  input select,                 // the program after reset: 1 = 0x4000, 0 = 0xc000
  input irq, input nmi,

  // Start values of the registers. They are taken on the rising edge of load.
  input load,
  input [15:0] i_pc, input [15:0] i_s, input [9:0] i_flags,
  input [31:0] i_a, input [31:0] i_x, input [31:0] i_y,
  input [7:0] i_dbr, input [15:0] i_d, input [7:0] i_pbr,

  output o_start, output o_step,
  output [15:0] o_pc, output [15:0] o_s, output [9:0] o_flags,
  output [31:0] o_a, output [31:0] o_x, output [31:0] o_y,
  output [7:0] o_dbr, output [15:0] o_d, output [7:0] o_pbr,

  // The bus. See module memory_bus below.
  output [23:0] address, output [7:0] data_in, output enable, output write,
  output early, output [23:0] early_address, output [7:0] early_data_in, output early_write,
  input [7:0] data_out, input halt, input fast
);

wire [15:0] unused;

w65c832 dut
(
  .raw_clk(raw_clk), .irq(irq), .nmi(nmi),
  .sd_card_di(unused[0]), .sd_card_do(1'b0), .sd_card_clk(unused[1]), .sd_card_cs(unused[2]),
  .speaker_p(unused[3]), .speaker_m(unused[4]),
  .ioport_0(unused[5]), .ioport_1(unused[6]), .ioport_2(unused[7]), .ioport_3(unused[8]), .ioport_4(unused[9]),
  .button_reset(!reset), .button_halt(1'b1), .button_program_select(select), .button_0(1'b1),
  .spi_clk_0(unused[10]), .spi_mosi_0(unused[11]), .spi_miso_0(1'b0),
  .spi_cs_1(unused[12]), .spi_clk_1(unused[13]), .spi_mosi_1(unused[14]), .spi_miso_1(1'b0),
  .uart_tx_0(unused[15]), .uart_rx_0(1'b1)
);

// ============================================================================================
// THE END OF AN INSTRUCTION. This is the only part of the test that knows the inside of the CPU.
// When a new CPU has other states or registers, change it here (with `ifdef if the old CPU must
// keep its form). What the rest of the test expects:
//
// o_start  1 for one clock for each instruction: the last one is done and the next one starts.
//          In this clock:
//          - o_pc and o_pbr are the address of the next instruction, and the other o_ outputs are
//            the registers as this instruction will see them (X and Y already cut to their width),
//          - all accesses of the last instruction were on the bus,
//          - the CPU has decided that it takes no interrupt before this instruction.
//          An interrupt entry is no instruction. After it comes the start of the handler.
// o_step   1 in each clock whose edge moves the CPU. An access of the bus is new in the clock
//          after such an edge. In all other clocks it is still the access of the clock before.
//          Here it does not look at bus_halt. cmp_main.cpp does that.
// load     puts the CPU between two instructions with these registers and with no interrupt.
assign o_start = dut.state == dut.STATE_FETCH_OP_1 && dut.cpu_enable;
assign o_step  = dut.cpu_enable;

assign { o_pbr, o_pc }              = { dut.pbr, dut.pc };
assign { o_a, o_x, o_y }            = { dut.reg_a, dut.reg_x, dut.reg_y };
assign { o_s, o_d, o_dbr, o_flags } = { dut.sp, dut.dr, dut.dbr, dut.flags[9:0] };

always @(posedge load) begin
  dut.state            <= dut.STATE_FETCH_OP_0;
  dut.waited           <= 1;
  dut.mem_bus_enable   <= 0;
  dut.mem_write_enable <= 0;
  dut.mem_bus_reset    <= 0;
  dut.nmi_pending      <= 0;
  dut.nmi_last         <= 0;
  dut.irq_masked       <= i_flags[2];
  dut.flags            <= { 1'b0, i_flags };
  dut.pc    <= i_pc;
  dut.pbr   <= i_pbr;
  dut.reg_a <= i_a;
  dut.reg_x <= i_x;
  dut.reg_y <= i_y;
  dut.sp    <= i_s;
  dut.dr    <= i_d;
  dut.dbr   <= i_dbr;
end
// ============================================================================================

assign address = dut.memory_bus_0.address;
assign data_in = dut.memory_bus_0.data_in;
assign enable  = dut.memory_bus_0.bus_enable;
assign write   = dut.memory_bus_0.write_enable;
`ifdef EARLY_PORTS
assign early         = 1;
assign early_address = dut.memory_bus_0.early_address;
assign early_data_in = dut.memory_bus_0.early_data_in;
assign early_write   = dut.memory_bus_0.early_write;
`else
assign early         = 0;
assign early_address = 0;
assign early_data_in = 0;
assign early_write   = 0;
`endif

endmodule

// In place of src/memory_bus.v. It only connects the CPU to the ports of cmp_top.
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
`ifdef EARLY_PORTS
  input [23:0] early_address,
  input  [7:0] early_data_in,
  input  early_write,
  output bus_fast,
`endif
  input  clk,
  input  raw_clk,
  output speaker_p, output speaker_m,
  output ioport_0, output ioport_1, output ioport_2, output ioport_3, output ioport_4,
  input  button_0,
  output spi_clk_0, output spi_mosi_0, input spi_miso_0,
  output spi_cs_1, output spi_clk_1, output spi_mosi_1, input spi_miso_1,
  output uart_tx_0, input uart_rx_0,
  output sd_card_di, input sd_card_do, output sd_card_clk, output sd_card_cs,
  input  reset
);

assign data_out = cmp_top.data_out;
assign bus_halt = cmp_top.halt;
`ifdef EARLY_PORTS
assign bus_fast = cmp_top.fast;
`endif
assign { speaker_p, speaker_m, ioport_0, ioport_1, ioport_2, ioport_3, ioport_4, spi_clk_0, spi_mosi_0,
         spi_cs_1, spi_clk_1, spi_mosi_1, uart_tx_0, sd_card_di, sd_card_clk, sd_card_cs } = 0;

endmodule
