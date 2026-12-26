// tb_memory_bus: src/memory_bus.v with sd_card.v and the SD card model.
// The bus is driven like the CPU does it: the early signals are in the clock before the
// access. Data of RAM and ROM is taken one raw clock after the access starts. Data of all
// other parts is taken after two, or two, four ... later while bus_halt = 1. The next access can
// start after one raw clock. The runner writes bus_rom.txt (byte i = i*37 + (i>>8)) and
// sd_image.txt (byte i = i*7 + (i>>9)*13 + 1, 256 KB).
`timescale 1ns/1ps
module tb_memory_bus;
reg clk = 0;
always #18.518 clk = ~clk;

reg [23:0] addr = 0;
reg [7:0] din = 0;
reg bus_enable = 0, we = 0, reset = 1, card_in = 1;
reg [23:0] early_addr = 0;
reg [7:0] early_din = 0;
reg early_we = 0;
wire fast;
wire [7:0] dout;
wire halt, sd_mosi, sd_sclk, sd_cs, card_miso;
wire io0;

memory_bus #(.ROM_FILE("bus_rom.txt"), .UART_CLKS_PER_BIT(234)) dut (
  .address(addr), .data_in(din), .data_out(dout), .bus_enable(bus_enable), .write_enable(we),
  .early_address(early_addr), .early_data_in(early_din), .early_write(early_we), .bus_fast(fast),
  .bus_halt(halt), .clk(clk), .raw_clk(clk), .ioport_0(io0), .button_0(1'b1), .spi_miso_0(1'b1),
  .spi_miso_1(1'b1), .uart_rx_0(1'b1), .sd_card_di(sd_mosi), .sd_card_do(card_in ? card_miso : 1'b1),
  .sd_card_clk(sd_sclk), .sd_card_cs(sd_cs), .reset(reset));

sd_card_model #(.IMAGE_FILE("sd_image.txt")) sd (.sclk(sd_sclk), .mosi(sd_mosi), .cs_n(sd_cs), .miso(card_miso));

integer errors = 0, checks = 0;
task check(input cond, input [8*100-1:0] what);
  begin
    checks = checks + 1;
    if (cond) $display("PASS: %0s", what);
    else begin $display("FAIL: %0s", what); errors = errors + 1; end
  end
endtask

function [7:0] rom_b(input [11:0] i); rom_b = i * 37 + (i >> 8); endfunction
function [7:0] sd_b(input [23:0] i); sd_b = i[17:0] * 7 + i[17:9] * 13 + 1; endfunction

task cpu_edge; @(posedge clk); endtask                    // a CPU step without an access
task access_edge; repeat (addr <= 24'h007fff ? 1 : 2) @(posedge clk); endtask    // a step in an access
// The edge that starts an access. The early signals are there one clock before it.
task start(input [23:0] a, input [7:0] v, input write);
  begin
    early_addr <= a; early_din <= v; early_we <= write;
    cpu_edge; addr <= a; din <= v; we <= write; bus_enable <= 1; early_we <= 0;
    #1;
  end
endtask

integer halted;
task bus_read(input [23:0] a, output [7:0] d);
  begin
    start(a, ~din, 0);
    halted = 0;
    access_edge;
    while (halt && halted < 500000) begin halted = halted + 1; access_edge; end
    d = dout;
    bus_enable <= 0;
  end
endtask
task bus_write(input [23:0] a, input [7:0] v);
  integer g;
  begin
    start(a, v, 1);
    g = 0;
    access_edge;
    while (halt && g < 500000) begin g = g + 1; access_edge; end
    we <= 0; bus_enable <= 0;
  end
endtask

// SD init clock: raw clocks per SCLK, and clocks with CS high before the first command.
integer init_clocks = 0, last_rise = 0, init_per = 0, t = 0;
reg sclk_d = 0, seen_cs = 0;
always @(posedge clk) begin
  t = t + 1;
  sclk_d <= sd_sclk;
  if (sd_cs === 1'b0) seen_cs = 1;
  if (sd_sclk === 1'b1 && sclk_d === 1'b0 && !seen_cs && !reset) begin
    init_clocks = init_clocks + 1; init_per = t - last_rise; last_rise = t;
  end
end

integer i, j, bad, bad_en, bad_fast, bad_halt, reads0, pages;
reg [7:0] v, v2;
reg [23:0] a;

reg [23:0] edges [0:19];
initial begin
  edges[0] = 24'h000000; edges[1] = 24'h000fff; edges[2] = 24'h001000; edges[3] = 24'h003fff;
  edges[4] = 24'h004000; edges[5] = 24'h007fff; edges[6] = 24'h008000; edges[7] = 24'h00bfff;
  edges[8] = 24'h00c000; edges[9] = 24'h00ffff; edges[10] = 24'h010000; edges[11] = 24'h013fff;
  edges[12] = 24'h014000; edges[13] = 24'h018000; edges[14] = 24'h018008; edges[15] = 24'h01ffff;
  edges[16] = 24'h800000; edges[17] = 24'h808008; edges[18] = 24'hff0000; edges[19] = 24'hffffff;
end

initial begin
  repeat (10) @(posedge clk);
  // ---- write enables and pager enable: every bank 0 address and the same offsets in upper banks ----
  we = 1; bus_enable = 1; early_we = 1; bad_en = 0; bad_fast = 0;
  for (j = 0; j < 4; j = j + 1)
    for (i = 0; i < 65536; i = i + 1) begin
      addr = { (j == 0) ? 8'h00 : (j == 1) ? 8'h01 : (j == 2) ? 8'h80 : 8'hff, i[15:0] };
      early_addr = addr; #1;
      if (fast !== (j == 0 && i < 16'h8000)) bad_fast = bad_fast + 1;
      if (dut.ram_write_enable !== (j == 0 && i < 16'h4000)) bad_en = bad_en + 1;
      if (dut.peripherals_write_enable !== (j == 0 && i >= 16'h8000 && i < 16'hc000)) bad_en = bad_en + 1;
      if (dut.peripherals_enable !== (j == 0 && i >= 16'h8000 && i < 16'hc000)) bad_en = bad_en + 1;
      if (dut.flash_rom_enable !== (j != 0 || i >= 16'hc000)) bad_en = bad_en + 1;
    end
  check(bad_en == 0, "write enables and enables: RAM only 0x0000-0x3FFF, I/O only 0x8000-0xBFFF, SD 0xC000 up");
  check(bad_fast == 0, "no wait clock only for 0x0000-0x7FFF: RAM and ROM");
  // the early address chooses only the RAM and ROM byte: the data belongs to the present address
  bad_fast = 0; early_we = 0; early_addr = 24'h000000; addr = 24'h008008; #1;
  if (fast !== 1'b0 || dut.data_out !== dut.peripherals_data_out) bad_fast = bad_fast + 1;
  early_addr = 24'h008008; addr = 24'h000000; #1;
  if (fast !== 1'b1 || dut.data_out !== dut.ram_data_out) bad_fast = bad_fast + 1;
  check(bad_fast == 0, "the choice of the read data uses the present address, not the early one");
  we = 0; bad_en = 0;
  for (i = 0; i < 20; i = i + 1) begin
    addr = edges[i]; early_addr = edges[i]; #1;
    if (dut.ram_write_enable !== 0 || dut.peripherals_write_enable !== 0) bad_en = bad_en + 1;
  end
  bus_enable = 0; #1;
  for (i = 0; i < 20; i = i + 1) begin
    addr = edges[i]; #1;
    if (dut.flash_rom_enable !== 0 || dut.peripherals_enable !== 0 || halt !== 1'b0) bad_en = bad_en + 1;
  end
  check(bad_en == 0, "no write enable without write_enable, no pager or I/O enable without bus_enable");
  repeat (4) @(posedge clk);
  reset <= 0;
  repeat (4) @(posedge clk);

  // ---- RAM and ROM at the bank edges ----
  bus_write(24'h000000, 8'h11); bus_write(24'h000fff, 8'h22);
  bus_read(24'h000000, v); bus_read(24'h000fff, v2);
  check(v === 8'h11 && v2 === 8'h22, "RAM first and last byte");
  bus_read(24'h001000, v); bus_read(24'h003fff, v2);
  check(v === 8'h11 && v2 === 8'h22, "RAM repeats every 4 KB in bank 0x0000-0x3FFF");
  bad = 0;
  for (i = 0; i < 4096; i = i + 1) begin bus_read(24'h004000 + i, v); if (v !== rom_b(i)) bad = bad + 1; end
  check(bad == 0, "ROM bank 1: all 4096 bytes from ROM_FILE at 0x4000");
  bus_read(24'h005000, v); bus_read(24'h007fff, v2);
  check(v === rom_b(0) && v2 === rom_b(12'hfff), "ROM repeats every 4 KB up to 0x7FFF");
  bus_write(24'h004000, ~rom_b(0)); bus_write(24'h007fff, ~rom_b(12'hfff));
  bus_read(24'h004000, v); bus_read(24'h007fff, v2);
  check(v === rom_b(0) && v2 === rom_b(12'hfff), "a write to ROM changes nothing");
  bus_read(24'h000000, v); bus_read(24'h000fff, v2);
  check(v === 8'h11 && v2 === 8'h22, "a write to ROM does not reach RAM");

  // ---- peripherals ----
  bus_write(24'h008008, 8'h5b);
  bus_read(24'h008008, v);
  check(v === 8'h5b && io0 === 1'b1, "0x8008 write and read through the bus");
  bus_read(24'h00bfc8, v);
  check(v === 8'h5b, "I/O repeats every 64 bytes up to 0xBFFF (0xBFC8 = 0x8008)");
  bus_read(24'h008000, v);
  check(v === 8'h00, "0x8000 button through the bus");
  bus_read(24'h000008, v);
  bus_write(24'h000008, 8'ha4); bus_read(24'h008008, v); bus_read(24'h000008, v2);
  check(v === 8'h5b && v2 === 8'ha4, "RAM writes and I/O writes do not cross");

  // ---- SD pager ----
  bus_read(24'h008013, v);
  check(v === 8'd0 && sd.reads == 0, "load_count is 0 and no card read before the first SD access");
  bus_read(24'h00c000, v);
  check(halted > 100, "the first SD access halts the bus");
  check(v === sd_b(24'h00c000), "first byte after card init and page load is right when bus_halt ends");
  check(sd.reads == 1 && sd.cmd_count >= 3, "card init (CMD0, CMD1) then one block read (CMD17)");
  check({ sd.cmd[1], sd.cmd[2], sd.cmd[3], sd.cmd[4] } === 32'h0000c000, "CMD17 address is the byte address of the page");
  check(init_clocks >= 74, "at least 74 SCLK with CS high before CMD0");
  $display("INFO: init SCLK: %0d clocks with CS high, %0d raw clocks per period (%0d kHz at 27 MHz)", init_clocks, init_per, 27000 / init_per);
  check(27000 / init_per <= 400, "init SCLK at most 400 kHz at 27 MHz");
  bus_read(24'h008013, v);
  check(v === 8'd1, "load_count = 1 after one page load");
  bad = 0; bad_halt = 0;
  for (i = 0; i < 512; i = i + 1) begin
    bus_read(24'h00c000 + i, v); if (v !== sd_b(24'h00c000 + i)) bad = bad + 1; if (halted != 0) bad_halt = bad_halt + 1;
  end
  check(bad == 0, "all 512 bytes of the page are right");
  check(bad_halt == 0 && sd.reads == 1, "a cached page is read without halt and without a new load");
  bus_read(24'h000000, v); bus_read(24'h00c1ff, v2);
  check(v === 8'h11 && v2 === sd_b(24'h00c1ff) && sd.reads == 1, "RAM access keeps the cached page");

  // page changes: edges of pages, banks and of the upper address bits
  bad = 0; bad_halt = 0; pages = 0;
  for (i = 0; i < 12; i = i + 1) begin
    case (i)
      0: a = 24'h00c200; 1: a = 24'h00c3ff; 2: a = 24'h00c1ff; 3: a = 24'h00ffff;
      4: a = 24'h010000; 5: a = 24'h0101ff; 6: a = 24'h018008; 7: a = 24'h020000;
      8: a = 24'h03ffff; 9: a = 24'h00fe00; 10: a = 24'h012345; default: a = 24'h02abcd;
    endcase
    reads0 = sd.reads;
    bus_read(a, v);
    if (v !== sd_b(a)) begin bad = bad + 1; $display("INFO: %06x read %02x, card has %02x", a, v, sd_b(a)); end
    if (sd.reads != reads0) pages = pages + 1;
    if ((sd.reads != reads0) != (halted > 0)) bad_halt = bad_halt + 1;
  end
  check(bad == 0, "data is right at the first edge without bus_halt after each page change");
  check(bad_halt == 0 && pages == 10, "bus_halt exactly when a page must be loaded (10 loads in 12 reads)");
  bus_read(24'h008013, v);
  check(v === sd.reads[7:0], "load_count equals the number of block reads");
  bus_read(24'hffffff, v);
  check({ sd.cmd[1], sd.cmd[2], sd.cmd[3], sd.cmd[4] } === 32'h00fffe00 && halted > 0, "top address 0xFFFFFF: block address 0x00FFFE00");
  bus_read(24'h00fe00, v);

  // every bit of the page number: one bit changes, so a new page is loaded
  bad = 0;
  for (i = 9; i < 24; i = i + 1) begin
    bus_read(24'h01c000, v); reads0 = sd.reads; a = 24'h01c000 ^ (24'd1 << i);
    bus_read(a, v);
    if (sd.reads != reads0 + 1 || { sd.cmd[2], sd.cmd[3], sd.cmd[4] } !== a || v !== sd_b(a)) bad = bad + 1;
  end
  check(bad == 0, "a change of any one address bit from 9 to 23 loads the new page");

  // writes into the SD area change nothing and reach no other target
  bus_read(24'h00c000, v);
  bus_write(24'h00c000, ~sd_b(24'h00c000)); bus_write(24'h018008, 8'h00); bus_write(24'h010000, 8'h99);
  bus_read(24'h00c000, v); bus_read(24'h008008, v2);
  check(v === sd_b(24'h00c000) && v2 === 8'h5b, "writes above 0xBFFF change neither the card data nor I/O");
  bus_read(24'h000000, v);
  check(v === 8'h11, "writes above 0xBFFF do not reach RAM");

  // many loads: load_count wraps at 256
  bad = 0;
  for (i = 0; i < 300; i = i + 1) begin
    a = 24'h010000 + (i[7:0] * 512) + (i % 512);
    bus_read(a, v); if (v !== sd_b(a)) bad = bad + 1;
  end
  check(bad == 0, "300 page loads in a row, data right each time");
  bus_read(24'h008013, v);
  check(v === sd.reads[7:0] && sd.reads > 256, "load_count wraps at 256");

  // reset during a page load, then again
  cpu_edge; addr <= 24'h02e000; bus_enable <= 1;
  repeat (3000) @(posedge clk);
  reset <= 1; bus_enable <= 0;
  repeat (6) @(posedge clk);
  check(sd_cs === 1'b1 && halt === 1'b0, "reset during a load: CS high, bus not halted");
  reset <= 0;
  repeat (6) @(posedge clk);
  bus_read(24'h02e000, v);
  check(v === sd_b(24'h02e000) && halted > 100, "after that reset the card is set up again and the page is right");
  bus_read(24'h008013, v);
  check(v === 8'd1, "reset clears load_count");

  // no card: reported, not checked
  reset <= 1; repeat (6) @(posedge clk); card_in = 0; reset <= 0; repeat (6) @(posedge clk);
  cpu_edge; addr <= 24'h00fffe; bus_enable <= 1;
  repeat (300000) @(posedge clk);
  $display("INFO: with no card, a read of 0x00FFFE (BRK vector) is still halted after 300000 clocks: bus_halt = %b", halt);
  bus_enable <= 0;

  if (errors == 0) $display("tb_memory_bus: ALL TESTS PASSED (%0d checks)", checks);
  else $display("tb_memory_bus: %0d FAILED (%0d checks)", errors, checks);
  $finish;
end
initial begin #3_000_000_000; $display("FAIL: timeout"); $finish; end
endmodule
