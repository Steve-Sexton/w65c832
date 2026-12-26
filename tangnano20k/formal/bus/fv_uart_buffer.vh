// uart_buffer: the bytes come out once, in order, and none is lost. The proof follows any
// one byte that the solver picks. The user of the buffer is uart.v: it is busy in the clock
// after it took a byte (P_uart_tx_busy_covers_frame).
wire f_put = write && !full;
wire f_take = strobe && !busy;
reg [BITS:0] f_count = 0;                   // bytes that wait
reg f_took = 0;                             // a byte was taken in the last clock
reg [1:0] f_idle = 0;                       // clocks in which a byte waited and none was taken or put in
`ANYSEQ(1, f_pick, clk)
reg f_has = 0;                              // the picked byte waits
reg [7:0] f_byte;
reg [BITS:0] f_before;                      // bytes that must go before it
wire [BITS-1:0] f_place = count_out[BITS-1:0] + f_before[BITS-1:0];
always @(posedge clk) begin
  f_count <= f_count + f_put - f_take;
  f_took <= f_take;
  f_idle <= f_count == 0 || f_take ? 2'd0 : f_idle == 2 ? 2'd2 : f_idle + 2'd1;
  if (f_put && f_pick && !f_has) begin f_has <= 1; f_byte <= data; f_before <= f_count - f_take; end
  else if (f_has && f_take) begin
    if (f_before == 0) f_has <= 0; else f_before <= f_before - 1'b1;
  end
end

`ALWAYS(clk) begin
  if (f_took) `ASSUME(A_buffer_uart_is_busy_after_a_byte, busy)
  // ---- properties ----
  if (f_has && f_take && f_before == 0) `PROVE(P_buffer_order, out == f_byte)
  if (f_take) `PROVE(P_buffer_no_extra_byte, f_count != 0)
  `PROVE(P_buffer_full, full == (f_count == SIZE))
  `PROVE(P_buffer_empty, empty == (f_count == 0))
  if (f_idle == 2) `PROVE(P_buffer_goes_on, strobe)
  `COVER(buffer_full, full && write)
  `COVER(buffer_full_and_taken, full && write && f_take)
  `COVER(buffer_put_and_take, f_put && f_take)
  `COVER(buffer_byte_when_empty, f_put && f_count == 0)
  `COVER(buffer_byte_while_last_leaves, f_put && f_take && f_count == 1)
  `COVER(buffer_followed_byte_out, f_has && f_take && f_before == 0)
  // ---- relations for the induction ----
  `LINK(L_buffer_count, f_count <= SIZE && count_in == count_out + f_count)
  `LINK(L_buffer_ready, count_ready == count_in || (count_ready + 1'b1 == count_in && f_count != 0))
  if (f_idle != 0) `LINK(L_buffer_idle, count_ready != count_out || (f_idle == 1 && f_count == 1))
  if (f_has) `LINK(L_buffer_place, f_before < f_count && memory[f_place] == f_byte)
  if (strobe && !f_took) `LINK(L_buffer_out, out == memory[count_out[BITS-1:0]])
end

// for fv_peripherals.vh
wire s_full = f_count == SIZE, s_waits = f_count != 0, s_take = f_take;
