// The system design (tangnano20k/rtl/tang20k_system.v) for check.py, with nothing on its pins but the
// buttons, the interrupt pins and the serial port. ram.txt fills the RAM before the first clock.
module sim_top
(
  input         clk,
  input         reset,
  input         s1,
  input         s2,
  input         irq_n,
  input         rx,
  output        tx,
  output [23:0] rgb,
  output        read,             // the CPU reads a byte from RAM or ROM in this clock
  output        write,            // it starts to write a byte. It can go to RAM
  output [23:0] address,          // of the read
  output [23:0] write_address,
  output [7:0]  data              // of the write
);

tang20k_system #(.ROM_FILE ("rom.txt"), .CLOCK (`RAW_CLK_HZ)) dut (
  .clk (clk), .reset (reset), .s1 (s1), .s2 (s2), .led_n (), .uart_tx (tx), .uart_rx (rx),
  .sd_clk (), .sd_cmd (), .sd_dat0 (1'b1), .sd_dat3 (), .program_select (1'b1), .ioport (),
  .speaker_p (), .speaker_m (), .spi_clk_0 (), .spi_mosi_0 (), .spi_miso_0 (1'b1),
  .spi_cs_1 (), .spi_clk_1 (), .spi_mosi_1 (), .spi_miso_1 (1'b1),
  .irq_n (irq_n), .nmi_n (1'b1), .rgb_led ()
);

initial $readmemh("ram.txt", dut.w65c832_0.memory_bus_0.ram_0.memory);

assign rgb           = dut.rgb;
assign address       = dut.w65c832_0.memory_bus_0.address;
assign read          = dut.w65c832_0.memory_bus_0.bus_enable && !dut.w65c832_0.memory_bus_0.write_enable;
assign write         = dut.w65c832_0.memory_bus_0.ram_write_enable;
assign write_address = dut.w65c832_0.memory_bus_0.early_address;
assign data          = dut.w65c832_0.memory_bus_0.early_data_in;

endmodule
