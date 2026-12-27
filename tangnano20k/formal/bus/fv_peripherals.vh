// peripherals: each register of the table in README.md, with the real spi.v and
// uart.v and their properties inside. The CPU side obeys bus_rules.v.
`include "notes.vh"
//SEE 1 spi_0.s_on 1 spi_0.s_had 1 spi_0.f_accept 8 spi_0.f_slave 9 spi_0.s_wait 3 spi_0.s_div
//SEE 8 spi_0.data_tx 3 spi_0.divisor 13 spi_0.s_age
//SEE 1 spi_1.s_on 1 spi_1.s_had 1 spi_1.f_accept 8 spi_1.f_slave 9 spi_1.s_wait 3 spi_1.s_div
//SEE 8 spi_1.data_tx 3 spi_1.divisor 13 spi_1.s_age
//SEE 1 spi_0.miso 1 spi_0.mosi 1 spi_0.sclk 1 spi_1.miso 1 spi_1.mosi 1 spi_1.sclk 1 uart_0.tx_pin 1 uart_0.rx_pin
//SEE 8 uart_0.tx_data 1 uart_0.f_taccept 1 uart_0.s_tx_on 3 uart_0.s_tx_age 1 uart_0.f_deliver 1 uart_0.s_rflag 1 uart_0.s_rhas 8 uart_0.f_rlast
//SEE UART_BUFFER: 1 uart_buffer_0.write 8 uart_buffer_0.data 1 uart_buffer_0.s_full 1 uart_buffer_0.s_waits 1 uart_buffer_0.s_take 8 uart_buffer_0.out
//SEE MULTIPLIER: 64 multiplier_0.s_product 64 multiplier_0.s_operands 64 multiplier_0.s_operands_1 64 multiplier_0.s_operands_0 1 multiplier_0.write 4 multiplier_0.address 8 multiplier_0.data_in 1 multiplier_0.reset
wire f_step, f_first, f_init;
`ANYRARE(12, f_restart, raw_clk)
bus_rules #(.HALTS(0)) f_rules (.clk(raw_clk), .restart(f_restart), .reset(reset), .enable(enable), .write_enable(write_enable), .halt(1'b0), .fast(1'b0),
  .address({ 18'd0, address }), .data(data_in), .step(f_step), .first(f_first), .stopped(), .init(f_init));
wire f_read = enable && !write_enable;

// ==== what each register must hold ====
reg [7:0] r_port0 = 0, r_port1 = 0, r_note = 0, r_uart;
reg r_cs1, r_cs1_known = 0;
wire [7:0] x_tx0, x_tx1; wire [2:0] x_div0, x_div1;
wire x_known0, x_known1, x_busy0, x_busy1, x_idle0, x_idle1;
always @(posedge raw_clk) begin
  if (reset) r_note <= 0;
  if (write_enable) case (address)
    6'h08: r_port0 <= data_in;
    6'h09: r_note <= data_in;
    6'h0a: r_port1 <= data_in;
    6'h0b: r_uart <= data_in;
    6'h11: begin r_cs1 <= data_in[0]; r_cs1_known <= 1; end
  endcase
end
spi_port f_port0 (.clk(raw_clk), .write(write_enable), .first(f_first), .start_reg(address == 6'h03), .tx_reg(address == 6'h01),
  .div_reg(address == 6'h05), .data(data_in), .start(spi_start_0), .busy(spi_busy_0), .on(spi_0_s_on), .accept(spi_0_f_accept),
  .tx(spi_0_data_tx), .divisor(spi_0_divisor), .waited(spi_0_s_wait), .last_div(spi_0_s_div), .age(spi_0_s_age),
  .f_tx(x_tx0), .f_known(x_known0), .f_div(x_div0), .must_be_busy(x_busy0), .must_be_idle(x_idle0));
spi_port f_port1 (.clk(raw_clk), .write(write_enable), .first(f_first), .start_reg(address == 6'h10), .tx_reg(address == 6'h0e),
  .div_reg(address == 6'h12), .data(data_in), .start(spi_start_1), .busy(spi_busy_1), .on(spi_1_s_on), .accept(spi_1_f_accept),
  .tx(spi_1_data_tx), .divisor(spi_1_divisor), .waited(spi_1_s_wait), .last_div(spi_1_s_div), .age(spi_1_s_age),
  .f_tx(x_tx1), .f_known(x_known1), .f_div(x_div1), .must_be_busy(x_busy1), .must_be_idle(x_idle1));

`ifdef RGB_LED
// The color LED registers: red, green, blue. 0 at power-up and after a reset.
reg [23:0] r_rgb = 0;
reg f_was_reset = 0;
always @(posedge raw_clk) begin
  f_was_reset <= reset;
  if (reset) r_rgb <= 0;
  else if (write_enable) case (address)
    6'h14: r_rgb[23:16] <= data_in;
    6'h15: r_rgb[15:8]  <= data_in;
    6'h16: r_rgb[7:0]   <= data_in;
  endcase
end
`endif

// ==== UART ====
wire f_read_rx = f_read && address == 6'h0c;
// The CPU takes data_out at the end of the second clock of a read. That is the
// byte that was in the UART before the first clock ended. A byte that comes in
// the first clock is not the one that the read returns, so it must stay ready.
reg y_new = 0;                          // a byte came, and no read has returned it
reg u_pend = 0, u_wait = 0;             // a byte was written; it was written while not busy
wire u_go = write_enable && address == 6'h0b;
always @(posedge raw_clk) begin
  if (uart_0_f_deliver) y_new <= 1;
  else if (f_read_rx && f_first) y_new <= 0;
`ifndef UART_BUFFER
  if (u_go && f_first) u_pend <= 1; else if (uart_0_f_taccept) u_pend <= 0;
  if (uart_0_f_taccept) u_wait <= 0; else if (u_go && f_first && !uart_0_s_tx_on) u_wait <= 1;
`endif
end

`ifdef MULTIPLIER
// ==== multiplier ====
// fv_multiplier.vh proves that the product is that of the operands two clocks before (one clock
// with MULTIPLIER_BLOCK). Here: a read of the product never begins before the operands have been the
// same for two clocks. So it is the product of the operands now, and the path through the multiplier
// block always has two clocks.
reg [63:0] r_operands = 0;                              // B, A
reg [1:0] f_after_reset = 2;                            // clocks since a reset
reg [1:0] r_age = 2;                                    // clocks since the operands changed
wire f_operand_write = write_enable && address[5:3] == 3'b100;
reg [63:0] r_next;
always @* begin
  r_next = r_operands;
  if (f_operand_write) r_next[{ address[2:0], 3'd0 } +: 8] = data_in;
  if (reset) r_next = 0;
end
wire f_product_read = f_read && address[5:3] == 3'b101 && f_after_reset == 2;
always @(posedge raw_clk) begin
  f_after_reset <= reset ? 2'd0 : f_after_reset == 2 ? 2'd2 : f_after_reset + 2'd1;
  r_operands <= r_next;
  r_age <= r_next != r_operands ? 2'd0 : r_age == 2 ? 2'd2 : r_age + 2'd1;
end
reg [63:0] r_operands_1 = 0, r_operands_2 = 0;          // one and two clocks before
always @(posedge raw_clk) { r_operands_1, r_operands_2 } <= { r_operands, r_operands_1 };
`endif

// ==== a read: data_out one clock later ====
reg f_was_read = 0, f_ok;
reg [5:0] f_ra; reg [7:0] f_want;
always @(posedge raw_clk) begin
  f_was_read <= f_read; f_ra <= address; f_ok <= 1;
  case (address)
    6'h00: f_want <= { 7'd0, !button_0 };                      // 1 = pressed (the button is active low)
    6'h01: begin f_want <= x_tx0; f_ok <= x_known0; end
    6'h03: begin f_want <= { 7'd0, x_busy0 }; f_ok <= x_busy0 || x_idle0; end
    6'h04: begin f_want <= spi_0_f_slave; f_ok <= spi_0_s_had && !x_busy0; end
    6'h05: f_want <= { 5'd0, x_div0 };
    6'h08: f_want <= r_port0;
    6'h0a: f_want <= r_port1;
    6'h0c: begin f_want <= uart_0_f_rlast; f_ok <= uart_0_s_rhas; end
`ifdef UART_BUFFER
    6'h0d: f_want <= { 5'd0, uart_0_s_tx_on || uart_buffer_0_s_waits, y_new, uart_buffer_0_s_full };
`else
    6'h0d: f_want <= { 6'd0, y_new, uart_0_s_tx_on || u_wait };
`endif
    6'h0e: begin f_want <= x_tx1; f_ok <= x_known1; end
    6'h0f: begin f_want <= spi_1_f_slave; f_ok <= spi_1_s_had && !x_busy1; end
    6'h10: begin f_want <= { 7'd0, x_busy1 }; f_ok <= x_busy1 || x_idle1; end
    6'h11: begin f_want <= { 7'd0, r_cs1 }; f_ok <= r_cs1_known; end
    6'h12: f_want <= { 5'd0, x_div1 };
    6'h13: f_want <= load_count;
`ifdef RGB_LED
    6'h14: f_want <= r_rgb[23:16];
    6'h15: f_want <= r_rgb[15:8];
    6'h16: f_want <= r_rgb[7:0];
`endif
`ifdef MULTIPLIER
    6'h20, 6'h21, 6'h22, 6'h23, 6'h24, 6'h25, 6'h26, 6'h27: f_want <= r_operands[{ address[2:0], 3'd0 } +: 8];
    6'h28, 6'h29, 6'h2a, 6'h2b, 6'h2c, 6'h2d, 6'h2e, 6'h2f: f_want <= multiplier_0_s_product[{ address[2:0], 3'd0 } +: 8];
`endif
    default: f_ok <= 0;                                        // no register to read
  endcase
end
wire f_good = !f_ok || data_out == f_want;

// ==== speaker ====
localparam TOLERANCE = 3;               // clocks in one period: less than 1 cent for all notes
wire f_legal = r_note >= 60 && r_note <= 96;
wire [16:0] f_full = f_period(r_note);
wire f_note_write = write_enable && address == 6'h09;
reg f_p = 0, f_m = 0;
reg f_steady = 0;                       // a tone level began since the note was written
reg [16:0] f_run = 0;                   // clocks since the pins changed or a note was written
reg [1:0] f_off = 0;                    // clocks with note 0
wire f_change = { speaker_p, speaker_m } != { f_p, f_m };
wire [16:0] f_run_now = f_change ? 17'd1 : f_run == 17'h1ffff ? f_run : f_run + 17'd1;
always @(posedge raw_clk) begin
  f_p <= speaker_p; f_m <= speaker_m;
  f_steady <= !f_note_write && !reset && (f_steady || (f_change && (speaker_p || speaker_m))) && r_note != 0;
  f_run <= f_note_write || reset ? 17'd0 : f_run_now;
  f_off <= r_note != 0 ? 2'd0 : f_off == 2 ? 2'd2 : f_off + 2'd1;
end
reg [7:0] f_wrote0 = 0, f_wrote1 = 0;   // the last byte written to each divisor
always @(posedge raw_clk) if (write_enable) begin
  if (address == 6'h05) f_wrote0 <= data_in;
  if (address == 6'h12) f_wrote1 <= data_in;
end
wire [17:0] f_two = 2 * f_run;          // two half periods, at a change

`ALWAYS(raw_clk) begin
  if (f_init) `ASSUME(A_speaker_power_up_low, !speaker_p && !speaker_m)
  if (f_was_read) case (f_ra)
    6'h00: `PROVE(P_read_8000_button, f_good)
    6'h01: `PROVE(P_read_8001_spi_tx0, f_good)
    6'h03: `PROVE(P_read_8003_spi_ctrl0, f_good)
    6'h04: `PROVE(P_read_8004_spi_rx0, f_good)
    6'h05: `PROVE(P_read_8005_spi_divisor0, f_good)
    6'h08: `PROVE(P_read_8008_port0, f_good)
    6'h0a: `PROVE(P_read_800a_port1, f_good)
    6'h0c: `PROVE(P_read_800c_uart_rx, f_good)
    6'h0d: `PROVE(P_read_800d_uart_ctrl, f_good)
    6'h0e: `PROVE(P_read_800e_spi_tx1, f_good)
    6'h0f: `PROVE(P_read_800f_spi_rx1, f_good)
    6'h10: `PROVE(P_read_8010_spi_ctrl1, f_good)
    6'h11: `PROVE(P_read_8011_spi_cs1, f_good)
    6'h12: `PROVE(P_read_8012_spi_divisor1, f_good)
    6'h13: `PROVE(P_read_8013_load_count, f_good)
    default: ;
  endcase
`ifdef RGB_LED
  if (f_was_read) case (f_ra)
    6'h14: `PROVE(P_read_8014_led_red, f_good)
    6'h15: `PROVE(P_read_8015_led_green, f_good)
    6'h16: `PROVE(P_read_8016_led_blue, f_good)
    default: ;
  endcase
  `PROVE(P_pin_rgb, rgb == r_rgb)
  if (f_was_reset) `PROVE(P_rgb_reset, rgb == 24'd0)
  `COVER(io_rgb_set, rgb != 0 && f_was_read && f_ra == 6'h14)
  `COVER(io_rgb_reset, reset && r_rgb != 0)
`endif
`ifdef MULTIPLIER
  if (f_was_read && f_ra[5:4] == 2'd2) `PROVE(P_read_8020_multiplier, f_good)
  if (f_product_read) `PROVE(P_mul_ready_at_first_read, multiplier_0_s_operands == r_operands && multiplier_0_s_operands_1 == r_operands)
  `PROVE(P_mul_registers, multiplier_0_write == (write_enable && address[5:4] == 2'd2) && multiplier_0_address == address[3:0] &&
         multiplier_0_data_in == data_in && multiplier_0_reset == reset)
  `COVER(io_product_read, f_product_read && f_first && multiplier_0_s_product[63:32] != 0 && r_operands != 0)
`endif
  // ---- pins ----
  `PROVE(P_pin_port0, ioport_0 == r_port0[0])
  `PROVE(P_pin_port1, { ioport_4, ioport_3, ioport_2, ioport_1 } == r_port1[3:0])
  if (r_cs1_known) `PROVE(P_pin_spi_cs1, spi_cs_1 == r_cs1)
  `PROVE(P_pin_spi0, spi_clk_0 == spi_0_sclk && spi_mosi_0 == spi_0_mosi && spi_0_miso == spi_miso_0)
  `PROVE(P_pin_spi1, spi_clk_1 == spi_1_sclk && spi_mosi_1 == spi_1_mosi && spi_1_miso == spi_miso_1)
  `PROVE(P_pin_uart, uart_tx_0 == uart_0_tx_pin && uart_0_rx_pin == uart_rx_0)
  // ---- UART ----
`ifdef UART_BUFFER
  // Each write puts one byte into the buffer, and each byte that leaves it is one frame. What
  // happens between is in fv_uart_buffer.vh.
  `PROVE(P_uart_one_byte_per_write, uart_buffer_0_write == (u_go && f_first) && (!uart_buffer_0_write || uart_buffer_0_data == data_in))
  `PROVE(P_uart_frame_is_oldest_byte, uart_0_f_taccept == uart_buffer_0_s_take && (!uart_0_f_taccept || uart_0_tx_data == uart_buffer_0_out))
`else
  if (uart_0_f_taccept) `PROVE(P_uart_one_frame_per_write, u_pend && uart_0_tx_data == r_uart)
  if (u_wait) `PROVE(P_uart_frame_starts_at_once, write_enable && !f_first)
`endif
  // No byte is lost, and none is ready again after a read returned it.
  if (!f_read_rx || f_first) `PROVE(P_uart_ready_until_read, rx_ready == y_new)
  // ---- speaker ----
  if (f_legal && f_steady && f_change)
    `PROVE(P_tone_period, f_two + TOLERANCE >= f_full && f_two <= f_full + TOLERANCE)
  if (f_legal && f_steady) `PROVE(P_tone_pins_opposite, speaker_p == !speaker_m)
  // The pins change in time, also the first time after any change of the note.
  if (f_legal) `PROVE(P_tone_changes_in_time, f_run <= f_full / 2 + 4)
  if (f_off == 2) `PROVE(P_tone_stops, !speaker_p && !speaker_m)
  // ---- README: divisor 0 to 7 ----
  `PROVE(P_spi_divisor_0_to_7, (f_wrote0 > 7 || spi_0_divisor == f_wrote0) && (f_wrote1 > 7 || spi_1_divisor == f_wrote1))

  // ---- relations for the induction ----
`ifdef MULTIPLIER
  `LINK(L_mul_same, multiplier_0_s_operands_0 == r_operands && multiplier_0_s_operands_1 == r_operands_1 && multiplier_0_s_operands == r_operands_2)
  `LINK(L_mul_counts, r_age != 3 && f_after_reset != 3)
  if (r_age != 0) `LINK(L_mul_age_1, r_operands_1 == r_operands)
  if (r_age == 2) `LINK(L_mul_age_2, r_operands_2 == r_operands)
  if (f_operand_write && !f_first) `LINK(L_mul_second_clock, r_next == r_operands)
  if (f_after_reset != 0 && !enable) `LINK(L_mul_pause, r_age != 0)
  if (f_after_reset != 0 && f_first) `LINK(L_mul_first, r_age == 2 || (r_age == 1 && f_after_reset == 1))
  if (f_after_reset == 2 && f_read) `LINK(L_mul_read, r_age == 2)
`endif
  `LINK(L_io_ports, ioport_a == r_port0 && ioport_b == r_port1)
  `LINK(L_io_clear, rx_ready_clear == (f_read_rx && f_first))
  `LINK(L_io_ready, rx_ready == y_new)
`ifdef UART_BUFFER
  if (u_go) `LINK(L_io_uart_write, tx_write_last == !f_first)
  `COVER(io_buffer_write_when_full, u_go && f_first && uart_buffer_0_s_full)
  `COVER(io_buffer_empty_but_sending, f_was_read && f_ra == 6'h0d && f_want[2:0] == 3'b100 && !uart_buffer_0_s_waits)
`else
  if (u_pend) `LINK(L_io_uart_data, tx_data == r_uart)
  if (tx_strobe) `LINK(L_io_strobe, tx_data == r_uart &&
     (u_pend || uart_0_s_tx_age <= (!write_enable ? 2 : f_first ? 0 : 1)))
  if (u_go && !f_first) `LINK(L_io_uart_go, tx_strobe && u_pend)
  if (u_wait) `LINK(L_io_uart_wait, tx_strobe && !uart_0_s_tx_on)
`endif
  if (f_init) `LINK(L_io_start, f_off == 0 && r_note == 0 && !f_steady)
  else begin
    if (r_note == 0) `LINK(L_io_silent, speaker_value_high == 0)
    if (f_legal) `LINK(L_io_note, speaker_value_high > 1000 && 2 * speaker_value_high[15:1] + 2 + TOLERANCE >= f_full &&
                       2 * speaker_value_high[15:1] + 2 <= f_full + TOLERANCE)
    `LINK(L_io_toggle, (!speaker_p && !speaker_m) || (speaker_p == !speaker_toggle && speaker_m == speaker_toggle))
  end
  if (f_change) `LINK(L_io_change, speaker_value_curr == 0)
  if (f_legal && f_steady) `LINK(L_io_curr, f_run_now == speaker_value_curr + 1 && speaker_value_curr <= speaker_value_high[15:1])
  if (f_legal) `LINK(L_io_left, f_run_now + (speaker_value_curr < speaker_value_high[15:1] ?
                     speaker_value_high[15:1] - speaker_value_curr : 0) <= speaker_value_high[15:1] + 2)
  `COVER(io_byte_in_first_clock_of_read, uart_0_f_deliver && f_read_rx && f_first)
  `COVER(io_byte_in_second_clock_of_read, uart_0_f_deliver && f_read_rx && !f_first)
  `COVER(io_uart_read_clears, y_new && f_read_rx && f_first)
  `COVER(io_uart_sent, uart_0_f_taccept)
  `COVER(io_uart_write_while_busy, u_go && f_first && uart_0_s_tx_on)
  `COVER(io_spi0, f_was_read && f_ra == 6'h04 && f_ok)
  `COVER(io_spi1, f_was_read && f_ra == 6'h0f && f_ok)
  `COVER(io_tone, f_legal && f_steady && f_change)
  `COVER(io_tone_much_higher, f_legal && !f_steady && speaker_value_curr > speaker_value_high)
  `COVER(io_tone_stops, f_off == 1)
end
