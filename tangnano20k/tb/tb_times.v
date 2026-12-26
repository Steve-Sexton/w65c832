// The whole system design (rtl/tang20k_top.v) from the 27 MHz pin, with the model of the
// PLL. Program: tb_times.asm. The bench measures in time, on the pins:
//   clock  the CPU clock is RAW_CLK_HZ. The PLL is inside the limits of the chip
//   reset  the CPU waits for the lock of the PLL. The reset ends at an edge of the new clock.
//          A lost lock and S1 start the program again
//   UART   115,200 baud. It also takes bytes from a PC that is 2 % fast or slow
//   SPI    the clock for each divisor, and the data through the pins
//   SD     at most 400 kHz while the card starts, then at most 25 MHz. The card and the pins
//          have time to answer
//   notes  the pitch on the speaker pins
//   LED    the WS2812B times
// The pins have a delay in this bench: 6 ns out and 4 ns in. The data comes 14 ns after the
// falling edge of the SD clock, the longest time in the SD card specification.
`timescale 1ns/1ps
module tb_times;
parameter ROM = "times.txt";
localparam real HZ = `RAW_CLK_HZ;
localparam OUT = 6, IN = 4, CARD = 14;
localparam real BIT = 1.0e9 / 115200;

reg clk_27 = 0, s1 = 0, rx = 1;
always #18.5185 clk_27 = ~clk_27;
wire tx, sd_clk, sd_cmd, sd_cs, miso, spk_p, spk_m, sclk_0, mosi_0, sclk_1, mosi_1, led;
wire [5:0] led_n;
wire #(OUT + IN) loop_0 = mosi_0;
wire #(OUT + IN) loop_1 = mosi_1;
wire #(OUT) card_clk = sd_clk;
wire #(OUT) card_cmd = sd_cmd;
wire #(OUT) card_cs = sd_cs;
wire #(CARD + IN) sd_data = miso;

tang20k_top #(.ROM_FILE (ROM)) dut(
  .clk(clk_27), .s1(s1), .s2(1'b0), .led_n(led_n), .uart_tx(tx), .uart_rx(rx),
  .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat0(sd_data), .sd_dat3(sd_cs), .program_select(1'b1), .ioport(),
  .speaker_p(spk_p), .speaker_m(spk_m), .spi_clk_0(sclk_0), .spi_mosi_0(mosi_0), .spi_miso_0(loop_0),
  .spi_cs_1(), .spi_clk_1(sclk_1), .spi_mosi_1(mosi_1), .spi_miso_1(loop_1), .irq_n(1'b1), .nmi_n(1'b1),
  .rgb_led(led));
sd_card_model #(.IMAGE_FILE("times_sd.txt"), .BLOCKS(97), .STRICT(1)) card(
  .sclk(card_clk), .mosi(card_cmd), .cs_n(card_cs), .miso(miso));

// Cells without a start value are 0 in the FPGA.
initial begin
  dut.system.w65c832_0.memory_bus_0.peripherals_0.spi_0.div_count = 0;
  dut.system.w65c832_0.memory_bus_0.peripherals_0.spi_1.div_count = 0;
  dut.system.w65c832_0.memory_bus_0.peripherals_0.speaker_toggle = 0;
end

integer errors = 0, checks = 0, led_errors = 0;
task check(input cond, input [8*60-1:0] what, input real value);
  begin
    checks = checks + 1;
    if (!cond) begin
      errors = errors + 1;
      if (errors < 20) $display("FAIL: %0s: %0.3f", what, value);
    end
  end
endtask

task led_check(input cond, input [8*60-1:0] what, input real value);
  if (!cond) begin                      // there can be thousands
    led_errors = led_errors + 1;
    if (led_errors < 4) check(0, what, value);
  end
endtask

// ---- clock and reset ----
wire clk = dut.clk_cpu, reset = dut.reset, locked = dut.cpu_clock_0.locked;
wire [5:0] state = dut.system.w65c832_0.state;
realtime clk_rose = 0, lock_rose = 0;
real vco, compare;
integer held = 0, starts = 0;
always @(posedge clk) clk_rose = $realtime;
always @(posedge locked) lock_rose = $realtime;
always @(negedge clk) if (reset) begin
  held = held + 1;
  if (held > 2) check(state == 0, "the CPU is in reset while the PLL is not ready, state", state);
end
always @(negedge reset) if ($realtime > 0) begin
  check(locked === 1 && $realtime - lock_rose > 1.0e9 / HZ, "reset ends after the lock, ns", $realtime - lock_rose);
  check($realtime == clk_rose, "reset ends at an edge of the clock, ns after it", $realtime - clk_rose);
  held = 0;
end
always @(posedge reset) if ($realtime > 0) check(locked === 0, "reset starts only when the lock is lost", 0);
initial begin : clock_rate
  realtime first;
  compare = 27.0 / (dut.cpu_clock_0.pll.IDIV_SEL + 1);
  vco = compare * (dut.cpu_clock_0.pll.FBDIV_SEL + 1) * dut.cpu_clock_0.pll.ODIV_SEL;
  check(compare >= 3, "PLL input after the divider, at least 3 MHz", compare);
  check(vco >= 500 && vco <= 1250, "VCO 500 to 1250 MHz", vco);
  @(negedge reset); first = $realtime;
  repeat (10000) @(posedge clk);
  check($realtime - first > 1.0e13 / HZ * 0.9999 && $realtime - first < 1.0e13 / HZ * 1.0001,
        "CPU clock, MHz", 1.0e7 / ($realtime - first));
  $display("INFO: CPU clock %0.3f MHz, VCO %0.0f MHz", 1.0e7 / ($realtime - first), vco);
end

// ---- UART ----
reg [7:0] got [0:63];
integer count = 0;
reg [7:0] byte_in;
integer b;
realtime start_bit, bit_edge;
always @(negedge tx) if ($realtime > 1000) begin : receive
  start_bit = $realtime;
  for (b = 0; b < 8; b = b + 1) begin
    #(start_bit + (b + 1.5) * BIT - $realtime) byte_in[b] = tx;
  end
  #(start_bit + 9.5 * BIT - $realtime);
  check(tx === 1, "UART stop bit", tx);
  got[count % 64] = byte_in;
  count = count + 1;
end
// The level of 'U' changes at each bit: from the start bit to the stop bit are 9 bits.
always @(posedge tx) bit_edge = $realtime;
always @(count) if (count == 1) begin : baud
  real rate;
  rate = 9.0e9 / (bit_edge - start_bit);
  check(byte_in == "U", "the first byte is U", byte_in);
  check(rate > 115200 * 0.995 && rate < 115200 * 1.005, "UART baud rate", rate);
  $display("INFO: UART %0.0f baud", rate);
end
task send(input [7:0] value, input real speed);
  integer i;
  begin
    rx = 0; #(BIT / speed);
    for (i = 0; i < 8; i = i + 1) begin rx = value[i]; #(BIT / speed); end
    rx = 1; #(BIT / speed);
  end
endtask

// ---- SPI ----
integer pulses_0 = 0, pulses_1 = 0;
realtime rose_0 = 0, rose_1 = 0;
function real spi_period(input integer divisor);
  spi_period = (divisor == 0 ? 2.0 : 4.0 * (1 << divisor)) * 1.0e9 / HZ;
endfunction
function same(input real a, input real b); same = a > b * 0.999 && a < b * 1.001; endfunction
always @(posedge sclk_0) begin
  if (pulses_0 % 8 != 0)
    check(same($realtime - rose_0, spi_period(pulses_0 / 8)), "SPI 0 clock period, ns", $realtime - rose_0);
  if (pulses_0 % 8 == 7 && starts == 0) $display("INFO: SPI divisor %0d: %0.3f MHz", pulses_0 / 8, 1.0e3 / ($realtime - rose_0));
  rose_0 = $realtime; pulses_0 = pulses_0 + 1;
end
always @(posedge sclk_1) begin
  if (pulses_1 % 8 != 0)
    check(same($realtime - rose_1, spi_period(pulses_1 / 8)), "SPI 1 clock period, ns", $realtime - rose_1);
  rose_1 = $realtime; pulses_1 = pulses_1 + 1;
end

// ---- SD card ----
// The card starts until it has answered CMD1 with 0. Then the first read command comes.
realtime sd_rose = 0, sd_fell = 0, sd_short = 1.0e9, sd_slow = 1.0e9, sd_wait = 1.0e9, sd_low = 1.0e9;
integer sd_before = 0;
reg fast = 0;
// The card is ready after its last CMD1: the 8 pulses after this command can be fast.
always @(sd_cs) fast = card.init_left == 0 && card.cmd_count >= 4;
always @(posedge sd_clk) begin
  if (sd_rose > 0) begin
    if (fast && $realtime - sd_rose < sd_short) sd_short = $realtime - sd_rose;
    if (!fast && $realtime - sd_rose < sd_slow) sd_slow = $realtime - sd_rose;
    if (fast && $realtime - sd_fell < sd_wait) sd_wait = $realtime - sd_fell;
  end
  if (sd_cs && card.cmd_count == 0) sd_before = sd_before + 1;
  sd_rose = $realtime;
end
always @(negedge sd_clk) begin
  if (sd_rose > 0 && fast && $realtime - sd_rose < sd_low) sd_low = $realtime - sd_rose;
  sd_fell = $realtime;
end

// ---- speaker ----
task note(input integer n);
  real want, now;
  realtime first;
  begin
    send(n[7:0], 1.0);
    // Two edges first: the level before the new note can be longer or shorter.
    @(posedge spk_p); @(posedge spk_p); first = $realtime;
    check(spk_m === 0, "speaker_m is the opposite of speaker_p", n);
    @(negedge spk_p); #1 check(spk_m === 1, "speaker_m is the opposite of speaker_p", n);
    @(posedge spk_p);
    now = 1.0e9 / ($realtime - first);
    want = 440.0 * $pow(2.0, (n - 69) / 12.0);
    check(now > want * 0.999 && now < want * 1.001, "pitch of the note, Hz", now);
    $display("INFO: note %0d: %0.2f Hz, right is %0.2f Hz", n, now, want);
  end
endtask

// ---- color LED: high 250 to 550 ns = 0, 650 to 950 ns = 1, frames 300 us apart ----
realtime led_rose = 0, led_fell = 0;
integer led_bits = 0, frames = 0;
reg one = 0;
reg [23:0] shift = 0, color = 0;
always @(posedge led) begin : led_low
  realtime low;
  low = $realtime - led_fell;
  if (led_fell > 0) begin
    if (low > 5000) begin
      led_check(low >= 300000, "low between two LED frames, ns", low);
      led_check(led_bits == 24, "bits in an LED frame", led_bits);
      color = { shift[15:8], shift[23:16], shift[7:0] };
      frames = frames + 1; led_bits = 0;
    end else if (one) led_check(low >= 300 && low <= 600, "LED low after a 1, ns", low);
    else led_check(low >= 700 && low <= 1000, "LED low after a 0, ns", low);
  end
  led_rose = $realtime;
end
always @(negedge led) if (led_rose > 0) begin : led_high
  realtime high;
  high = $realtime - led_rose;
  one = high > 600;
  led_check(one ? high >= 650 && high <= 950 : high >= 250 && high <= 550, "LED high time, ns", high);
  shift = { shift[22:0], one }; led_bits = led_bits + 1;
  led_fell = $realtime;
end

// ---- all parts in turn ----
integer i, n;
task restarted(input [8*60-1:0] what);
  integer old;
  begin
    old = count;
    starts = starts + 1; pulses_0 = 0; pulses_1 = 0;
    fork : wait_start
      begin wait (count == old + 1); disable wait_start; end
      begin #5_000_000; disable wait_start; end
    join
    check(count == old + 1 && byte_in == "U", what, count - old);
  end
endtask
initial begin
  wait (count == 18);
  check(got[1] == 0, "SPI data through the pins, wrong bits", got[1]);
  check(pulses_0 == 64 && pulses_1 == 64, "SPI pulses", pulses_0);
  for (i = 0; i < 16; i = i + 1)
    check(got[2 + i] == card.image[24'hc000 + i], "byte from the SD card", i);
  check(sd_before >= 74, "SD clocks before the first command", sd_before);
  check(sd_slow >= 2500, "SD clock while the card starts, ns", sd_slow);
  check(sd_slow <= 12000, "SD clock while the card starts, not too slow, ns", sd_slow);
  check(sd_short >= 40, "SD data clock, ns", sd_short);
  check(sd_low >= 10 && sd_wait >= 10, "SD data clock levels, ns", sd_low);
  // From the falling edge at the FPGA to the sample. 11 ns stay for the FPGA and the wires.
  check(sd_wait >= OUT + CARD + IN + 11, "SD data: time for the answer of the card, ns", sd_wait);
  $display("INFO: SD card %0.1f kHz, then %0.3f MHz. %0.1f ns for an answer", 1.0e6 / sd_slow, 1.0e3 / sd_short, sd_wait);
  // The PC may be 2 % fast or slow.
  for (n = 0; n < 6; n = n + 1) begin
    send(8'h97 + 8'h35 * n, n % 3 == 0 ? 1.0 : n % 3 == 1 ? 1.02 : 0.98);
    #(12 * BIT);
    check(count == 19 + n && byte_in == ((8'h97 + 8'h35 * n) & 8'hff), "echo of a byte", byte_in);
  end
  note(60); note(69); note(96);
  check(frames > 10 && color == 24'h123456 && led_errors == 0, "LED color", color);
  // S1, and a PLL that loses its lock.
  @(negedge clk_27) s1 = 1; #100000 s1 = 0;
  restarted("S1 starts the program again");
  force dut.cpu_clock_0.pll.LOCK = 0;
  #100000 release dut.cpu_clock_0.pll.LOCK; dut.cpu_clock_0.pll.LOCK = 1;
  restarted("a lost lock starts the program again");
  if (errors == 0) $display("tb_times: ALL TESTS PASSED (%0d checks)", checks);
  else $display("tb_times: %0d of %0d checks FAILED", errors, checks);
  $finish;
end
initial begin #60_000_000; $display("FAIL: timeout, %0d bytes received", count); $finish; end
endmodule
