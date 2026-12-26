// tb_sd_miss: the real CPU with memory_bus.v, sd_card.v and the SD card model. RAM and
// ROM have their data in the first clock of an access. The data and the busy signal of all
// other targets come one raw clock after the address. So a CPU that takes its data in the first clock of an access gets old data, and
// a sector that is not in the buffer does not stop it. The program reads bytes of 2
// sectors. A new sector must stop the CPU, and each byte must be right.
//
// It also checks that the CPU ends each access: the bus is free for one clock or
// more before the next one. The parts on the bus find an access by the rise of
// bus_enable, so two accesses without this clock would be one.
// The runner writes sd_image.txt (byte i = i*7 + (i>>9)*13 + 1).
`timescale 1ns/1ps
module tb_sd_miss;
localparam READS = 7;
reg clk = 0;
always #18.518 clk = ~clk;
reg button_reset = 0;
wire sd_di, sd_do, sd_clk, sd_cs;

w65c832 #(.ROM_FILE("rom.txt")) dut (
  .raw_clk(clk), .sd_card_do(sd_do), .sd_card_di(sd_di), .sd_card_clk(sd_clk), .sd_card_cs(sd_cs),
  .button_reset(button_reset), .button_halt(1'b1), .button_program_select(1'b1), .button_0(1'b1),
  .spi_miso_0(1'b1), .spi_miso_1(1'b1), .irq(1'b0), .nmi(1'b0), .uart_rx_0(1'b1));
sd_card_model #(.IMAGE_FILE("sd_image.txt")) sd (.sclk(sd_clk), .mosi(sd_di), .cs_n(sd_cs), .miso(sd_do));

integer fails = 0, checks = 0;
task check(input cond, input [8*100-1:0] what);
  begin
    checks = checks + 1;
    if (cond) $display("PASS: %0s", what);
    else begin $display("FAIL: %0s", what); fails = fails + 1; end
  end
endtask
function [7:0] sd_b(input [23:0] i); sd_b = i[17:0] * 7 + i[17:9] * 13 + 1; endfunction

// The addresses of the reads, and 1 = the sector is not in the buffer.
reg [15:0] from [0:READS-1];
reg [READS-1:0] miss = 7'b1010101;
integer i, at;
initial begin
  from[0] = 16'hc005; from[1] = 16'hc1ff; from[2] = 16'hc200; from[3] = 16'hc3fe;
  from[4] = 16'hc006; from[5] = 16'hc005; from[6] = 16'hc207;
  #1;                                        // after $readmemh of rom.v
  at = 0;
  for (i = 0; i < READS; i = i + 1) begin    // LDA from[i]; STA $10 + i
    dut.memory_bus_0.rom_0.memory[at] = 8'had;
    { dut.memory_bus_0.rom_0.memory[at + 2], dut.memory_bus_0.rom_0.memory[at + 1] } = from[i];
    dut.memory_bus_0.rom_0.memory[at + 3] = 8'h85;
    dut.memory_bus_0.rom_0.memory[at + 4] = 8'h10 + i;
    at = at + 5;
  end
  dut.memory_bus_0.rom_0.memory[at] = 8'hdb; // STP
end
always @(negedge clk) if (button_reset && dut.state == 6'd1 && dut.delay_loop > 4) dut.delay_loop = 2;

// ---- each access as the bus sees it ----
reg enable_last = 0, halted = 0, running = 0;
reg [23:0] address = 0;
integer rises = 0, ends = 0, reads = 0, clocks = 0, bad_data = 0, bad_halt = 0, moved = 0, too_short = 0, too_long = 0;
wire enable = dut.mem_bus_enable;
wire ends_now = enable && dut.cpu_enable && !dut.mem_bus_halted;
wire is_sd = dut.mem_address >= 24'h00c000;
always @(posedge clk) if (button_reset && !dut.mem_bus_reset) begin
  enable_last <= enable;
  if (enable && !enable_last) begin
    rises = rises + 1;
    clocks = 1;
    halted = 0;
    address = dut.mem_address;
  end else if (enable) begin
    clocks = clocks + 1;
    if (dut.mem_address !== address) moved = moved + 1;
  end
  if (enable && dut.mem_bus_halted) halted = 1;
  if (ends_now) begin
    ends = ends + 1;
    if (clocks < 2 && address >= 24'h008000) too_short = too_short + 1;
    if (clocks != 1 && address < 24'h008000) too_long = too_long + 1;
    if (is_sd) begin
      if (reads < READS && (halted !== miss[reads] || address !== from[reads])) bad_halt = bad_halt + 1;
      if (dut.mem_read !== sd_b(address)) bad_data = bad_data + 1;
      reads = reads + 1;
    end
  end
end

integer t = 0, bad = 0;
initial begin
  repeat (8) @(posedge clk);
  @(negedge clk) button_reset = 1;
  while (dut.state != 6'd63 && t < 400000) begin @(posedge clk); t = t + 1; end
  repeat (4) @(posedge clk);
  for (i = 0; i < READS; i = i + 1)
    if (dut.memory_bus_0.ram_0.memory[16 + i] !== sd_b(from[i])) bad = bad + 1;
  check(dut.state == 6'd63, "the program ends");
  check(reads == READS && bad_data == 0, "the CPU takes the byte of the card in each read");
  check(bad == 0, "all bytes are in RAM");
  check(bad_halt == 0, "a new sector halts the CPU, a sector in the buffer does not");
  check(sd.reads == 4, "4 sectors are loaded");
  check(moved == 0, "the address stays in an access, also while the bus halts");
  check(too_short == 0, "each access to the card lasts 2 raw clocks or more");
  check(too_long == 0 && rises > 5 * READS, "each access to RAM and ROM lasts 1 raw clock");
  check(rises == ends && rises > 5 * READS, "a clock without an access follows each access");
  if (fails == 0) $display("tb_sd_miss: ALL TESTS PASSED (%0d checks)", checks);
  else $display("tb_sd_miss: %0d FAILED (%0d checks)", fails, checks);
  $finish;
end
endmodule
