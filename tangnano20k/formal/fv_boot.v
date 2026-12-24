// Power-up: with the initial values of its registers the core starts in
// STATE_RESET, with the bus idle and the bus reset active. The check is put
// inside the core copy by run.py (BOOT_CHECK), because "flatten" with hierconn
// drops the initial values.
module fv_boot (input clk, input irq, input nmi);
w65c832 dut (
  .raw_clk(clk), .irq(irq), .nmi(nmi),
  .button_reset(1'b1), .button_halt(1'b1), .button_program_select(1'b1), .button_0(1'b1),
  .sd_card_do(1'b0), .spi_miso_0(1'b0), .spi_miso_1(1'b0), .uart_rx_0(1'b1)
);
endmodule
