// sd_cache: the card of fv_sd_card.vh on the pins, at the full size: SECTORS sectors of 512
// bytes, for the CLOCK of the run. f_addr is any address and f_byte is the byte of the card
// there, so the proof covers each byte of each page. All other bytes of the card can change.
wire f_step, f_first, f_stopped, m_init;     // m_init: first clock after power-up
`ANYRARE(18, f_restart, clk)               // seldom: the card needs a long time to start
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
reg [9:0]  m_count = 0;                     // data and CRC bytes sent (stops at 515)
reg [14:0] m_page;                          // page of the last read command
reg [1:0]  m_stage = 0;                     // 1: CMD0 was answered with 0x01, 2: CMD1 with bit 0 = 0
reg [7:0]  m_reads = 0;                     // read commands
reg [6:0]  m_high = 0;                      // SCLK pulses with chip select high after reset (stops at 80)
reg [8:0]  m_len = 0;                       // clocks of this SCLK level (stops at 511)
reg [9:0]  m_quiet = 0;                     // clocks since the last SCLK pulse, while the CPU waits
reg [14:0] m_time = 0;                      // clocks since the token
// What the card has sent of the page of f_addr.
reg        m_has = 0;                       // its byte was sent
reg        m_full = 0;                      // all 512 bytes were sent
reg [3:0]  m_age = 0;                       // read commands after the one for this page (stops at 14)
reg [2:0]  m_since = 0;                     // clocks since its byte was sent (stops at 7)
// The end of a command: the card wants 8 pulses after it, and chip select high.
reg [3:0]  m_gap = 0;                       // pulses since chip select went high (stops at 8)
reg        m_used = 0;                      // chip select was low after the last reset
reg [9:0]  m_dead = 0;                      // clocks since SCLK rose (stops at 1023)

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
wire [9:0]  n_count = m_count + (m_end && m_token && m_count != 515);
wire [1:0]  n_stage = !(m_end && !spi_cs && m_bytes == 7) ? m_stage :
                      m_cmd[47:40] == 8'h40 ? (m_out == 8'h01 ? 2'd1 : 2'd0) :
                      m_cmd[47:40] == 8'h41 && !m_out[0] ? 2'd2 : m_stage;
wire [7:0]  n_reads = m_reads + (m_cmd_end && m_is_read);
wire [6:0]  n_high = m_high + (m_rise && spi_cs && m_high != 80);
wire [8:0]  n_len = spi_clk != m_clk ? 9'd1 : m_len + (m_len != 511);
wire [3:0]  n_gap = spi_cs ? m_gap + (m_rise && m_gap != 8) : 4'd0;
wire [9:0]  n_dead = m_rise ? 10'd0 : m_dead;
wire [9:0]  n_quiet = m_rise || !busy ? 10'd0 : m_quiet;
wire m_again = m_cmd_end && m_is_read && n_page == f_addr[23:9];   // a new load of this page
wire m_mine = m_token && m_page == f_addr[23:9];
wire n_has = !m_again && (m_has || (m_end && m_mine && m_count == f_addr[8:0]));
wire n_full = !m_again && (m_full || (m_end && m_mine && m_count == 511));
wire [3:0]  n_age = m_again ? 4'd0 : m_age + (m_cmd_end && m_is_read && m_age != 14);

always @(posedge clk) begin
  m_clk <= spi_clk; m_len <= n_len; m_dead <= n_dead + (n_dead != 1023);
  if (reset) begin
    m_cs <= 1; m_bit <= 0; m_bytes <= 0; m_token <= 0; m_count <= 0; m_full <= 0; m_stage <= 0; m_has <= 0; m_age <= 0;
    m_reads <= 0; m_high <= 0; m_quiet <= 0; m_time <= 0; m_since <= 0; m_gap <= 0; m_used <= 0;
  end else begin
    m_cs <= spi_cs; m_bit <= n_bit; m_cmd <= n_cmd; m_last <= n_last; m_page <= n_page; m_full <= n_full;
    m_stage <= n_stage; m_reads <= n_reads; m_high <= n_high; m_has <= n_has; m_age <= n_age;
    m_gap <= n_gap; m_used <= m_used || !spi_cs;
    m_since <= !n_has ? 3'd0 : m_since + (m_since != 7);
    m_quiet <= enable ? n_quiet + 10'd1 : 10'd0;
    m_bytes <= spi_cs ? 4'd0 : n_bytes; m_token <= !spi_cs && n_token; m_count <= spi_cs ? 10'd0 : n_count;
    m_time <= !m_token ? 15'd0 : m_time + 1;
    if (m_end) m_out <= n_token && n_page == f_addr[23:9] && n_count == f_addr[8:0] ? f_byte : m_any;
  end
end

// The card gives its bit from the second clock after the falling edge until the
// rising edge. At other times the line has any level.
wire m_need = !spi_cs && !spi_clk && !m_clk;
wire m_di = m_out[7 - m_bit];

// ==== properties ====
localparam BYTE = 16 * FAST;                // clocks to read a byte of a sector
wire f_here = enable && !f_first;           // from the second clock of an access on
wire f_there = f_here && address == f_addr;
// A load that starts makes the page older. The card sees the command later.
wire f_new = state == STATE_READ && m_bytes < 6;
wire [3:0] f_age = m_age + f_new;
reg f_reset = 0;
always @(posedge clk) f_reset <= reset;
`ALWAYS(clk) begin
  if (m_init) `ASSUME(A_sdc_power_up_low, !spi_clk)
  if (m_need) `ASSUME(A_sdc_card, spi_di == m_di)

  // ---- what the CPU sees ----
  if (f_there && !busy) `PROVE(P_sdc_byte, data_out == f_byte)
  if (f_there && !busy) `PROVE(P_sdc_byte_was_sent, m_has)
  if (f_there && busy) `PROVE(P_sdc_no_wait_for_rest, !(m_has && m_since >= 4 && f_age == 0))
  if (f_there && busy) `PROVE(P_sdc_keeps_sectors, !(m_full && m_since >= 4 && f_age < SECTORS))
  if (f_reset) `PROVE(P_sdc_reset, spi_cs && !busy && load_count == 0)
  if (!m_init && spi_cs) `PROVE(P_sdc_load_count, load_count == m_reads)
  // ---- what the card sees ----
  if (m_cmd_end) begin
    `PROVE(P_sdc_commands, n_cmd == 48'h400000000095 || n_cmd[47:8] == 40'h4100000000 || m_is_read)
    `PROVE(P_sdc_order, m_stage == (n_cmd[47:40] == 8'h40 ? 0 : n_cmd[47:40] == 8'h41 ? 1 : 2))
    // SD cards: the last bit of a command is 1.
    `PROVE(P_sdc_end_bit, n_cmd[0])
    if (m_is_read) `PROVE(P_sdc_read_form, n_cmd[39:32] == 0 && n_cmd[16:8] == 0)
    if (m_is_read && f_here && busy) `PROVE(P_sdc_read_address, n_page == address[23:9])
    // No load of a page that the buffer still has.
    if (m_again) `PROVE(P_sdc_loads_when_needed, !m_full || m_age >= SECTORS)
  end
  if (m_rise && (spi_cs || m_bytes >= 6)) `PROVE(P_sdc_sends_ff, spi_do)
  if (!m_init && m_cs && !spi_cs) `PROVE(P_sdc_80_clocks_before_cs, m_high == 80 && n_bit == 0)
  // Chip select goes high after a complete answer or a complete block with its CRC, and only a
  // reset can cut that. Then come 8 pulses, soon, also if the CPU does not need the card.
  if (!m_init && !f_reset && spi_cs && !m_cs) `PROVE(P_sdc_no_cut_command, m_bytes == 8 && n_bit == 0)
  if (!m_init && !f_reset && spi_cs && !m_cs && m_is_read) `PROVE(P_sdc_crc_is_read, m_token && m_count == 514)
  if (!m_init && m_cs && !spi_cs) `PROVE(P_sdc_8_clocks_between, m_gap == 8)
  if (!m_init && m_used && spi_cs && n_gap != 8) `PROVE(P_sdc_8_clocks_follow, n_dead < 2 * SLOW + 4)
  if (!m_init && m_cs != spi_cs) `PROVE(P_sdc_cs_changes_with_clock_low, !spi_clk && !m_clk)
  if (spi_clk != m_clk && m_high != 0 && m_stage < 2) `PROVE(P_sdc_slow_init, m_len >= CLOCK / 200000)
  if (spi_clk != m_clk && m_used) `PROVE(P_sdc_clock_at_most_25_mhz, m_len >= FAST && FAST * 25 >= CLOCK / 1000000)
  // ---- it ends ----
  if (!m_init && f_here && busy) `PROVE(P_sdc_clock_goes_on, n_quiet < 4 * SLOW)
  if (!m_init) `PROVE(P_sdc_load_ends, m_time < 514 * BYTE + FAST + 2)
  `COVER(sdc_byte, f_there && !busy)
  `COVER(sdc_byte_in_load, f_there && !busy && m_token && m_mine && m_count < 512)
  `COVER(sdc_other_sector_in_load, f_there && !busy && m_token && !m_mine)
  `COVER(sdc_waits_for_byte, f_there && busy && m_token && m_mine)
  `COVER(sdc_waits_for_other_load, f_here && busy && m_token && address[23:9] != m_page)
  `COVER(sdc_oldest_goes, m_again && m_full && m_age >= SECTORS)
  `COVER(sdc_second_place, f_there && !busy && m_full && m_age == 1)
  `COVER(sdc_last_place, f_there && !busy && m_full && m_age == SECTORS - 1)
  `COVER(sdc_load_without_access, m_token && !enable)
  `COVER(sdc_cmd0_again, m_cmd_end && m_high == 80 && m_last != 1 && m_cmd[46:39] == 8'h40)
  `COVER(sdc_stopped, f_stopped)
  `COVER(sdc_next_load_waits, f_here && busy && spi_cs && n_gap < 8 && m_is_read)
end

// ==== relations for the induction ====
wire f_off = state == STATE_OFF, f_wake = state == STATE_WAKE, f_idle = state == STATE_IDLE;
wire f_do0 = state == STATE_RESET, f_do1 = state == STATE_INIT;
wire f_read = state == STATE_READ, f_data = state == STATE_DATA;
wire f_loading = f_read || f_data;
wire f_crc = state == STATE_CRC, f_rest = state == STATE_REST;
wire f_quick = f_loading || f_crc || (f_rest && m_cmd[47:40] == 8'h51);   // the timer counts fast steps
wire f_sel = !spi_cs && !release_card;                            // a command or data on the pins
wire f_cmd = (f_do0 || f_do1 || f_read) && f_sel;
wire [14:0] f_page = pages[oldest*15 +: 15];                      // page of the present load
wire f_mine = f_page == f_addr[23:9];
wire [47:0] f_exp = f_do0 ? 48'h400000000095 : f_do1 ? 48'h410000000001 : { 16'h5100, f_page, 17'h1 };
wire [6:0] f_sent = { bytes, bits };                              // bits before this one
wire [6:0] f_seen = f_sent + spi_clk > 48 ? 7'd48 : f_sent + spi_clk;   // command bits that the card has
wire [3:0] f_done = bits + spi_clk;                               // bits of this byte that the card has
wire f_byte_done = f_done == 8;
wire [48:0] f_mask = (49'd1 << f_seen) - 49'd1;
wire [7:0] f_bits = 8'hff >> (8 - f_done);
wire [9:0] f_slow = SLOW, f_fast = FAST;
wire f_start = f_wake || f_do0 || f_do1 || (f_rest && next_state != STATE_IDLE);
wire f_no_card = f_off || f_start;               // before the first read command

`ALWAYS(clk) if (!m_init) begin
  // state, pins and timer
  `LINK(L_sdc_state, state <= STATE_REST && (!f_rest || next_state == STATE_RESET || next_state == STATE_INIT || next_state == STATE_IDLE))
  `LINK(L_sdc_cs, spi_cs ? !release_card && !f_loading && !f_crc : !f_off && !f_wake && !f_idle && release_card == f_rest)
  if (!f_sel && !f_wake && (!f_rest || release_card)) `LINK(L_sdc_low, !spi_clk && bits == 0 && bytes == 0 && n_bit == 0)
  if (f_rest) `LINK(L_sdc_rest, bytes == 0 && n_bit == f_done[2:0] && n_gap == f_done && m_used)
  if (spi_cs && !f_rest && !f_off && !f_wake) `LINK(L_sdc_rested, m_gap == 8 && n_gap == 8)
  if (f_off || f_wake) `LINK(L_sdc_not_used, !m_used && n_gap == (n_high < 8 ? n_high : 8))
  if (release_card) `LINK(L_sdc_release, m_bytes == 8 && (m_cmd[47:40] != 8'h51 || (m_token && m_count == 514)))
  if (f_rest) `LINK(L_sdc_rest_after, (m_cmd[47:40] == 8'h51 ? next_state == STATE_IDLE :
    (m_cmd == 48'h400000000095 && next_state != STATE_IDLE) || (m_cmd == 48'h410000000001 && next_state != STATE_RESET)))
  if (release_card) `LINK(L_sdc_release_timer, timer == (m_cmd[47:40] == 8'h51 ? FAST : SLOW) - 1)
  `LINK(L_sdc_timer, timer < (f_quick ? FAST : SLOW))
  `LINK(L_sdc_m_cs, !m_cs || (m_bytes == 0 && !m_token && m_count == 0))
  if (spi_cs && !m_cs) `LINK(L_sdc_cs_rise, !m_clk && timer != 0 || FAST == 2)
  `LINK(L_sdc_age, m_age <= 14)
  if (!f_wake) `LINK(L_sdc_high, m_high == (f_off ? 0 : 80))
  if (f_wake) `LINK(L_sdc_high_run, bytes <= 9 && n_high == f_sent + spi_clk && n_bit == f_done[2:0])
  if (!f_data) `LINK(L_sdc_filled, filled == 0)
  if (f_no_card) `LINK(L_sdc_none_yet, valid == 0 && !m_has && !m_full && !n_token && n_reads == 0 && load_count == 0)
  if (f_loading) `LINK(L_sdc_place, !valid[oldest])
  if (f_read && !f_stopped) `LINK(L_sdc_cpu_waits, enable && busy && page == f_page)
  if (f_start && !f_stopped) `LINK(L_sdc_cpu_waits_start, enable && busy)
  if (f_here && !busy) `LINK(L_sdc_hit, hit)
  if (f_off && enable) `LINK(L_sdc_starts_at_once, f_first)

  // bits and bytes
  if (f_sel) begin
    `LINK(L_sdc_bit, n_bit == f_done[2:0])
    if (f_byte_done) `LINK(L_sdc_rx_byte, rx_buffer == n_last)
    else `LINK(L_sdc_rx_bits, ((rx_buffer ^ (m_out >> (8 - f_done))) & f_bits) == 0)
  end
  if (f_cmd) begin
    `LINK(L_sdc_bytes, bytes <= 7 && (n_bytes == bytes + f_byte_done || (f_read && bytes == 7 && n_bytes == 8)))
    `LINK(L_sdc_tx, tx_buffer == (f_sent >= 48 ? 48'hffffffffffff : ((f_exp << f_sent) | ~(48'hffffffffffff << f_sent))))
    `LINK(L_sdc_cmd, ((n_cmd ^ (f_exp >> (48 - f_seen))) & f_mask[47:0]) == 0)
  end
  if (f_data || f_crc) `LINK(L_sdc_data, bytes <= f_crc && n_bytes == 8 && m_bytes == 8 && m_token && m_is_read && tx_buffer == 48'hffffffffffff)
  if (f_wake || f_off || f_rest) `LINK(L_sdc_tx_wake, tx_buffer == 48'hffffffffffff)
  if (f_data || (f_read && n_bytes >= 6)) `LINK(L_sdc_m_page, m_is_read && n_page == f_page)

  // answers
  if (f_off || f_wake) `LINK(L_sdc_stage, m_stage == 0)
  if (f_do0) `LINK(L_sdc_stage0, n_stage == (n_bytes == 8 && f_sel && n_last == 1))
  if (f_do1) `LINK(L_sdc_stage1, n_stage == (n_bytes == 8 && f_sel && !n_last[0] ? 2 : 1))
  if (f_idle || f_loading || f_crc) `LINK(L_sdc_stage2, m_stage == 2)
  if (f_rest) `LINK(L_sdc_stage_rest, m_stage == (next_state == STATE_RESET ? 0 : next_state == STATE_INIT ? 1 : 2))
  if (f_read) `LINK(L_sdc_token, n_count == 0 && n_token == (n_bytes == 8 && f_byte_done && n_last == 8'hfe))

  // data
  if (f_data) `LINK(L_sdc_count, n_count == filled + f_byte_done)
  if (f_crc) `LINK(L_sdc_count_crc, n_count == 512 + bytes + f_byte_done)
  if (f_loading && m_token && f_mine) begin
    if (m_count == f_addr[8:0]) `LINK(L_sdc_out, m_out == f_byte)
    if (n_count != 0 && n_count - 1 == f_addr[8:0]) `LINK(L_sdc_last, n_last == f_byte)
  end
  if (f_data && f_mine) `LINK(L_sdc_sent, n_has == (n_count > f_addr[8:0]) && n_full == (n_count == 512) && n_age == 0)
  if (f_read && f_mine && n_bytes >= 6) `LINK(L_sdc_not_sent, !n_has && !n_full && n_age == 0)
  if (f_read && f_mine && n_bytes < 6) `LINK(L_sdc_reload, !m_full || m_age >= SECTORS)
  if (!(f_loading && f_mine && n_bytes >= 6)) `LINK(L_sdc_all_or_none, n_has == n_full)
  `LINK(L_sdc_loads, load_count == n_reads + (f_read && n_bytes < 6))

  // time
  if (n_high != 0) `LINK(L_sdc_len, n_len + timer >= (f_quick || (f_rest && next_state == STATE_IDLE) ? f_fast : f_idle ? 10'd1 : f_slow))
  `LINK(L_sdc_quiet, n_quiet + timer <= 2 + (f_loading ? ((bits | bytes | spi_clk) == 0 && f_read ? 2 * f_slow + f_fast : spi_clk ? f_fast : 2 * f_fast) :
        f_off || spi_clk ? f_slow : f_sel && (bits | bytes) == 0 ? 3 * f_slow : 2 * f_slow))
  if (spi_clk) `LINK(L_sdc_dead, n_dead + timer <= f_slow + 2)
  if (f_rest && !spi_clk) `LINK(L_sdc_dead_rest, n_dead + timer <= 2 * f_slow + 2)
  if (f_read && m_token) `LINK(L_sdc_time_token, m_time + timer == FAST - 2)
  if (f_data) `LINK(L_sdc_time, m_time + timer == BYTE * filled + FAST * (2 * bits + spi_clk) + 2 * FAST - 2)
  if (f_crc) `LINK(L_sdc_time_crc, m_time + timer == BYTE * (512 + bytes) + FAST * (2 * bits + spi_clk) + 2 * FAST - 2)
  if (!f_loading && !f_crc) `LINK(L_sdc_time_end, m_time <= 514 * BYTE + FAST + (release_card ? -1 : !m_token))
  if (f_data && f_mine && f_byte_done && filled == f_addr[8:0]) `LINK(L_sdc_since, m_since + timer < FAST)
end

// Each place, and the page of f_addr: a sector goes only after SECTORS later loads started.
// f_loads: loads that started after the one of place i. 0 is the present one, or the newest.
wire [SECTORS-1:0] f_has, f_cell, f_old, f_kept, f_stored, f_twice;
wire [3:0] f_starts = n_age + (f_read && n_bytes < 6);
generate
  for (i = 0; i < SECTORS; i = i + 1) begin : f_places
    wire [PLACE-1:0] f_i = i;
    wire [PLACE-1:0] f_back = oldest - f_i;
    wire [3:0] f_loads = f_loading ? { 1'b0, f_back } : f_back == 0 ? SECTORS - 1 : f_back - 1;
    assign f_has[i] = valid[i] && pages[i*15 +: 15] == f_addr[23:9];
    assign f_cell[i] = memory[{ f_i, f_addr[8:0] }] == f_byte;
    assign f_twice[i] = f_loading && valid[i] && pages[i*15 +: 15] == f_page;
    assign f_old[i] = n_full && f_starts == f_loads && !(f_loading && f_mine);
    assign f_kept[i] = f_has[i] ? f_cell[i] && f_old[i] : !f_old[i];
    assign f_stored[i] = !(f_data && f_mine && f_back == 0 && f_addr[8:0] < filled) || f_cell[i];
  end
endgenerate
`ALWAYS(clk) if (!m_init) begin
  `LINK(L_sdc_kept, &f_kept)
  `LINK(L_sdc_stored, &f_stored)
  `LINK(L_sdc_loads_new_page, f_twice == 0)
end
