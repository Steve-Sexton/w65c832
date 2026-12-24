// spi: a slave of SPI mode 0, MSB first, on the pins.
// The proof uses the full 8 bit div_count from any start value.
`ANYSEQ(8, f_any, raw_clk)                  // the next byte of the slave
wire f_accept = step && state == STATE_IDLE && start;   // a transfer begins
reg f_init = 1;                             // first clock after power-up
reg f_on = 0;                               // transfer in progress
reg f_had = 0;                              // there was a transfer
reg [7:0] f_tx, f_slave;                    // byte to send, byte of the slave
reg [7:0] f_got;                            // what the slave sampled
reg [3:0] f_rises = 0;                      // SCLK pulses of this transfer
reg f_sclk = 0, f_mosi = 0;
reg [2:0] f_div = 0; reg f_same = 0;           // divisor did not change in this transfer
reg [8:0] f_len = 0, f_set = 0, f_wait = 0; // clocks: SCLK level, MOSI stable, start waits
reg [12:0] f_age = 0;                       // clocks since the transfer began

wire f_rise = sclk && !f_sclk;
wire f_edge = sclk != f_sclk;
wire [3:0] f_n = f_rises + f_rise;
wire [7:0] f_in = f_rise ? { f_got[6:0], mosi } : f_got;
wire f_const = f_same && divisor == f_div;
// Raw clocks in half an SCLK period: 1 for divisor 0, else 2^(divisor+1).
wire [8:0] f_half = divisor == 0 ? 9'd1 : 9'd2 << divisor;
wire [8:0] f_len_now = f_edge ? 9'd1 : f_len == 9'h1ff ? f_len : f_len + 9'd1;
wire [8:0] f_set_now = mosi != f_mosi ? 9'd1 : f_set == 9'h1ff ? f_set : f_set + 9'd1;

always @(posedge raw_clk) begin
  f_init <= 0;
  f_sclk <= sclk; f_mosi <= mosi; f_div <= divisor;
  f_len <= f_len_now; f_set <= f_set_now;
  f_wait <= start && !busy ? (divisor == f_div ? f_wait + 9'd1 : 9'd1) : 9'd0;
  if (f_accept) begin
    f_on <= 1; f_had <= 1; f_tx <= data_tx; f_slave <= f_any; f_rises <= 0;
    f_same <= 1; f_age <= 0;
  end else begin
    if (step && state == STATE_IDLE) f_on <= 0;
    f_rises <= f_n; f_got <= f_in; f_same <= f_const; f_age <= f_age + (f_age != 13'h1fff);
  end
end

// The slave holds its bit while SCLK is high. At other times MISO is any value.
wire f_need = f_on && sclk && f_n >= 1 && f_n <= 8;
wire f_miso = f_slave[8 - f_n];

`ALWAYS(raw_clk) begin
  if (f_init) `ASSUME(A_spi_power_up_low, !sclk && !busy && !mosi)
  if (f_need) `ASSUME(A_spi_slave, miso == f_miso)

  // ---- properties, on the pins ----
  if (f_had && (!busy || f_accept)) begin                // the transfer is complete
    `PROVE(P_spi_8_pulses, f_n == 8)
    `PROVE(P_spi_byte_out, f_in == f_tx)
    `PROVE(P_spi_byte_in, data_rx == f_slave)
  end
  if (f_on) `PROVE(P_spi_busy_covers_transfer, busy)
  if (!busy) `PROVE(P_spi_quiet_when_not_busy, !sclk)
  if (f_rise) `PROVE(P_spi_no_extra_pulse, f_on && f_n <= 8)
  if (sclk) `PROVE(P_spi_mosi_stable_while_high, mosi == f_mosi)
  if (f_edge && f_const && (f_n > 1 || !sclk)) `PROVE(P_spi_half_period, f_len == f_half)
  if (f_rise && f_const) `PROVE(P_spi_mosi_setup, f_set >= f_half)
  if (f_on && f_const) `PROVE(P_spi_busy_ends, f_age < 18 * f_half)
  if (divisor == f_div) `PROVE(P_spi_start_is_seen, f_wait < f_half || busy)
  `COVER(spi_transfer_done, f_on && state == STATE_IDLE)
  `COVER(spi_slowest, f_on && state == STATE_IDLE && divisor == 7)
  `COVER(spi_fastest, f_on && state == STATE_IDLE && divisor == 0)
  `COVER(spi_divisor_changes, f_on && !f_const && state == STATE_IDLE)
  `COVER(spi_no_gap, f_on && f_accept)
end

// for fv_peripherals.vh (a register with a start value needs a wire: see run.py)
wire s_on = f_on, s_had = f_had;
wire [8:0] s_wait = f_wait;
wire [2:0] s_div = f_div;
wire [12:0] s_age = f_age;

// ---- relations for the induction ----
wire [3:0] f_k = count == 0 ? 4'd8 : { 1'b0, count };    // bits begun (CLOCK_1, LAST)
wire [7:0] f_ph = divisor == 0 ? 8'd0 : (div_count - (div_mask >> 1) - 8'd1) & div_mask;   // clocks since the last step
wire [4:0] f_i = state == STATE_CLOCK_0 ? { 1'b0, count, 1'b0 } :
                 state == STATE_CLOCK_1 ? { f_k, 1'b0 } - 5'd1 : state == STATE_LAST ? 5'd16 : 5'd17;
function [7:0] f_low(input [7:0] x, input [3:0] n); f_low = x & ((9'd1 << n) - 9'd1); endfunction
`ALWAYS(raw_clk) begin
  if (!f_init) `LINK(L_spi_on, busy == f_on)
  if (f_had) `LINK(L_spi_had, state != STATE_IDLE || (f_n == 8 && f_in == f_tx && rx_buffer == f_slave))
  if (state == STATE_IDLE) `LINK(L_spi_idle, !sclk && count == 0 || !f_had && !sclk)
  if (state != STATE_IDLE) `LINK(L_spi_run, f_on && f_had)
  if (state == STATE_CLOCK_0) begin
    `LINK(L_spi_c0, f_n == count && sclk == (count != 0) && tx_buffer == f_tx << count)
    `LINK(L_spi_c0_bits, f_low(f_in, count) == f_tx >> (8 - count))
    if (count != 0) `LINK(L_spi_c0_rx, f_low(rx_buffer, count - 1) == f_slave >> (9 - count))
  end
  if (state == STATE_CLOCK_1) begin
    `LINK(L_spi_c1, f_n == f_k - 1 && !sclk && tx_buffer == f_tx << f_k && mosi == f_tx[8 - f_k])
    `LINK(L_spi_c1_bits, f_low(f_in, f_k - 1) == f_tx >> (9 - f_k))
    `LINK(L_spi_c1_rx, f_low(rx_buffer, f_k - 1) == f_slave >> (9 - f_k))
  end
  if (state == STATE_LAST)
    `LINK(L_spi_last, f_n == 8 && sclk && count == 0 && f_in == f_tx && rx_buffer[6:0] == f_slave[7:1])
  if (f_on) `LINK(L_spi_steps, f_i <= f_age)
  if (f_on && f_const) begin
    `LINK(L_spi_age, f_age == f_i * f_half + f_ph)
    if (f_n != 0) `LINK(L_spi_len, f_len_now == f_ph + 1)
    if (state == STATE_CLOCK_1) `LINK(L_spi_set, f_set_now > f_ph)
  end
  if (divisor == f_div && !busy) `LINK(L_spi_wait, f_wait <= f_ph)
end
