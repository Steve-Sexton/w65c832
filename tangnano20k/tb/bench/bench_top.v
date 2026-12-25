// The CPU core with the real memory bus, for run.py. The probes at the end are the only
// lines that look into the CPU. A new CPU can need other probes, and nothing else.
//   p_step    the CPU ends a bus access in this clock (it takes the data)
//   p_first   the CPU begins an instruction in this clock
// run.py takes BENCH_FETCH from the source: the number of STATE_FETCH_OP_0. It checks the
// number of instructions of each program, so a wrong p_first is found.
module bench_top
(
  input         raw_clk,
  input         button_reset,
  input         program_select,
  input         sd_do,
  output        sd_di,
  output        sd_clk,
  output        sd_cs,
  output        spi_clk,
  output        spi_mosi,
  output        uart_tx,
  output        p_first,
  output        p_step,
  output        p_enable,
  output        p_write,
  output        p_halt,
  output [23:0] p_address,
  output [7:0]  p_data
);

w65c832 #(.ROM_FILE ("rom.txt"), .UART_CLKS_PER_BIT (`BENCH_CLKS_PER_BIT)) dut (
  .raw_clk               (raw_clk),
  .sd_card_di            (sd_di),
  .sd_card_do            (sd_do),
  .sd_card_clk           (sd_clk),
  .sd_card_cs            (sd_cs),
  .speaker_p             (),
  .speaker_m             (),
  .ioport_0              (),
  .ioport_1              (),
  .ioport_2              (),
  .ioport_3              (),
  .ioport_4              (),
  .button_reset          (button_reset),
  .button_halt           (1'b1),
  .button_program_select (program_select),
  .button_0              (1'b1),
  .spi_clk_0             (spi_clk),
  .spi_mosi_0            (spi_mosi),
  .spi_miso_0            (1'b1),
  .spi_cs_1              (),
  .spi_clk_1             (),
  .spi_mosi_1            (),
  .spi_miso_1            (1'b1),
  .uart_tx_0             (uart_tx),
  .irq                   (1'b0),
  .nmi                   (1'b0),
`ifdef RGB_LED
  .rgb                   (),
`endif
  .uart_rx_0             (1'b1)
);

// The pins of the bus.
assign p_enable  = dut.memory_bus_0.bus_enable;
assign p_write   = dut.memory_bus_0.write_enable;
assign p_halt    = dut.memory_bus_0.bus_halt;
assign p_address = dut.memory_bus_0.address;
assign p_data    = dut.memory_bus_0.data_in;
// The CPU.
assign p_step    = p_enable && !p_halt && dut.cpu_enable;
assign p_first   = !p_halt && dut.cpu_enable && dut.state == `BENCH_FETCH;

endmodule
