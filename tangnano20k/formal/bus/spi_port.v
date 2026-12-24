// One SPI port as a program sees it: the registers TX, CTRL, RX and DIVISOR,
// and one transfer on the pins for each start. The byte on the pins is checked
// inside spi.v by fv_spi.vh.
module spi_port (
  input clk, write, first,              // a write, first clock of an access
  input start_reg, tx_reg, div_reg,     // address of CTRL, TX, DIVISOR
  input [7:0] data,
  input start, busy, on, accept,        // from peripherals.v and spi.v
  input [7:0] tx,
  input [2:0] divisor, last_div,        // now, and one clock ago
  input [8:0] waited,
  input [12:0] age,
  output [7:0] f_tx, output f_known, output [2:0] f_div,   // expected register values
  output must_be_busy, output must_be_idle
);
reg [7:0] r_tx; reg r_known = 0; reg [2:0] r_div = 0;
reg f_pend = 0;                         // a start was written and not used
reg f_wait = 0;                         // a start was written while the port was idle
reg [8:0] f_since = 9'd511;             // clocks since a start or divisor was written
wire go = write && start_reg && data[1];
assign f_tx = r_tx; assign f_known = r_known; assign f_div = r_div;
assign must_be_busy = f_wait || on;
assign must_be_idle = !on && f_since > 260;
always @(posedge clk) begin
  if (write && tx_reg) begin r_tx <= data; r_known <= 1; end
  if (write && div_reg) r_div <= data[2:0];
  if (go && first) f_pend <= 1; else if (accept) f_pend <= 0;
  if (accept) f_wait <= 0; else if (go && first && !start && !busy) f_wait <= 1;
  f_since <= go || (write && div_reg) ? 9'd0 : f_since == 511 ? f_since : f_since + 9'd1;
end
// Clocks that a start can still be on after the transfer began.
wire [1:0] late = !write ? 2'd2 : first ? 2'd0 : 2'd1;
`ALWAYS(clk) begin
  if (accept) begin
    `PROVE(P_spi_port_one_transfer_per_start, f_pend)
    if (r_known) `PROVE(P_spi_port_sends_tx, tx == r_tx)
  end
  `PROVE(P_spi_port_divisor, divisor == r_div)
  if (must_be_busy) `PROVE(P_spi_port_busy, start || busy)
  if (must_be_idle) `PROVE(P_spi_port_idle, !start && !busy)
  if (r_known) `LINK(L_port_tx, tx == r_tx)
  if (start && !f_pend) `LINK(L_port_late, on && age <= late)
  if (divisor != last_div) `LINK(L_port_new_div, f_since == 0)
  if (start && !busy) `LINK(L_port_since, f_since <= waited + 1)
  if (start && busy) `LINK(L_port_since_busy, f_since <= 257 + late)
  if (go && !first) `LINK(L_port_go, start && f_pend)
  if (f_wait) `LINK(L_port_wait, start && f_pend && !on)
  `COVER(port_start_while_busy, go && first && on)
  `COVER(port_must_be_idle, must_be_idle)
end
endmodule
