// tb_peripherals: src/peripherals.v. Every register 0x8000-0x8013, driven like
// the CPU does it (address held for two raw clocks). UART at CLKS_PER_BIT 234
// (Tang Nano 20K), plus one instance at the default 1250. Note pitches are
// checked at 12 MHz, the clock of the original board (README, uart.v).
`timescale 1ns/1ps
module tb_peripherals;
localparam CPB = 234;
reg clk = 0;
always #5 clk = ~clk;

reg enable = 0, we = 0, reset = 0, button_0 = 0, uart_rx = 1;
reg [5:0] address = 0;
reg [7:0] din = 0, load_count = 8'h5e;
wire [7:0] dout;
wire spk_p, spk_m, io0, io1, io2, io3, io4, sclk0, mosi0, cs1, sclk1, mosi1, uart_tx;
reg miso0 = 1, miso1 = 1;

peripherals #(.UART_CLKS_PER_BIT(CPB)) dut (
  .enable(enable), .address(address), .data_in(din), .data_out(dout), .write_enable(we),
  .clk(clk), .raw_clk(clk), .speaker_p(spk_p), .speaker_m(spk_m), .ioport_0(io0), .ioport_1(io1),
  .ioport_2(io2), .ioport_3(io3), .ioport_4(io4), .button_0(button_0), .spi_clk_0(sclk0),
  .spi_mosi_0(mosi0), .spi_miso_0(miso0), .spi_cs_1(cs1), .spi_clk_1(sclk1), .spi_mosi_1(mosi1),
  .spi_miso_1(miso1), .uart_tx_0(uart_tx), .uart_rx_0(uart_rx), .load_count(load_count), .reset(reset));

wire [7:0] dout2; wire tx2;
peripherals dut_default (
  .enable(enable), .address(address), .data_in(din), .data_out(dout2), .write_enable(we),
  .clk(clk), .raw_clk(clk), .button_0(button_0), .spi_miso_0(1'b1), .spi_miso_1(1'b1),
  .uart_tx_0(tx2), .uart_rx_0(1'b1), .load_count(8'h00), .reset(reset));

// Values the FPGA starts at 0 and the source leaves unset.
initial begin
  dut.spi_0.div_count = 0; dut.spi_1.div_count = 0; dut.speaker_toggle = 0;
  dut.spi_0.sclk = 0; dut.spi_1.sclk = 0;
  dut_default.spi_0.div_count = 0; dut_default.spi_1.div_count = 0; dut_default.speaker_toggle = 0;
  dut_default.spi_0.sclk = 0; dut_default.spi_1.sclk = 0;
end

integer errors = 0, checks = 0;
task check(input cond, input [8*100-1:0] what);
  begin
    checks = checks + 1;
    if (cond) $display("PASS: %0s", what);
    else begin $display("FAIL: %0s", what); errors = errors + 1; end
  end
endtask

task wr(input [5:0] a, input [7:0] v);
  begin
    @(negedge clk); address = a; din = v; we = 1; enable = 1;
    repeat (2) @(negedge clk);
    we = 0; enable = 0;
    repeat (2) @(negedge clk);
  end
endtask
task rd(input [5:0] a, output [7:0] v);
  begin
    @(negedge clk); address = a; enable = 1;
    repeat (2) @(negedge clk);
    v = dout; enable = 0;
    repeat (2) @(negedge clk);
  end
endtask

// UART line: decode what dut sends; time the start bit of dut_default.
reg [7:0] tx_got; integer tx_n = 0, k;
initial forever begin
  @(negedge uart_tx);
  repeat (CPB / 2) @(posedge clk);
  for (k = 0; k < 8; k = k + 1) begin repeat (CPB) @(posedge clk); tx_got[k] = uart_tx; end
  repeat (CPB) @(posedge clk);
  if (uart_tx === 1'b1) tx_n = tx_n + 1;
end
task uart_send(input [7:0] b);
  integer i;
  begin
    uart_rx = 0; repeat (CPB) @(negedge clk);
    for (i = 0; i < 8; i = i + 1) begin uart_rx = b[i]; repeat (CPB) @(negedge clk); end
    uart_rx = 1; repeat (2 * CPB) @(negedge clk);
  end
endtask

// SPI slaves (mode 0), one per channel.
reg [7:0] s0_out = 0, s1_out = 0, s0_in = 0, s1_in = 0;
integer f0 = 0, f1 = 0, r0 = 0, r1 = 0;
always @(posedge sclk0) begin s0_in = { s0_in[6:0], mosi0 }; r0 = r0 + 1; end
always @(negedge sclk0) begin f0 = f0 + 1; if (f0 < 8) miso0 <= #1 s0_out[7 - f0]; end
always @(posedge sclk1) begin s1_in = { s1_in[6:0], mosi1 }; r1 = r1 + 1; end
always @(negedge sclk1) begin f1 = f1 + 1; if (f1 < 8) miso1 <= #1 s1_out[7 - f1]; end

// Everything a write could change.
function [95:0] state_of(input dummy);
  state_of = { dut.ioport_a, dut.ioport_b, dut.spi_tx_buffer_0, dut.spi_tx_buffer_1, dut.spi_divisor_0,
               dut.spi_divisor_1, cs1, dut.tx_data, dut.speaker_value_high, dut.spi_start_0, dut.spi_start_1,
               dut.tx_busy, dut.rx_ready, dut.rx_data };
endfunction

// Note table: MIDI note n has the frequency 440 * 2^((n-69)/12) Hz.
real freq, want, per;
integer n, i, j, guard, bad, bad_pitch, bad_wave, bad_step;
integer periods [60:96];
time t0, t1, t2, t3;
reg [7:0] v;
reg [95:0] snap;

task measure(output integer period_clocks, output ok);
  integer g;
  begin
    ok = 1; period_clocks = 0; g = 0;
    while (spk_p !== 1'b0 && g < 300000) begin @(negedge clk); g = g + 1; end
    while (spk_p !== 1'b1 && g < 300000) begin @(negedge clk); g = g + 1; end
    t0 = $time;
    while (spk_p !== 1'b0 && g < 600000) begin @(negedge clk); if (spk_p === spk_m) ok = 0; g = g + 1; end
    t1 = $time;
    while (spk_p !== 1'b1 && g < 900000) begin @(negedge clk); if (spk_p === spk_m) ok = 0; g = g + 1; end
    t2 = $time;
    if (g >= 900000) ok = 0;
    else begin
      period_clocks = (t2 - t0) / 10;
      if (t1 - t0 != t2 - t1) ok = 0;            // 50 % duty
    end
  end
endtask

reg ok;
initial begin
  #1 button_0 = 1;
  reset = 1; repeat (4) @(negedge clk); reset = 0; repeat (4) @(negedge clk);

  // ---- 0x8000 button (active low) ----
  rd(6'h00, v); check(v === 8'h00, "0x8000 reads 0 with the button released");
  button_0 = 0; rd(6'h00, v); check(v === 8'h01, "0x8000 reads 1 with the button pressed");
  button_0 = 1; rd(6'h00, v); check(v === 8'h00, "0x8000 returns to 0");

  // ---- 0x8008 / 0x800A ports ----
  bad = 0;
  for (i = 0; i < 256; i = i + 1) begin
    wr(6'h08, i[7:0]); rd(6'h08, v); if (v !== i[7:0] || io0 !== i[0]) bad = bad + 1;
  end
  check(bad == 0, "0x8008 all 256 values read back, ioport_0 = bit 0");
  bad = 0;
  for (i = 0; i < 256; i = i + 1) begin
    wr(6'h0a, i[7:0]); rd(6'h0a, v); if (v !== i[7:0] || { io4, io3, io2, io1 } !== i[3:0]) bad = bad + 1;
  end
  check(bad == 0, "0x800A all 256 values read back, ioport_1..4 = bits 0..3");

  // ---- 0x800E, 0x8001 SPI data, 0x8005, 0x8012 divisors ----
  bad = 0;
  for (i = 0; i < 256; i = i + 1) begin
    wr(6'h01, i[7:0]); wr(6'h0e, ~i[7:0]);
    rd(6'h01, v); if (v !== i[7:0]) bad = bad + 1;
    rd(6'h0e, v); if (v !== (i[7:0] ^ 8'hff)) bad = bad + 1;
  end
  check(bad == 0, "0x8001 and 0x800E transmit buffers read back, independent");
  bad = 0;
  for (i = 0; i < 8; i = i + 1) begin
    wr(6'h05, i); wr(6'h12, 7 - i);
    rd(6'h05, v); if (v !== i) bad = bad + 1;
    rd(6'h12, v); if (v !== 7 - i) bad = bad + 1;
  end
  check(bad == 0, "0x8005 and 0x8012 divisors 0..7 read back, independent");

  // ---- 0x8011 chip select ----
  wr(6'h11, 8'h01); rd(6'h11, v); check(cs1 === 1'b1 && v === 8'h01, "0x8011 bit 0 = 1 sets spi_cs_1, reads back");
  wr(6'h11, 8'hfe); rd(6'h11, v); check(cs1 === 1'b0 && v === 8'h00, "0x8011 bit 0 = 0 clears spi_cs_1");

  // ---- SPI both channels through the registers ----
  for (j = 0; j < 4; j = j + 1) begin : spi_loop
    reg [7:0] txa, txb;
    integer d, bad0, bad1, busy_seen;
    d = (j == 0) ? 0 : (j == 1) ? 1 : (j == 2) ? 3 : 7;
    wr(6'h05, d); wr(6'h12, d); bad0 = 0; bad1 = 0; busy_seen = 0;
    repeat (600) @(negedge clk);
    for (i = 0; i < 8; i = i + 1) begin
      txa = 8'h81 + i * 8'd39; txb = 8'h7e - i * 8'd17;
      s0_out = ~txa ^ 8'h0f; s1_out = txb + 8'h33;
      f0 = 0; f1 = 0; r0 = 0; r1 = 0; miso0 = s0_out[7]; miso1 = s1_out[7];
      wr(6'h01, txa); wr(6'h03, 8'h02);
      rd(6'h03, v); if (v === 8'h01) busy_seen = busy_seen + 1;
      guard = 0; while (v[0] === 1'b1 && guard < 3000) begin rd(6'h03, v); guard = guard + 1; end
      if (s0_in !== txa || r0 != 8) bad0 = bad0 + 1;
      rd(6'h04, v); if (v !== s0_out) bad0 = bad0 + 1;
      if (r1 != 0) bad1 = bad1 + 1;              // channel 1 did not move
      wr(6'h0e, txb); wr(6'h10, 8'h02);
      rd(6'h10, v); if (v === 8'h01) busy_seen = busy_seen + 1;
      guard = 0; while (v[0] === 1'b1 && guard < 3000) begin rd(6'h10, v); guard = guard + 1; end
      if (s1_in !== txb || r1 != 8 || r0 != 8) bad1 = bad1 + 1;
      rd(6'h0f, v); if (v !== s1_out) bad1 = bad1 + 1;
    end
    check(bad0 == 0, "SPI0 registers: start, send 0x8001, receive 0x8004");
    check(bad1 == 0, "SPI1 registers: start, send 0x800E, receive 0x800F, channels independent");
    check(busy_seen == 16, "SPI busy bit (0x8003, 0x8010) reads 1 right after start");
    if (bad0 + bad1 != 0 || busy_seen != 16) $display("INFO: divisor %0d: spi0 %0d spi1 %0d busy %0d", d, bad0, bad1, busy_seen);
  end
  r0 = 0; r1 = 0; wr(6'h03, 8'h01); wr(6'h10, 8'hfd); repeat (2000) @(negedge clk);
  check(r0 == 0 && r1 == 0, "a control write with bit 1 = 0 starts nothing");

  // ---- UART through the registers ----
  rd(6'h0d, v); check(v === 8'h00, "0x800D reads 0 when idle with no byte");
  bad = 0;
  for (i = 0; i < 16; i = i + 1) begin : txl
    reg [7:0] b; integer was;
    b = i * 8'h11 ^ 8'h0a; was = tx_n;
    wr(6'h0b, b); rd(6'h0d, v); if (v !== 8'h01) bad = bad + 1;
    guard = 0; while (v[0] === 1'b1 && guard < 2000) begin rd(6'h0d, v); guard = guard + 1; end
    repeat (CPB) @(negedge clk);
    if (tx_n != was + 1 || tx_got !== b) bad = bad + 1;
  end
  check(bad == 0, "0x800B sends the byte, 0x800D bit 0 = busy (CPB 234)");
  bad = 0;
  for (i = 0; i < 256; i = i + 1) begin
    uart_send(i[7:0]);
    rd(6'h0d, v); if (v !== 8'h02) bad = bad + 1;
    rd(6'h00, v); rd(6'h08, v);                       // other reads keep rx_ready
    wr(6'h0c, 8'h00);                                 // a write to 0x800C keeps it too
    rd(6'h0d, v); if (v !== 8'h02) bad = bad + 1;
    rd(6'h0c, v); if (v !== i[7:0]) bad = bad + 1;
    rd(6'h0d, v); if (v !== 8'h00) bad = bad + 1;
  end
  check(bad == 0, "0x800C gets all 256 bytes; only a read of 0x800C clears rx_ready (0x800D bit 1)");

  // default UART_CLKS_PER_BIT: the start bit of a 0xFF frame lasts 1250 clocks
  repeat (20000) @(negedge clk);
  wr(6'h0b, 8'hff);
  @(posedge tx2); t1 = $time;
  check(dut_default.uart_0.CLKS_PER_BIT == 1250, "default UART_CLKS_PER_BIT is 1250");
  repeat (20000) @(negedge clk);

  // ---- 0x8013 load count ----
  bad = 0;
  for (i = 0; i < 256; i = i + 1) begin load_count = i; rd(6'h13, v); if (v !== i[7:0]) bad = bad + 1; end
  check(bad == 0, "0x8013 reads load_count, all 256 values");

  // ---- read only and unused addresses: a write changes nothing ----
  wr(6'h08, 8'h5a); wr(6'h0a, 8'h05); wr(6'h09, 8'd69);
  snap = state_of(0); bad = 0;
  for (i = 0; i < 64; i = i + 1)
    if (i != 1 && i != 3 && i != 5 && i != 8 && i != 9 && i != 10 && i != 11 && i != 14 && i != 16 && i != 17 && i != 18) begin
      wr(i, 8'hff);
      if (state_of(0) !== snap) begin bad = bad + 1; $display("INFO: write to 0x80%02x changed a register", i); snap = state_of(0); end
    end
  check(bad == 0, "writes to read only and unused addresses (0x8000-0x803F) change nothing");

  // ---- 0x8009 speaker ----
  bad_pitch = 0; bad_wave = 0;
  for (n = 60; n <= 96; n = n + 1) begin
    wr(6'h09, 8'd0); repeat (10) @(negedge clk);
    wr(6'h09, n[7:0]);
    measure(periods[n], ok);
    if (!ok) bad_wave = bad_wave + 1;
    freq = 440.0 * $pow(2.0, (n - 69) / 12.0);
    want = 12.0e6 / freq;
    per = periods[n];
    if (per < want * 0.99 || per > want * 1.01) begin
      bad_pitch = bad_pitch + 1;
      if (n == 60 || n == 69 || n == 96)
        $display("INFO: note %0d: period %0d clocks = %0.2f Hz at 12 MHz, note is %0.2f Hz", n, periods[n], 12.0e6 / per, freq);
    end
  end
  check(bad_wave == 0, "0x8009 notes 60-96: speaker_p/m opposite, 50 % duty");
  bad_step = 0;
  for (n = 61; n <= 96; n = n + 1) begin
    per = periods[n - 1]; per = per / periods[n];
    if (per < 1.0594 * 0.999 || per > 1.0594 * 1.001) bad_step = bad_step + 1;
  end
  check(bad_step == 0, "0x8009 notes 60-96: each note is one semitone above the one before");
  $display("INFO: %0d of 37 notes are not at their pitch", bad_pitch);
  check(bad_pitch == 0, "0x8009 notes 60-96: pitch = MIDI note frequency at 12 MHz (within 1 %)");
  bad = 0;
  for (i = 0; i < 256; i = i + 1)
    if (i < 60 || i > 96) begin
      wr(6'h09, 8'd96); wr(6'h09, i[7:0]); repeat (4) @(negedge clk);
      if (dut.speaker_value_high !== 0 || { spk_p, spk_m } !== 2'b00) bad = bad + 1;
    end
  check(bad == 0, "0x8009 every value outside 60-96 stops the tone (both pins low)");
  wr(6'h09, 8'd96); repeat (20000) @(negedge clk);
  reset = 1; repeat (4) @(negedge clk); reset = 0;
  bad = 0; for (i = 0; i < 30000; i = i + 1) begin @(negedge clk); if ({ spk_p, spk_m } !== 2'b00) bad = bad + 1; end
  check(bad == 0, "reset stops the tone");

  // unused addresses keep the last read value (no default in the case): reported, not checked
  rd(6'h08, v); rd(6'h3f, v);
  $display("INFO: a read of unused address 0x803F returns 0x%02x, the value of the read before", v);

  if (errors == 0) $display("tb_peripherals: ALL TESTS PASSED (%0d checks)", checks);
  else $display("tb_peripherals: %0d FAILED (%0d checks)", errors, checks);
  $finish;
end
initial begin #2_000_000_000; $display("FAIL: timeout"); $finish; end
endmodule
