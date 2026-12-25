// The disassembler against a list of cases (made by run_disasm_tb.py). Before each case
// the bench writes 5 bytes to the memory. The memory port is as in monitor_memory_bus.v:
// the byte comes one clock after the grant and is garbage in all other clocks.
//   +slow=1  the grant comes at a random clock (default: always)
`timescale 1ns/1ps
module tb_disasm;
reg clk = 0;
always #1 clk = ~clk;

// 1 byte: kind, 2: E16 E8 N..C, 3: address, 5: memory | 1: length, 1: no_data, 5: bytes, 20: text
reg [303:0] cases [0:65535];
reg [303:0] now;
reg [7:0]   memory [0:65535];
integer total = 0, slow = 0, n, k, errors = 0, clocks, most = 0, bad_reads = 0;

reg request = 0;
wire busy, done, mem_request, char_write;
wire [2:0] length;
wire [39:0] bytes;
wire [4:0] no_data, char_column;
wire [7:0] char;
wire [159:0] text;
wire [15:0] mem_address;
reg allow = 1;
reg [7:0] mem_data = 0;
wire grant = mem_request && allow;
// The inputs are valid only with request.
monitor_disasm dut(
  .clk(clk), .request(request), .kind(request ? now[297:296] : 2'bx),
  .address(request ? now[279:256] : 24'bx), .flags(request ? now[289:280] : 10'bx),
  .busy(busy), .done(done), .length(length), .bytes(bytes), .no_data(no_data), .text(text),
  .char_write(char_write), .char_column(char_column), .char(char),
  .mem_request(mem_request), .mem_address(mem_address), .mem_grant(grant), .mem_data(mem_data));

always @(posedge clk) begin
  mem_data <= grant ? memory[mem_address] : $random;
  allow <= slow == 0 || $random % 4 == 0;
  if (mem_request && mem_address[15:14] == 2) bad_reads <= bad_reads + 1;
end
reg [159:0] stream = 0;
always @(posedge clk) if (char_write) stream[8 * (19 - char_column) +: 8] <= char;

reg [15:0] at;
initial begin
  k = $value$plusargs("slow=%d", slow);
  k = $value$plusargs("total=%d", total);
  $readmemh("cases.hex", cases);
  for (n = 0; n < total; n = n + 1) begin
    now = cases[n];
    for (k = 0; k < 5; k = k + 1) begin
      at = now[271:256] + k;
      memory[at] = now[216 + 8 * (4 - k) +: 8];
    end
    @(negedge clk) request = 1;
    @(negedge clk) request = 0;
    clocks = 1;
    while (!done && clocks < 2000) begin @(negedge clk); clocks = clocks + 1; end
    if (clocks > most) most = clocks;
    if ({ 5'd0, length, 3'd0, no_data, bytes, text } !== now[215:0] || stream !== text || busy) begin
      errors = errors + 1;
      if (errors <= 5)
        $display("FAIL: kind %0d address %h flags %b bytes %h: is %0d %b %h '%s' '%s', must be %0d %b %h '%s'",
                 now[297:296], now[279:256], now[289:280], now[255:216], length, no_data, bytes, text, stream,
                 now[210:208], now[204:200], now[199:160], now[159:0]);
    end
  end
  if (bad_reads != 0) begin errors = errors + 1; $display("FAIL: %0d reads of I/O", bad_reads); end
  if (errors == 0 && total > 0) $display("tb_disasm: ALL TESTS PASSED, %0d cases, at most %0d clocks", total, most);
  else $display("tb_disasm: FAILED (%0d)", errors);
  $finish;
end
endmodule
