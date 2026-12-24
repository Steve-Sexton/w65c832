// tb_rom_ram: src/rom.v (all 4096 addresses, ROM_FILE and the default name) and
// src/ram.v (all 4096 addresses, neighbours unchanged). The runner writes
// pat.txt (byte i = i*37 + (i>>8)) and rom.txt (byte i = i*11 + (i>>8) + 3).
`timescale 1ns/1ps
module tb_rom_ram;
reg clk = 0;
always #5 clk = ~clk;
reg [11:0] addr = 0;
reg [7:0] din = 0;
reg we = 0;
wire [7:0] q_param, q_default, q_ram;

rom #(.ROM_FILE("pat.txt")) rom_p (.address(addr), .data_out(q_param), .clk(clk));
rom rom_d (.address(addr), .data_out(q_default), .clk(clk));
ram ram_0 (.address(addr), .data_in(din), .data_out(q_ram), .write_enable(we), .clk(clk));

integer errors = 0, checks = 0;
task check(input cond, input [8*100-1:0] what);
  begin
    checks = checks + 1;
    if (cond) $display("PASS: %0s", what);
    else begin $display("FAIL: %0s", what); errors = errors + 1; end
  end
endtask

reg [7:0] model [0:4095];
integer i, b, bad_p, bad_d, bad, hold_bad;
task rd(input [11:0] a); begin @(negedge clk); addr = a; we = 0; @(negedge clk); end endtask
task wr(input [11:0] a, input [7:0] v);
  reg [7:0] was;
  begin
    @(negedge clk); addr = a; din = v; we = 1; was = q_ram;
    @(negedge clk); we = 0; model[a] = v;
    if (q_ram !== was) hold_bad = hold_bad + 1;
  end
endtask
task peek_neighbour(input [11:0] a);
  begin rd(a); if (q_ram !== model[a]) bad = bad + 1; end
endtask

initial begin
  bad_p = 0; bad_d = 0;
  for (i = 0; i < 4096; i = i + 1) begin
    rd(i);
    if (q_param !== ((i * 37 + (i >> 8)) & 8'hff)) bad_p = bad_p + 1;
    if (q_default !== ((i * 11 + (i >> 8) + 3) & 8'hff)) bad_d = bad_d + 1;
  end
  check(bad_p == 0, "rom: all 4096 addresses read the ROM_FILE contents");
  check(bad_d == 0, "rom: default ROM_FILE is rom.txt, all 4096 addresses");
  // synchronous read: the output changes only at a clock edge
  rd(12'h001); addr = 12'h002; #1;
  check(q_param === 8'd37, "rom: data_out changes only on a clock edge");

  hold_bad = 0;
  for (i = 0; i < 4096; i = i + 1) wr(i, i[7:0] ^ i[11:4]);
  bad = 0; for (i = 0; i < 4096; i = i + 1) begin rd(i); if (q_ram !== model[i]) bad = bad + 1; end
  check(bad == 0, "ram: all 4096 addresses hold their own value");
  // one write at every address; the two neighbours and every single-address-bit partner stay
  bad = 0;
  for (i = 0; i < 4096; i = i + 1) begin
    wr(i, ~model[i]);
    peek_neighbour(i);
    peek_neighbour(i + 1);
    peek_neighbour(i - 1);
    for (b = 0; b < 12; b = b + 1) peek_neighbour(i ^ (1 << b));
  end
  check(bad == 0, "ram: a write changes only its own address (all 4096)");
  bad = 0; for (i = 0; i < 4096; i = i + 1) begin rd(i); if (q_ram !== model[i]) bad = bad + 1; end
  check(bad == 0, "ram: full read back after all writes");
  check(hold_bad == 0, "ram: data_out holds during a write");
  bad = 0;
  for (i = 0; i < 256; i = i + 1) begin wr(12'h5a5, i[7:0]); rd(12'h5a5); if (q_ram !== i[7:0]) bad = bad + 1; end
  check(bad == 0, "ram: all 256 data values");
  if (errors == 0) $display("tb_rom_ram: ALL TESTS PASSED (%0d checks)", checks);
  else $display("tb_rom_ram: %0d FAILED (%0d checks)", errors, checks);
  $finish;
end
endmodule
