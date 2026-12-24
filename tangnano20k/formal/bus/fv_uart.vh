// uart: the line format 8N1 (start bit 0, 8 data bits LSB first, stop bit 1),
// each bit CLKS_PER_BIT clocks. The proof uses the real CLKS_PER_BIT.
localparam CPB = CLKS_PER_BIT;

// ==== Transmit: a frame begins 2 clocks after the strobe. ====
reg f_init = 1;                             // first clock after power-up
reg f_tq = 0, f_tact = 0;                   // frame waits, frame on the line
reg [7:0]  f_tbyte;
reg [3:0]  f_tb;                            // bit 0 to 9 of the frame
reg [11:0] f_tc;                            // clock in this bit
wire f_taccept = tx_strobe && !tx_busy;
wire f_tend = f_tb == 9 && f_tc == CPB - 1;
wire [9:0] f_tframe = { 1'b1, f_tbyte, 1'b0 };

always @(posedge raw_clk) begin
  f_init <= 0;
  if (f_taccept) begin f_tq <= 1; f_tbyte <= tx_data; end
  if (f_tq) begin f_tq <= 0; f_tact <= 1; f_tb <= 0; f_tc <= 0; end
  else if (f_tact) begin
    if (f_tend) f_tact <= 0;
    if (f_tc == CPB - 1) begin f_tc <= 0; f_tb <= f_tb + 4'd1; end else f_tc <= f_tc + 12'd1;
  end
end

// ==== Receive: a sender on the line. ====
// The line must have the right level only in the middle of each bit. In the
// first and last J clocks of a bit it can have any level, also for a sender
// that is up to J clocks early or late at that point of the frame.
localparam J = CPB / 2 - 6;
localparam GOOD = 0, BAD_STOP = 1, NOISE = 2;    // NOISE: shorter than half a bit
`ANYSEQ(8, f_any, raw_clk)
`ANYSEQ(1, f_want_go, raw_clk)
`ANYSEQ(2, f_any_kind, raw_clk)
reg f_ract = 0;
reg [1:0]  f_rk;
reg [7:0]  f_rbyte;
reg [3:0]  f_rb;
reg [11:0] f_rc;
reg [2:0] f_lag = 0;      // clocks until the receiver can see a start bit (after a low stop bit)
reg [2:0] f_late;         // the same at the start of this frame
wire f_go = !f_ract && f_want_go && f_any_kind != 3 && (f_any_kind == GOOD || f_lag == 0 || (f_any_kind == BAD_STOP && f_lag < 4));
wire f_mid = f_rc >= J && f_rc < CPB - J;
wire [9:0] f_rframe = { f_rk != BAD_STOP, f_rbyte, 1'b0 };
wire f_rend = f_rk == NOISE ? f_rc == CPB - J - 1 :
              f_rb == 9 && f_rc == (f_rk == GOOD ? CPB - J - 1 : CPB - 1);
// Level that the line must have now, and whether it is free.
wire f_line = f_go ? 1'b0 : !f_ract ? 1'b1 : f_rk == NOISE ? 1'b1 : f_rframe[f_rb];
wire f_free = !f_go && f_ract && (f_rk == NOISE ? f_rc < J : !f_mid && !(f_rb == 0 && f_rc < J));

// The byte is delivered in the middle of the stop bit.
wire f_deliver = f_ract && f_rk == GOOD && f_rb == 9 && f_rc == CPB / 2 + 1 + f_late;
reg f_rflag = 0, f_rhas = 0;
reg [7:0] f_rlast;

always @(posedge raw_clk) begin
  if (f_deliver) begin f_rflag <= 1; f_rhas <= 1; f_rlast <= f_rbyte; end
  else if (rx_ready_clear) f_rflag <= 0;
  if (f_go) begin
    f_ract <= 1; f_rk <= f_any_kind; f_rbyte <= f_any; f_rb <= 0; f_rc <= 1; f_late <= f_lag; f_lag <= 0;
  end else if (f_ract) begin
    if (f_rend) begin f_ract <= 0; f_lag <= f_rk == BAD_STOP ? f_late + 3'd1 : 3'd0; end
    if (f_rc == CPB - 1) begin f_rc <= 0; f_rb <= f_rb + 4'd1; end else f_rc <= f_rc + 12'd1;
  end else if (f_lag != 0) f_lag <= f_lag - 3'd1;
end

`ALWAYS(raw_clk) begin
  if (!f_free) `ASSUME(A_uart_line, rx_pin == f_line)
  if (f_init) `ASSUME(A_uart_no_strobe_at_power_up, !tx_strobe)

  // ---- properties ----
  if (f_tact) `PROVE(P_uart_tx_frame, tx_pin == f_tframe[f_tb])
  if (!f_tact && !f_init) `PROVE(P_uart_tx_line_idles_high, tx_pin)
  if (f_tq || (f_tact && !f_tend)) `PROVE(P_uart_tx_busy_covers_frame, tx_busy)
  if (!f_tq && !f_tact) `PROVE(P_uart_tx_busy_ends, !tx_busy)
  if (f_rhas) `PROVE(P_uart_rx_byte, rx_data == f_rlast)
  `PROVE(P_uart_rx_ready, rx_ready == f_rflag)
  `COVER(uart_tx_done, f_tact && f_tend)
  `COVER(uart_tx_no_gap, f_tact && f_tend && f_taccept)
  `COVER(uart_tx_strobe_while_busy, tx_strobe && f_tact && f_tb == 5)
  `COVER(uart_rx_good, f_deliver)
  `COVER(uart_rx_overrun, f_deliver && f_rflag)
  `COVER(uart_rx_clear_at_delivery, f_deliver && rx_ready_clear)
  `COVER(uart_rx_low_stop, f_ract && f_rend && f_rk == BAD_STOP)
  `COVER(uart_rx_directly_after_low_stop, f_go && f_lag > 1)
  `COVER(uart_rx_noise, f_ract && f_rend && f_rk == NOISE)

  // ---- relations for the induction ----
  `LINK(L_uart_tx, tx_state == (f_tq || (f_tact && !f_tend)))
  if (f_tq) `LINK(L_uart_tq, tx_count == 0 && tx_divisor == 0 && tx_buffer == f_tframe && !f_tact)
  if (f_tact) `LINK(L_uart_tc, f_tc < CPB && f_tb <= 9)
  if (f_tact && !f_tend)
    `LINK(L_uart_tact, tx_count == f_tb + 1 && tx_divisor == (f_tc == CPB - 1 ? 0 : f_tc + 1) && tx_buffer == f_tframe)
end

// for fv_peripherals.vh
wire s_tx_on = f_tq || (f_tact && !f_tend), s_rhas = f_rhas, s_rflag = f_rflag;
wire [2:0] s_tx_age = f_tq ? 3'd0 : f_tact && f_tb == 0 && f_tc < 6 ? f_tc + 3'd1 : 3'd7;

wire [11:0] f_t = f_rc - f_late - 12'd1;    // the receiver works f_late + 1 clocks behind
wire f_borrow = f_rc < f_late + 1;
wire [11:0] f_p = f_borrow ? f_t + CPB : f_t;
wire [3:0]  f_pb = f_borrow ? f_rb - 4'd1 : f_rb;
wire f_back = f_p >= CPB / 2;
wire f_sampled = f_p > CPB / 2;
wire [3:0] f_bits = f_pb + f_sampled;       // bits sampled so far
wire [9:0] f_seen = 10'h3ff >> (10 - f_bits);
`ALWAYS(raw_clk) begin
  if (!f_ract) begin
    if (f_lag == 0) `LINK(L_uart_rx_idle, rx_state == STATE_IDLE)
    else `LINK(L_uart_rx_lag, f_lag <= 4 && rx_state == STATE_RX_BIT_BACK && rx_count == 10 &&
               rx_divisor == CPB - CPB / 2 - f_lag)
  end else begin
    `LINK(L_uart_rc, f_rc < CPB && f_rb <= 9 && f_late <= 4 && f_rk != 3 && (f_rk != BAD_STOP || f_late < 4) && !(f_rb == 0 && f_rc == 0))
    `LINK(L_uart_kind, f_rk != NOISE || (f_late == 0 && f_rb == 0 && f_rc < CPB - J))
    `LINK(L_uart_good_end, f_rk != GOOD || f_rb != 9 || f_rc < CPB - J)
    if (f_rb == 0 && f_rc <= f_late) begin
      if (f_rc == f_late) `LINK(L_uart_rx_sees, rx_state == STATE_IDLE)
      else `LINK(L_uart_rx_tail, rx_state == STATE_RX_BIT_BACK && rx_count == 10 &&
                 rx_divisor == CPB - CPB / 2 - (f_late - f_rc))
    end else if (f_sampled && (f_rk == NOISE || (f_rk == GOOD && f_pb == 9)))
      `LINK(L_uart_rx_done, rx_state == STATE_IDLE)
    else begin
      `LINK(L_uart_rx_pos, rx_state == (f_back ? STATE_RX_BIT_BACK : STATE_RX_BIT_FRONT) && rx_count == f_bits &&
            rx_divisor == (f_back ? f_p - CPB / 2 : f_p))
      `LINK(L_uart_rx_bits, ((rx_buffer ^ f_rframe) & f_seen) == 0)
    end
  end
end
