// Runs asm/ramtest.asm (build/ramtest.txt, assembled for 0x0400) on the RAM of
// the CPU test build for the last 128 addresses. The first pass must end with 0
// errors. In the second pass the bench changes the byte at the old address
// during 20 writes, as the faulty block RAM did, and all 20 must be found.
`timescale 1ns/1ps
module tb_ramtest;
reg clk = 0;
always #18.518 clk = ~clk;
reg rx = 1;
wire tx;
wire [5:0] led_n;
cputest_top dut(.clk(clk), .led_n(led_n), .uart_tx(tx), .uart_rx(rx));
`define CPU dut.w65c832_0

reg [7:0] code [0:1023];
reg [7:0] m [0:65535];          // copy of the RAM, from the CPU bus
always @(posedge clk)
  if (`CPU.mem_write_enable) m[`CPU.mem_address[15:0]] = `CPU.mem_write;

// Write one byte into the RAM blocks and the copy.
reg [15:0] poke_address;
reg [7:0]  poke_data;
event      poke;
genvar g;
generate
  for (g = 0; g < 32; g = g + 1) begin : blocks
    always @(poke)
      if (poke_address[15:11] == g)
        `CPU.memory_bus_0.ram_0.blocks[g].ram_2k.memory[poke_address[10:0]] = poke_data;
  end
endgenerate
task write(input [15:0] a, input [7:0] d); begin
  poke_address = a; poke_data = d; m[a] = d; -> poke; #0.01;
end endtask

task send(input [7:0] d); integer b; begin
  rx = 0; #1000; for (b = 0; b < 8; b = b + 1) begin rx = d[b]; #1000; end rx = 1; #1000;
end endtask

integer i, pass, planted, failed = 0;
reg done;
reg [15:0] pc, old;
wire [15:0] count = { m[16'h040a], m[16'h0409] };
initial begin
  $readmemh("build/ramtest.txt", code);
  #20000;
  for (pass = 0; pass < 2; pass = pass + 1) begin
    send("S"); #20000;
    for (i = 0; i < 1024; i = i + 1) write(16'h0400 + i, code[i]);
    write(16'h0411, 8'h80); write(16'h0412, 8'hff);     // FIRST = 0xff80
    send("G"); send(8'h00); send(8'h04);
    done = 0; planted = 0;
    while (!done) begin
      @(posedge clk);
      pc = `CPU.pc;
      if (`CPU.state == 2 && pc[15:10] == 1 && m[pc] == 8'h4c && m[pc + 16'd1] == pc[7:0] &&
          m[pc + 16'd2] == pc[15:8]) done = 1;          // JMP *
      if (pass == 1 && planted < 20 && `CPU.mem_write_enable && `CPU.instruction == 8'h92) begin
        old = `CPU.ea[15:0] ^ 16'h1;                      // the next instruction clears ea
        @(posedge clk) @(posedge clk) #1;
        write(old, 8'hee);
        planted = planted + 1;
      end
    end
    $display("pass %0d: %0d errors", pass, count);
    if (count != (pass == 0 ? 0 : 20)) failed = 1;
  end
  if (failed) $display("tb_ramtest: FAILED"); else $display("tb_ramtest: ALL TESTS PASSED");
  $finish;
end
endmodule
