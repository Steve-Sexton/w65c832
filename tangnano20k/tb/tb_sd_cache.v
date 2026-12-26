// tb_sd_cache: src/memory_bus.v with sd_cache.v (define SD_SECTORS) and the SD card model.
// An access lasts two raw clocks (RAM and ROM: one) and begins at any raw clock. While the bus halts, the bench
// looks at every second clock, like the CPU. A model in the bench knows which sectors must be
// in the buffer: the last SD_SECTORS ones that were loaded.
// The card is strict: it wants its CRC bytes read and 8 pulses after each command, or it does
// not answer any more.
// The runner writes bus_rom.txt and sd_image.txt as for tb_memory_bus.
`timescale 1ns/1ps
module tb_sd_cache;
parameter WAIT = 2;                          // bytes of the card before the data token
localparam N = `SD_SECTORS;
reg clk = 0;
always #5 clk = ~clk;

reg [23:0] addr = 0;
reg [7:0] din = 0;
reg bus_enable = 0, we = 0, reset = 1;
reg [23:0] early_addr = 0;                   // the early signals: in the clock before the access
reg [7:0] early_din = 0;
reg early_we = 0;
wire [7:0] dout;
wire halt, sd_mosi, sd_sclk, sd_cs, sd_miso, io0;

memory_bus #(.ROM_FILE("bus_rom.txt"), .UART_CLKS_PER_BIT(234)) dut (
  .address(addr), .data_in(din), .data_out(dout), .bus_enable(bus_enable), .write_enable(we),
  .early_address(early_addr), .early_data_in(early_din), .early_write(early_we), .bus_fast(),
  .bus_halt(halt), .clk(clk), .raw_clk(clk), .ioport_0(io0), .button_0(1'b1), .spi_miso_0(1'b1),
  .spi_miso_1(1'b1), .uart_rx_0(1'b1), .sd_card_di(sd_mosi), .sd_card_do(sd_miso),
  .sd_card_clk(sd_sclk), .sd_card_cs(sd_cs), .reset(reset));

sd_card_model #(.IMAGE_FILE("sd_image.txt"), .WAIT(WAIT), .STRICT(1)) sd (.sclk(sd_sclk), .mosi(sd_mosi), .cs_n(sd_cs), .miso(sd_miso));

integer errors = 0, checks = 0;
task check(input cond, input [8*100-1:0] what);
  begin
    checks = checks + 1;
    if (cond) $display("PASS: %0s", what);
    else begin $display("FAIL: %0s", what); errors = errors + 1; end
  end
endtask

function [7:0] sd_b(input [23:0] i); sd_b = i[17:0] * 7 + i[17:9] * 13 + 1; endfunction

integer now = 0, halted, seed = 1;
always @(posedge clk) now = now + 1;

task bus(input write, input [23:0] a, input [7:0] v, output [7:0] d);
  begin
    repeat ($random(seed) & 3) @(posedge clk);
    early_addr <= a; early_din <= v; early_we <= write;
    @(posedge clk); addr <= a; din <= v; we <= write; bus_enable <= 1; early_we <= 0;
    halted = 0;
    repeat (a <= 24'h007fff ? 1 : 2) @(posedge clk);
    while (halt && halted < 2000000) begin halted = halted + 2; repeat (2) @(posedge clk); end
    d = dout;
    we <= 0; bus_enable <= 0;
  end
endtask

// ---- the model ----
reg [14:0] held [0:15];
integer loads = 0, k;
reg known;
task look(input [23:0] a);                   // a read of the card area
  begin
    known = 0;
    for (k = 0; k < N && k < loads; k = k + 1) if (held[(loads - 1 - k) % 16] == a[23:9]) known = 1;
    if (!known) begin held[loads % 16] = a[23:9]; loads = loads + 1; end
  end
endtask

integer bad, bad_halt, bad_loads, i, j, first, last, start, whole;
reg [7:0] v;
reg [23:0] a;
task read_card(input [23:0] at);
  begin
    look(at);
    bus(0, at, 0, v);
    if (v !== sd_b(at)) begin bad = bad + 1; if (bad < 4) $display("INFO: %06x read %02x, card has %02x", at, v, sd_b(at)); end
    if (!known && halted == 0) bad_halt = bad_halt + 1;
  end
endtask
task clear; begin bad = 0; bad_halt = 0; bad_loads = 0; end endtask
integer rest;
task card_rests;                             // until the last load has ended
  begin
    repeat (4) @(posedge clk);
    rest = 0;
    while ((sd_cs === 1'b0 || sd.pulses < 8) && rest < 200000) begin @(posedge clk); rest = rest + 1; end
    repeat (4) @(posedge clk);
  end
endtask

initial begin
  repeat (10) @(posedge clk); reset <= 0; repeat (4) @(posedge clk);

  // ---- writes ----
  clear;
  for (i = 0; i < 20; i = i + 1) begin bus(1, 24'h00c000 + i * 24'h003210, 8'h55, v); if (halted != 0) bad = bad + 1; end
  repeat (3000) @(posedge clk);
  check(bad == 0 && sd.cmd_count == 0 && sd_cs === 1'b1, "writes to the card area before the first read: no halt, no command");

  // ---- one sector ----
  clear;
  read_card(24'h00c000);
  check(bad == 0 && halted > 100 && sd.reads == 1, "the first read starts the card and loads one sector");
  start = now; read_card(24'h00c1ff); whole = now - start;
  check(bad == 0 && halted > 512 * 16, "the last byte of the sector comes with the end of the load");
  for (i = 0; i < 512; i = i + 1) begin read_card(24'h00c000 + i); if (halted != 0) bad_halt = bad_halt + 1; end
  check(bad == 0 && bad_halt == 0 && sd.reads == 1, "then all 512 bytes, without halt and without a new load");

  // ---- the CPU goes on in a load ----
  clear;
  start = now; read_card(24'h010000); first = now - start;
  bus(0, 24'h010001, 0, v); j = v === sd_b(24'h010001) && halted > 0;
  start = now; bus(1, 24'h000010, 8'ha7, v); bus(0, 24'h000010, 0, v);
  check(v === 8'ha7 && now - start < 20 && sd_cs === 1'b0, "RAM works while a sector comes");
  bus(1, 24'h008008, 8'h01, v); bus(0, 24'h008008, 0, v);
  check(v === 8'h01 && io0 === 1'b1 && sd_cs === 1'b0, "I/O works while a sector comes");
  look(24'h00c123); bus(0, 24'h00c123, 0, v);
  check(v === sd_b(24'h00c123) && halted == 0 && sd_cs === 1'b0, "another sector in the buffer is read while a sector comes");
  bus(1, 24'h010000, 8'h00, v);
  check(halted == 0 && sd_cs === 1'b0, "a write to the sector that comes does not halt");
  read_card(24'h010000);
  check(bad == 0 && halted == 0 && j && first < whole / 4, "the first byte is there before a quarter of the load");
  for (i = 0; i < 512; i = i + 1) read_card(24'h010000 + i);
  check(bad == 0 && sd.reads == 2, "the sector is right after that");
  clear;
  read_card(24'h020000 + 300); read_card(24'h020000 + 100);
  check(bad == 0 && halted == 0, "a byte in the middle, then one before it without halt");
  read_card(24'h030010);
  check(bad == 0 && halted > 512 * 8 && sd.reads == 4, "a new sector waits for the end of the load");
  card_rests;

  check(sd.pulses == 8, "the card gets 8 pulses after a load, also when the CPU does not need it");
  clear;
  for (i = 0; i < 6; i = i + 1) read_card(24'h070000 + i * 24'h000600 + i);
  check(bad == 0, "from sector to sector while each one still comes");
  card_rests;

  // ---- which sectors stay ----
  clear;
  for (i = 0; i < N; i = i + 1) read_card(24'h012000 + i * 512 + i);
  card_rests;
  for (j = 0; j < 40; j = j + 1) begin read_card(24'h012000 + (j % N) * 512 + 37 * (j % 13)); if (halted != 0) bad_halt = bad_halt + 1; end
  check(bad == 0 && bad_halt == 0 && sd.reads == loads, "SD_SECTORS sectors in turn: no halt, no load");
  for (i = 0; i < 50; i = i + 1) bus(1, 24'h018000 + i * 512, 8'h11, v);
  for (j = 0; j < N; j = j + 1) begin read_card(24'h012000 + j * 512); if (halted != 0) bad_halt = bad_halt + 1; end
  check(bad == 0 && bad_halt == 0 && sd.reads == loads, "writes to 50 other sectors throw no sector out");
  read_card(24'h01e000); card_rests;
  clear;
  for (j = 1; j < N; j = j + 1) begin read_card(24'h012000 + j * 512); if (halted != 0) bad_halt = bad_halt + 1; end
  check(bad == 0 && bad_halt == 0 && sd.reads == loads, "a new sector throws out only the oldest one");
  i = sd.reads; read_card(24'h012000);
  card_rests;
  check(bad == 0 && halted > 0 && sd.reads == i + 1, "the oldest one is loaded again");
  bus(0, 24'h008013, 0, v);
  check(v === sd.reads[7:0], "load_count equals the number of block reads");

  // ---- each bit of the page number ----
  clear;
  for (i = 9; i < 24; i = i + 1) begin
    a = 24'h05a600 ^ (24'd1 << i);
    read_card(24'h05a600); j = loads;
    read_card(a);
    if ({ sd.cmd[2], sd.cmd[3], sd.cmd[4] } !== a || loads != j + 1) bad = bad + 1;
    card_rests;
  end
  check(bad == 0 && sd.reads == loads, "a change of any one address bit from 9 to 23 loads the new page");

  // ---- random: runs in a few pages, writes, RAM ----
  clear;
  a = 24'h010000;
  for (i = 0; i < 6000; i = i + 1) begin
    j = $random(seed) & 1023;
    if (j < 8) a = 24'h010000 + ((($random(seed) >> 3) & 15) * 512) + ($random(seed) & 511);
    else if (j < 40) a = { held[(loads + 15 - (j & 3)) % 16], a[8:0] };
    else if (j < 60) a[8:0] = j * 37;
    else a[8:0] = a[8:0] + 1;
    if (j > 1000) begin bus(1, a ^ 24'h000200, j, v); if (halted != 0) bad_halt = bad_halt + 1; end
    else if (j > 980) begin bus(1, j, j, v); bus(0, j, 0, v); if (v !== j[7:0]) bad = bad + 1; end
    else read_card(a);
  end
  card_rests;
  check(bad == 0, "6000 random accesses: data right each time");
  check(bad_halt == 0, "a new sector halts, a write does not");
  check(sd.reads == loads, "loads exactly when the model says so");
  $display("INFO: %0d loads, first byte after %0d clocks, last byte after %0d clocks", loads, first, whole);

  check(sd.too_early == 0 && sd.cut == 0, "each command has its full answer with the CRC, then 8 pulses with CS high");

  // ---- reset in a load ----
  @(posedge clk); addr <= 24'h02e000; bus_enable <= 1;
  repeat (3000) @(posedge clk);
  reset <= 1; bus_enable <= 0;
  repeat (6) @(posedge clk);
  check(sd_cs === 1'b1 && halt === 1'b0, "reset in a load: CS high, bus not halted");
  reset <= 0; loads = 0; i = sd.reads;
  repeat (6) @(posedge clk);
  clear;
  read_card(24'h02e000); read_card(24'h010000); read_card(24'h02e1ff);
  card_rests;
  bus(0, 24'h008013, 0, v);
  check(bad == 0 && sd.reads == i + 2 && v === 8'd2, "after that reset the buffer is empty and the card is set up again");

  check(sd.too_early == 0 && sd.cut == 1, "also after the reset: 8 pulses or more, and only the reset cut a block");
  start = sd.pulses; repeat (5000) @(posedge clk);
  check(sd.pulses == 8 && start == 8, "then SCLK rests");

  if (errors == 0) $display("tb_sd_cache: ALL TESTS PASSED (%0d checks)", checks);
  else $display("tb_sd_cache: %0d FAILED (%0d checks)", errors, checks);
  $finish;
end
// A good reader needs 26 ms. A broken one can halt the bus for ever.
initial begin #100_000_000; $display("FAIL: timeout"); $finish; end
endmodule
