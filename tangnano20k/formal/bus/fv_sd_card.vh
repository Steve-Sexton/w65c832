// sd_card: a card in SPI mode on the pins, at the full size: 512 bytes, the
// real shift register and the real bit delays, for the CLOCK of the run.
// f_addr is any address and f_byte is the byte of the card there, so the proof
// covers each byte of each page. All other bytes of the card can change.
wire f_step, f_first, f_stopped, m_init;     // m_init: first clock after power-up
`ANYRARE(16, f_restart, clk)
bus_rules f_rules (.clk(clk), .restart(f_restart), .reset(reset), .enable(enable), .write_enable(1'b0), .halt(busy), .fast(1'b0),
                   .address(address), .data(8'h00), .step(f_step), .first(f_first), .stopped(f_stopped),
                   .init(m_init));
`ANYCONST(24, f_addr)
`ANYCONST(8, f_byte)
`ANYSEQ(8, m_any, clk)                      // any other byte from the card

// ==== the card ====
reg m_clk = 0, m_cs = 1;
reg [2:0]  m_bit = 0;                       // bit in this byte
reg [3:0]  m_bytes = 0;                     // bytes since chip select fell (stops at 8)
reg [47:0] m_cmd;                           // the command: the first 6 bytes
reg [7:0]  m_out;                           // byte that the card sends now
reg [7:0]  m_last;                          // the byte before that
reg        m_token = 0;                     // 0xfe was sent: the data bytes follow
reg [9:0]  m_count = 0;                     // data bytes sent
reg [14:0] m_page;                          // page of the last read command
reg        m_full = 0;                      // all 512 bytes of m_page were sent
reg [1:0]  m_stage = 0;                     // 1: CMD0 was answered with 0x01, 2: CMD1 with bit 0 = 0
reg [7:0]  m_reads = 0;                     // read commands
reg [6:0]  m_high = 0;                      // SCLK pulses with chip select high after reset (stops at 80)
reg [8:0]  m_len = 0;                       // clocks of this SCLK level (stops at 511)
reg [9:0]  m_quiet = 0;                     // clocks since the last SCLK pulse
reg [14:0] m_time = 0;                      // clocks since the token

wire m_rise = spi_clk && !m_clk;
wire m_end = m_rise && m_bit == 7;          // a byte is complete
wire [2:0]  n_bit = m_bit + m_rise;
wire [3:0]  n_bytes = m_bytes + (m_end && !spi_cs && m_bytes != 8);
wire [47:0] n_cmd = m_rise && !spi_cs && m_bytes < 6 ? { m_cmd[46:0], spi_do } : m_cmd;
wire m_cmd_end = m_end && !spi_cs && m_bytes == 5;
wire m_is_read = n_cmd[47:40] == 8'h51;
wire [14:0] n_page = m_cmd_end && m_is_read ? n_cmd[31:17] : m_page;
wire [7:0]  n_last = m_end ? m_out : m_last;
// The token is the first 0xfe from the second byte after a read command on.
wire n_token = m_token || (m_end && !spi_cs && m_bytes >= 7 && m_is_read && m_out == 8'hfe);
wire [9:0]  n_count = m_count + (m_end && m_token && m_count != 512);
wire n_full = (m_cmd_end && m_is_read) ? 1'b0 : m_full || n_count == 512;
wire [1:0]  n_stage = !(m_end && !spi_cs && m_bytes == 7) ? m_stage :
                      m_cmd[47:40] == 8'h40 ? (m_out == 8'h01 ? 2'd1 : 2'd0) :
                      m_cmd[47:40] == 8'h41 && !m_out[0] ? 2'd2 : m_stage;
wire [7:0]  n_reads = m_reads + (m_cmd_end && m_is_read);
wire [6:0]  n_high = m_high + (m_rise && spi_cs && m_high != 80);
wire [8:0]  n_len = spi_clk != m_clk ? 9'd1 : m_len + (m_len != 511);
wire [9:0]  n_quiet = m_rise || !busy ? 10'd0 : m_quiet;

always @(posedge clk) begin
  m_clk <= spi_clk; m_len <= n_len;
  if (reset) begin
    m_cs <= 1; m_bit <= 0; m_bytes <= 0; m_token <= 0; m_count <= 0; m_full <= 0; m_stage <= 0;
    m_reads <= 0; m_high <= 0; m_quiet <= 0; m_time <= 0;
  end else begin
    m_cs <= spi_cs; m_bit <= n_bit; m_cmd <= n_cmd; m_last <= n_last; m_page <= n_page; m_full <= n_full;
    m_stage <= n_stage; m_reads <= n_reads; m_high <= n_high;
    m_quiet <= enable ? n_quiet + 10'd1 : n_quiet;
    m_bytes <= spi_cs ? 4'd0 : n_bytes; m_token <= !spi_cs && n_token; m_count <= spi_cs ? 10'd0 : n_count;
    m_time <= !m_token ? 15'd0 : m_time + enable;
    if (m_end) m_out <= n_token && n_page == f_addr[23:9] && n_count == f_addr[8:0] ? f_byte : m_any;
  end
end

// The card gives its bit from the second clock after the falling edge until the
// rising edge. At other times the line has any level.
wire m_need = !spi_cs && !spi_clk && !m_clk;
wire m_di = m_out[7 - m_bit];

// ==== properties ====
localparam BIT = 4 + 2 * DATA_DELAY, BYTE = 8 * BIT + 1;    // clocks to read a bit and a byte of a sector
wire [14:0] f_page = address[23:9];
wire m_ready = m_full && m_page == f_page;  // the last read command was for this page, and is complete
wire f_here = enable && !f_first;           // from the second clock of an access on
reg f_reset = 0;
always @(posedge clk) f_reset <= reset;
`ALWAYS(clk) begin
  if (m_init) `ASSUME(A_sd_power_up_low, !spi_clk)
  if (m_need) `ASSUME(A_sd_card, spi_di == m_di)

  // ---- what the CPU sees ----
  if (f_here && !busy && address == f_addr) `PROVE(P_sd_byte, data_out == f_byte)
  if (f_here && !busy) `PROVE(P_sd_page_complete, m_ready)
  if (f_here && m_ready && m_cs && spi_cs) `PROVE(P_sd_no_halt_for_loaded_page, !busy)
  if (f_reset) `PROVE(P_sd_reset, spi_cs && !busy && load_count == 0)
  if (!m_init && spi_cs && !busy) `PROVE(P_sd_load_count, load_count == m_reads)
  // ---- what the card sees ----
  if (m_cmd_end) begin
    `PROVE(P_sd_commands, n_cmd == 48'h400000000095 || n_cmd[47:8] == 40'h4100000000 || m_is_read)
    `PROVE(P_sd_order, m_stage == (n_cmd[47:40] == 8'h40 ? 0 : n_cmd[47:40] == 8'h41 ? 1 : 2))
    // SD cards: the last bit of a command is 1.
    `PROVE(P_sd_end_bit, n_cmd[0])
    if (m_is_read && enable) `PROVE(P_sd_read_address, n_cmd[39:8] == { 8'h00, f_page, 9'h000 })
  end
  if (m_rise && (spi_cs || m_bytes >= 6)) `PROVE(P_sd_sends_ff, spi_do)
  if (!m_init && m_cs && !spi_cs) `PROVE(P_sd_80_clocks_before_cs, m_high == 80 && n_bit == 0)
  if (!m_init && m_cs != spi_cs) `PROVE(P_sd_cs_changes_with_clock_low, !spi_clk && !m_clk)
  if (spi_clk != m_clk && m_high != 0 && m_stage < 2) `PROVE(P_sd_slow_init, m_len >= INIT_DELAY)
  // ---- it ends ----
  if (!m_init && enable) `PROVE(P_sd_clock_goes_on, n_quiet < 2 * INIT_DELAY + 10)
  if (!m_init && busy) `PROVE(P_sd_load_ends, m_time < 512 * BYTE + 4 + DATA_DELAY)
  `COVER(sd_byte, f_here && !busy && address == f_addr)
  `COVER(sd_other_page, m_reads == 3 && f_here && !busy)
  `COVER(sd_cmd0_again, m_cmd_end && m_high == 80 && m_last != 1 && m_cmd[46:39] == 8'h40)
  `COVER(sd_stopped, f_stopped)
  `COVER(sd_stopped_in_data, f_stopped && m_token)
end

// ==== relations for the induction ====
wire [3:0] f_k = bit_count == 0 ? 4'd8 : { 1'b0, bit_count };     // bits begun
wire f_c0 = state == STATE_CLOCK_0, f_c1 = state == STATE_CLOCK_1, f_1a = state == STATE_CLOCK_1A;
wire f_low = state == STATE_CLOCK_0A || f_c1;
wire f_clocking = f_c0 || f_low || f_1a;
wire [3:0] f_bits = f_c0 ? { 1'b0, bit_count } : f_low ? f_k - 4'd1 : f_k;   // bits done
wire f_byte_done = f_bits == 8;
// Parts of the work: before the first command, command byte, wait for the token, data.
wire f_pre = state == STATE_INIT || (f_clocking && next_state == STATE_INIT);
wire f_cmd = state == STATE_SD_COMMAND || (f_clocking && next_state == STATE_SD_COMMAND);
wire f_wait = state == STATE_START_SECTOR || (f_clocking && next_state == STATE_START_SECTOR);
wire f_data = state == STATE_READ_SECTOR || (f_clocking && next_state == STATE_READ_SECTOR);
wire f_answer0 = state == STATE_SEND_RESET, f_answer1 = state == STATE_SEND_INIT;
wire f_finish = state == STATE_FINISH, f_idle = state == STATE_IDLE;
wire f_do0 = f_answer0 || (f_cmd && cmd_return_state == STATE_SEND_RESET);
wire f_do1 = f_answer1 || (f_cmd && cmd_return_state == STATE_SEND_INIT);
wire f_do17 = (f_cmd && cmd_return_state == STATE_START_SECTOR) || f_wait || f_data || f_finish;
wire [47:0] f_exp = f_do0 ? 48'h400000000095 : f_do1 ? 48'h410000000001 : { 16'h5100, f_page, 17'h1 };
wire [3:0] f_at = f_clocking ? cmd_count - 4'd1 : cmd_count;      // command bytes done before this one
wire [7:0] f_send = !f_cmd || f_at >= 6 ? 8'hff : f_exp >> (40 - 8 * f_at);
wire [6:0] f_sent = f_at >= 6 ? 7'd48 : 8 * f_at + (f_clocking ? f_bits : 0);
wire [3:0] f_total = f_clocking ? f_at + f_byte_done : cmd_count;  // command bytes done
wire f_mine = n_page == f_addr[23:9];
wire f_cell = memory[f_addr[8:0]] == f_byte;
wire [48:0] f_mask = (49'd1 << f_sent) - 49'd1;
wire [7:0] f_seen = 8'hff >> (8 - f_bits);
// Clocks from the token to here: BIT for each bit, 1 more for each byte.
wire [14:0] f_time = BYTE * mem_count + (!f_clocking ? BYTE : f_c0 ? 1 + BIT * bit_count : BIT * (f_k - 4'd1) +
                     (f_1a ? 4 + DATA_DELAY + bit_delay : f_c1 ? 3 + DATA_DELAY : 2 + bit_delay));

`ALWAYS(clk) if (!m_init) begin
  // state register
  `LINK(L_sd_state, f_pre || f_cmd || f_wait || f_data || f_answer0 || f_answer1 || f_finish || f_idle)
  `LINK(L_sd_kind, !f_cmd || f_do0 || f_do1 || f_do17)
  `LINK(L_sd_cs, spi_cs == (f_pre || f_idle || ((f_answer0 || f_answer1) && cmd_count == 0)))
  `LINK(L_sd_busy, busy || f_idle || (state == STATE_INIT && init_count == 10))
  if (!f_stopped) begin
    if (busy) `LINK(L_sd_enable, enable)
    if (!f_idle) `LINK(L_sd_not_loaded, current_page != { 1'b0, f_page } || (!enable && state == STATE_INIT))
    if (f_here && !busy) `LINK(L_sd_hit, f_idle && current_page == { 1'b0, f_page })
  end
  `LINK(L_sd_page, current_page == 16'h8000 || (!current_page[15] && !f_pre && !f_do0 && !f_do1))
  if (f_idle) `LINK(L_sd_idle_page, current_page == 16'h8000 ? !n_full :
                    (current_page == { 1'b0, m_page } && m_full && (!f_mine || f_cell)))
  if (f_pre || f_do0 || f_do1) `LINK(L_sd_none_yet, !n_full && !n_token && n_reads == 0 && load_count == 0)
  if (f_do17) `LINK(L_sd_reads, load_count == n_reads + (n_bytes < 6 ? 8'd1 : 8'd0))
  if (f_idle) `LINK(L_sd_idle_reads, load_count == m_reads)

  // SCLK, bits and bytes
  if (f_clocking) begin
    if (f_c1) `LINK(L_sd_c1_clk, !m_clk)
    `LINK(L_sd_bit, n_bit == f_bits[2:0] && (f_c0 || bit_delay <= bit_delay_max + f_c1))
    `LINK(L_sd_clk, f_c0 ? spi_clk == (bit_count != 0) || (bit_count == 0 && f_pre && init_count == 9) : spi_clk == f_1a)
    if (!f_stopped || !f_cmd || f_at >= 6)
      `LINK(L_sd_tx, tx_buffer == ((f_send << (f_c0 ? bit_count : f_k)) & 8'hff) && (f_c0 || spi_do == f_send[8 - f_k]))
    if (f_1a && f_byte_done) `LINK(L_sd_rx_byte, rx_buffer == n_last || spi_cs)
    else `LINK(L_sd_rx_bits, ((rx_buffer ^ (m_out >> (8 - f_bits))) & f_seen) == 0 || spi_cs)
  end else begin
    `LINK(L_sd_bit_0, m_bit == 0 && !m_rise)
    if (!f_pre || init_count != 10) `LINK(L_sd_clk_0, !spi_clk && bit_count == 0)
    if (f_answer0 || f_answer1 || f_idle || f_finish || (state == STATE_SD_COMMAND && cmd_count == 0)) `LINK(L_sd_m_clk, !m_clk)
    if (!f_pre && !f_idle && !spi_cs && (state != STATE_SD_COMMAND || cmd_count != 0)) `LINK(L_sd_rx, rx_buffer == m_last)
  end
  if (state == STATE_INIT) `LINK(L_sd_high, init_count <= 10 && m_high == 80 - 8 * init_count)
  else if (f_pre) `LINK(L_sd_high_run, init_count <= 9 && n_high == 72 - 8 * init_count + f_bits)
  else `LINK(L_sd_high_80, m_high == 80)

  // the command
  if (f_cmd) begin
    `LINK(L_sd_at, f_at <= 8 && (!f_clocking || f_at <= 7) && n_bytes == f_total)
    if (!f_stopped) `LINK(L_sd_cmd, ((n_cmd ^ (f_exp >> (48 - f_sent))) & f_mask[47:0]) == 0)
    if (!f_stopped) `LINK(L_sd_command, { command[0], command[1], command[2], command[3], command[4], command[5] } == f_exp)
  end
  if (!f_pre && !(f_answer0 && cmd_count == 0)) `LINK(L_sd_command_ff, command[6] == 8'hff && command[7] == 8'hff)
  if (f_answer0 || f_answer1) `LINK(L_sd_answer, cmd_count == 0 || (cmd_count == 9 && m_bytes == 8 && m_cmd == f_exp))
  if (f_wait || f_data || f_finish) `LINK(L_sd_after, n_bytes == 8 && m_is_read)
  if (f_do17 && n_bytes >= 6) `LINK(L_sd_is_read, m_is_read)
  if (f_do17 && n_bytes >= 6 && !f_stopped) `LINK(L_sd_m_page, n_page == f_page)
  if (f_do17 && n_bytes >= 6 && !f_data && !f_finish) `LINK(L_sd_not_full, !n_full)
  if (f_do0) `LINK(L_sd_stage0, n_stage == (n_bytes == 8 && !spi_cs && n_last == 1))
  if (f_do1) `LINK(L_sd_stage1, n_stage == (n_bytes == 8 && !spi_cs && !n_last[0] ? 2 : 1))
  if (f_pre) `LINK(L_sd_stage_pre, m_stage == 0)
  if (f_do17 || f_idle) `LINK(L_sd_stage2, m_stage == 2)

  // token and data
  if (m_cs) `LINK(L_sd_m_cs, !m_token && m_bytes == 0)
  if (f_idle && m_token && !f_stopped) `LINK(L_sd_just_loaded, current_page == { 1'b0, f_page })
  if (f_do17 && !f_data && !f_finish)
    `LINK(L_sd_token, n_count == 0 && n_token == (n_bytes == 8 && n_last == 8'hfe && (!f_clocking || f_byte_done)))
  if (state == STATE_READ_SECTOR) `LINK(L_sd_next, next_state == STATE_READ_SECTOR)
  if (f_do17 && f_clocking && !f_data && !f_stopped && !(f_1a && f_byte_done && bit_delay != 0)) `LINK(L_sd_no_token, !m_token)
  if (f_data) begin
    `LINK(L_sd_count, m_token && n_count == mem_count + (!f_clocking || f_byte_done) && n_full == (n_count == 512))
    if (f_mine && f_addr[8:0] < mem_count) `LINK(L_sd_stored, f_cell)
  end
  if (f_finish) `LINK(L_sd_finish, m_token && m_count == 512 && m_full && (!f_mine || f_cell))
  if (m_token && f_mine && !spi_cs) begin
    if (m_count == f_addr[8:0]) `LINK(L_sd_out, m_out == f_byte)
    if (n_count != 0 && n_count - 1 == f_addr[8:0]) `LINK(L_sd_last, n_last == f_byte)
  end

  // time
  `LINK(L_sd_delay, bit_delay_max == (f_do17 ? DATA_DELAY : INIT_DELAY) || (f_idle && bit_delay_max == DATA_DELAY))
  if (bit_delay_max == INIT_DELAY) begin
    if (f_low) `LINK(L_sd_len0, n_len >= bit_delay + 1)
    if (f_1a) `LINK(L_sd_len1, n_len >= bit_delay + 1)
    if (f_c0 && bit_count != 0) `LINK(L_sd_len2, n_len >= INIT_DELAY + 1)
    if (f_c1) `LINK(L_sd_len3, bit_delay == INIT_DELAY + 1)
  end
  `LINK(L_sd_quiet, n_quiet <= (f_1a ? bit_delay : INIT_DELAY + (f_low ? 6 + bit_delay : f_c0 ? (bit_count == 0 ? 5 : 1) :
        state == STATE_INIT || state == STATE_READ_SECTOR ? 1 : state == STATE_SD_COMMAND ? (cmd_count == 0 ? 4 : 1) :
        f_idle || (cmd_count == 0 && !f_finish && !f_wait) ? 3 : 2)))
  if (m_token) begin
    // One clock more when the token is the second byte after the command.
    if (f_cmd) `LINK(L_sd_time_cmd, m_time <= (f_clocking ? 0 : DATA_DELAY))
    if (f_wait) `LINK(L_sd_time_token, m_time <= (f_clocking ? 0 : 1 + DATA_DELAY))
    if (f_data) `LINK(L_sd_time, m_time - f_time <= 1 + DATA_DELAY)
    if (f_finish || f_idle) `LINK(L_sd_time_finish, m_time - (512 * BYTE + 1 + f_idle) <= 1 + DATA_DELAY)
  end else `LINK(L_sd_time_0, m_time == 0 || (f_idle && (!busy || f_stopped)))
end
