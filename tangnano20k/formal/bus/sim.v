// Random stimulus for the property files (iverilog). It obeys the input rules,
// so on the real design nothing may fail and every COVER must be hit. A defect
// must make its property fail, from power-up.
`timescale 1ns/1ps
module sim;
reg clk = 0;
always #5 clk = ~clk;
integer n = 0, limit = 100000;
initial if ($value$plusargs("clocks=%d", limit)) ;
always @(posedge clk) begin n <= n + 1; if (n == limit) $finish; end
integer r = 0;
// $random alone is not good enough: its low and high bits depend on each other.
function [31:0] any(input dummy); any = $random ^ ($random << 9) ^ ({$random} >> 11); endfunction
always @(posedge clk) r <= any(0);

`ifdef SIM_ram
reg [11:0] a = 0; reg [7:0] d = 0; reg we = 0;
always @(posedge clk) begin a <= r[11:8] == 0 ? r[31:20] : dut.f_a ^ (r[8] << r[15:12]); d <= r; we <= r[16]; end
ram dut (.address(a), .data_in(d), .write_enable(we), .clk(clk), .data_out());
`endif

`ifdef SIM_rom
// All addresses, against the file as the runner wrote it (one line of 8192 hex digits).
reg [32767:0] all; integer fp;
initial begin fp = $fopen("rom_expected.txt", "r"); if ($fscanf(fp, "%h", all) != 1) $display("FAIL P_rom_file"); end
wire [7:0] q;
reg [11:0] a = 0, a1 = 0; reg v = 0;
always @(posedge clk) begin
  a <= a + 12'd1; a1 <= a; v <= 1;
  if (v && q !== all[a1 * 8 +: 8]) $display("FAIL P_rom_file");
  if (n == 4096 + 2) $display("HIT rom_all_addresses");
end
rom #(.ROM_FILE("rom.txt")) dut (.address(a), .clk(clk), .data_out(q));
`endif

`ifdef SIM_spi
reg [2:0] div = 0; reg st = 0; reg [7:0] tx = 0;
wire busy;
always @(posedge clk) begin
  if (r[7:0] == 0 || (!busy && r[1:0] == 0)) begin st <= 1; tx <= r[31:24]; end
  else if (busy && (r[13:12] == 0 || !n[13])) st <= 0;
  if (n % 7000 == 0 || (n > 200000 && r[21:14] == 0)) div <= n[13] ? r[10:8] : div + 1;
end
spi dut (.raw_clk(clk), .divisor(div), .start(st), .data_tx(tx), .busy(busy), .data_rx(), .sclk(), .mosi(),
         .miso(dut.f_need ? dut.f_miso : r[5]));
initial begin
  dut.sclk = 0; dut.busy = 0; dut.mosi = 0;            // as the FPGA starts them
  dut.div_count = $random; dut.count = $random; dut.rx_buffer = $random; dut.tx_buffer = $random;
end
`endif

`ifdef SIM_uart
reg strobe = 0, clr = 0; reg [7:0] tx = 0;
always @(posedge clk) begin
  strobe <= n[14] ? 1 : r[7:0] < 3; tx <= r[31:24];
  clr <= n[15] ? r[8] : r[10:0] == 0;
end
uart #(.CLKS_PER_BIT(`CPB)) dut (.raw_clk(clk), .tx_data(tx), .tx_strobe(strobe), .rx_ready_clear(clr),
  .rx_pin(dut.f_free ? r[5] : dut.f_line), .tx_busy(), .tx_pin(), .rx_data(), .rx_ready());
`endif

`ifdef SIM_uart_buffer
// Phases: more bytes come than go, more go than come, and near empty.
reg wr = 0, busy = 0; reg [7:0] d = 0; reg [3:0] count = 0;
wire strobe;
always @(posedge clk) begin
  wr <= n[13:12] == 0 ? r[1:0] == 0 : n[13:12] == 1 ? r[4:0] == 0 : r[1:0] != 0; d <= r[31:24];
  if (strobe && !busy) begin busy <= 1; count <= r[11:8]; end
  else if (count == 0) busy <= n[14] && r[14:12] != 0; else count <= count - 4'd1;
end
uart_buffer #(.SIZE(`CPB)) dut (.clk(clk), .write(wr), .data(d), .full(), .empty(), .busy(busy), .strobe(strobe), .out());
`endif

`ifdef SIM_times_8
multiplier dut (.clk(clk), .reset(1'b0), .write(1'b0), .address(4'd0), .data_in(8'd0), .data_out());
always @(posedge clk) #1 begin              // values with many equal bits come often
  if (r[2:0] == 0) dut.f_x = {32{r[3]}}; else if (r[2:0] == 1) dut.f_x = 32'd1 << r[31:27];
  if (r[6:4] == 0) dut.f_y = {8{r[7]}};
end
`endif

`ifdef SIM_multiplier
// Phases: a write in each clock, and now and then a write. Values with many equal bits come often.
reg wr = 0, rst = 0; reg [3:0] a = 0; reg [7:0] d = 0;
always @(posedge clk) begin
  wr <= n[8] ? r[1:0] != 0 : r[3:0] == 0; a <= r[23:20]; rst <= r[19:8] == 1;
  d <= n[10:9] == 0 ? {8{r[24]}} : n[10:9] == 1 ? 8'h01 << r[26:24] : r[31:24];
end
multiplier dut (.clk(clk), .reset(rst), .write(wr), .address(a), .data_in(d), .data_out());
`endif

// ---- everything below is on the CPU bus ----
`ifdef SIM_BUS
reg reset = 1, enable = 0, we = 0, waited = 0;
wire fast;                                              // only RAM and ROM
wire step = !enable || waited || fast;                  // the clock enable of the CPU
reg [23:0] addr = 0; reg [7:0] data = 0;
wire halt; wire [7:0] q;
// The values after this clock edge. For RAM and ROM they are the early signals.
reg n_reset, n_enable, n_we; reg [23:0] n_addr; reg [7:0] n_data;
reg [23:0] next; reg next_we;
`ifdef SIM_sd_cache
wire stop = r[18:0] == 5 || (n > 200000 && n < 400000 && r[12:0] == 5 && dut.m_token);
`elsif SIM_sd_card
wire stop = r[17:0] == 5 || (n > 200000 && r[12:0] == 5 && dut.m_token);
`else
wire stop = r[17:0] == 5;
`endif
always @* begin
  { n_reset, n_enable, n_we, n_addr, n_data } = { reset, enable, we, addr, data };
  if (step) begin
    if (dut.f_restart && !reset) begin n_enable = 0; n_we = 0; if (enable && halt) n_reset = 1; end
    else if (reset) n_reset = n < 6 || r[1:0] != 0;
    else if (enable && halt) begin                      // the reset button, seldom
      if (stop) begin n_enable = 0; n_we = 0; n_reset = 1; end
    end
    else if (enable) begin n_enable = 0; n_we = 0; end
`ifdef RGB_LED
    else if (r[15:0] == 7) n_reset = 1;                 // more resets: the LED registers
`else
    else if (r[17:0] == 7) n_reset = 1;
`endif
    else if (r[1:0] != 0) begin n_enable = 1; n_we = next_we; n_addr = next; n_data = r[31:24]; end
  end
end
always @(posedge clk) begin
  waited <= dut.f_restart || !step;
  { reset, enable, we, addr, data } <= { n_reset, n_enable, n_we, n_addr, n_data };
end
`ifdef SIM_bus_ram
assign fast = dut.bus_fast;
`else
assign fast = 0;
`endif
`endif

`ifdef SIM_memory_bus
reg [23:0] a = 0; reg [7:0] d = 0; reg e = 0, w = 0;
reg [23:0] ea = 0; reg [7:0] ed = 0; reg ew = 0;              // the early signals: any values
always @(posedge clk) begin ea <= any(0) & (r[9] ? 24'hffffff : 24'h00ffff); ed <= $random; ew <= r[10]; end
initial #1 a = 24'h8000;                                      // starts the always @* of the source
always @(posedge clk) begin a <= any(0) & (r[0] ? 24'hffffff : 24'h00ffff); d <= $random; e <= r[1]; w <= r[1] & r[2]; end
memory_bus #(.ROM_FILE("fv_rom.hex"), .UART_CLKS_PER_BIT(77), .CLOCK(88)) dut (.address(a), .data_in(d), .bus_enable(e), .write_enable(w),
  .early_address(ea), .early_data_in(ed), .early_write(ew),
  .clk(1'b0), .raw_clk(clk), .button_0(r[3]), .spi_miso_0(r[4]), .spi_miso_1(r[5]), .uart_rx_0(r[6]), .sd_card_do(r[7]), .reset(r[8]));
`endif

`ifdef SIM_bus_ram
always @* begin
  next = { r[31:28] == 0 ? r[27:20] : 8'h00, r[19:18], r[17:16], r[15] ? dut.f_a : r[14:3] };
  if (r[15] && r[18]) next[11:0] = dut.rom_0.f_a;
  next_we = r[16] ^ r[9];
end
memory_bus #(.ROM_FILE("fv_rom.hex"), .UART_CLKS_PER_BIT(77), .CLOCK(88)) dut (.address(addr), .data_in(data), .data_out(q), .bus_halt(halt),
  .early_address(n_addr), .early_data_in(n_data), .early_write(n_enable && n_we && !enable),
  .bus_enable(enable), .write_enable(we), .clk(clk), .raw_clk(clk), .button_0(r[3]), .spi_miso_0(r[4]), .spi_miso_1(r[5]),
  .uart_rx_0(r[6]), .sd_card_do(r[7]), .reset(reset));
`endif

`ifdef SIM_peripherals
reg [31:0] r2 = 0; always @(posedge clk) r2 <= any(0);
reg btn = 0; reg [7:0] count = 0;
assign halt = 0;
always @* begin
`ifdef RGB_LED
  next = { 18'h0, r2[7:6] == 0 ? r2[5:0] : { 1'b0, r2[4:0] % 5'd23 } };
`else
  next = { 18'h0, r2[7:6] == 0 ? r2[5:0] : { 1'b0, r2[4:0] % 5'd20 } };
`endif
  if (r2[8] && r2[15:9] < 60) next = r2[9] ? 24'h03 : r2[10] ? 24'h10 : r2[11] ? 24'h0c : 24'h0d;
  next_we = r2[16];
`ifdef UART_BUFFER
  if (n[13:12] == 2) next = 24'h20 + r2[3:0];                                                    // the multiplier
  if (n[13:12] == 1 && r2[17]) begin next = r2[18] ? 24'h0b : 24'h0d; next_we = r2[18]; end      // fill the buffer
`endif
end
always @(posedge clk) begin
  if (r[25:20] == 0) btn <= ~btn;
  if (r[27:20] == 1) count <= r[7:0];
end
// Notes: a low one or 0, then a high one. Only for 2400 clocks, so that each tone can be
// measured. The high ones start when the counter is past their period (9101 or less).
reg [11:0] notes = 0;
always @(posedge clk)
  if (n % 100000 == 0) notes <= 0;
  else if (n % 200000 < 100000 || dut.speaker_value_curr > 9101 || n % 100000 > 24000 || notes != 0) notes <= notes + (notes < 2401);
// Divisors: small ones, or the transfers take too long.
wire quiet = addr[5:0] == 9 && (notes == 0 || notes > 2400);
wire [7:0] dat = addr[5:0] == 9 ? (n % 200000 >= 100000 ? 8'd88 + data[2:0] : data[7:6] == 0 ? 8'd0 : 8'd60 + data[3:0]) :
                 (addr[5:0] == 5 || addr[5:0] == 18) && n % 200000 < 150000 ? { data[7:3], 1'b0, data[1:0] } : data;
peripherals #(.UART_CLKS_PER_BIT(`CPB)) dut (.enable(enable && !(quiet && we)), .address(addr[5:0]), .data_in(dat), .data_out(q),
  .write_enable(we && !quiet), .clk(clk), .raw_clk(clk), .button_0(btn), .load_count(count), .reset(reset),
  .spi_miso_0(dut.spi_0.f_need ? dut.spi_0.f_miso : r[5]), .spi_miso_1(dut.spi_1.f_need ? dut.spi_1.f_miso : r[6]),
  .uart_rx_0(dut.uart_0.f_free ? r[7] : dut.uart_0.f_line));
initial begin
  dut.spi_0.sclk = 0; dut.spi_0.busy = 0; dut.spi_0.mosi = 0; dut.spi_0.div_count = $random;
  dut.spi_1.sclk = 0; dut.spi_1.busy = 0; dut.spi_1.mosi = 0; dut.spi_1.div_count = $random;
  dut.speaker_toggle = $random; dut.speaker_value_p = 0; dut.speaker_value_m = 0; dut.uart_0.tx_pin = 0;
  dut.spi_tx_buffer_0 = $random; dut.spi_tx_buffer_1 = $random;
end
`endif

`ifdef SIM_sd_card
always @* begin
  case (r[4:3])
    0: next = dut.f_addr;
    1: next = { dut.f_addr[23:9], r[13:5] };
    2: next = addr ^ (24'h200 << (r[9] ? 14 : r[8:5]));      // the present page with one bit changed
    default: next = any(0);
  endcase
  if (dut.m_reads > 0 && r[22:5] > 300) next = { dut.address[23:9], r[13:5] };   // stay on a page for a while
  next_we = 0;
end
sd_card #(.CLOCK(`CPB)) dut (.address(addr), .data_out(q), .busy(halt), .enable(enable), .clk(clk), .reset(reset),
  .spi_di(dut.m_need ? dut.m_di : r[6]), .spi_cs(), .spi_clk(), .spi_do(), .load_count());
initial begin
  dut.spi_clk = 0; dut.spi_do = 0; dut.rx_buffer = $random;
  dut.f_addr = 24'h5a75c3; dut.f_byte = 8'h2c;
end
always @(posedge clk) #1 case ($random & 7)             // bytes that matter come more often
  0: dut.m_any = 8'h01;  1: dut.m_any = 8'hfe;  2: dut.m_any = 8'h00;  default: ;
endcase
`endif

`ifdef SIM_sd_cache
// Pages: the one of f_addr, the last 8 ones, and new ones. The CPU stays on a page for a while.
reg [14:0] seen [0:7]; integer k = 0;
initial for (k = 0; k < 8; k = k + 1) seen[k] = k * 7;
always @(posedge clk) if (dut.m_cmd_end && dut.m_is_read) begin seen[k % 8] <= dut.n_page; k <= k + 1; end
always @* begin
  case (r[5:3])
    0, 1: next = dut.f_addr;
    2: next = n[17] || r[19:18] == 0 ? any(0) : { seen[r[8:6]], r[17:9] };
    default: next = { seen[r[8:6]], r[17:9] };
  endcase
  if (r[31:20] > 200) next = { addr[23:9], dut.m_token && r[17] ? dut.m_count[8:0] + r[1:0] : r[16:8] };
  if (r[31:20] > 200 && dut.f_addr[23:9] == addr[23:9] && r[19:18] == 0) next = dut.f_addr;
  // Half of the time a page with one other bit in place of the one of f_addr, so that one goes.
  if (n[17] && next[23:9] == dut.f_addr[23:9]) next[23] = ~next[23];
  next_we = 0;
end
sd_cache #(.CLOCK(`CPB)) dut (.address(addr), .data_out(q), .busy(halt), .enable(enable), .clk(clk), .reset(reset),
  .spi_di(dut.m_need ? dut.m_di : r[6]), .spi_cs(), .spi_clk(), .spi_do(), .load_count());
initial begin
  dut.spi_clk = 0; dut.rx_buffer = $random;
  dut.f_addr = 24'h5a75c3; dut.f_byte = 8'h2c;
end
always @(posedge clk) #1 case ($random & 7)             // bytes that matter come more often
  0: dut.m_any = 8'h01;  1: dut.m_any = 8'hfe;  2: dut.m_any = 8'h00;  default: ;
endcase
`endif

`ifdef SIM_w65c832
reg bh = 1, br = 1;
wire access = dut.mem_bus_enable && dut.mem_bus_halted;
always @(posedge clk) begin                             // press a button in a halted access
  if (n % 30000 == 29500) begin bh <= 1; br <= 0; end
  else if (n % 30000 == 29600) br <= 1;
  else if (n % 30000 < 20000) br <= r[31:22] != 0;        // short presses at any clock
  else if (n % 30000 > 28000 && access) if (n % 60000 > 30000) br <= 0; else bh <= 0;
end
always @(posedge clk) if (dut.delay_loop > 20) #1 dut.delay_loop = 20;   // a short wait after reset
w65c832 dut (.raw_clk(clk), .irq(r[9:0] == 1), .nmi(r[19:10] == 1), .button_reset(br), .button_halt(bh),
  .button_program_select(r[5]), .button_0(1'b1), .sd_card_do(1'b0), .spi_miso_0(1'b0), .spi_miso_1(1'b0), .uart_rx_0(1'b1));
`endif
endmodule
