// Self-checking test of cputest_top through its serial link, as the PC uses it:
// load a program, run it, wait for its JMP * loop, stop, read the RAM back.
`timescale 1ns/1ps
module tb_cputest;
reg clk = 0;
always #18.518 clk = ~clk;
reg rx = 1;
wire tx;
wire [5:0] led_n;
wire rgb_led;
cputest_top dut(.clk(clk), .led_n(led_n), .uart_tx(tx), .uart_rx(rx), .rgb_led(rgb_led));

localparam BIT = 1000;
reg [7:0] got [0:63];
integer n = 0, errors = 0, i;
reg [7:0] sh;
always @(negedge tx) begin : receive
  integer b;
  #(BIT * 3 / 2);
  for (b = 0; b < 8; b = b + 1) begin sh[b] = tx; #(BIT); end
  if (tx !== 1) begin $display("FAIL: no stop bit"); errors = errors + 1; end
  got[n] = sh; n = n + 1;
end
task send(input [7:0] d); integer b; begin
  rx = 0; #(BIT);
  for (b = 0; b < 8; b = b + 1) begin rx = d[b]; #(BIT); end
  rx = 1; #(BIT);
end endtask
task expect_n(input integer count); integer t; begin
  t = 0; while (n < count && t < 400) begin #(BIT); t = t + 1; end
  if (n != count) begin $display("FAIL: %0d bytes, expected %0d", n, count); errors = errors + 1; end
end endtask
task check(input integer k, input [7:0] v, input [127:0] what);
  if (got[k] !== v) begin $display("FAIL: %0s = %02x, expected %02x", what, got[k], v); errors = errors + 1; end
endtask
task clear; n = 0; endtask
// The color LED: the color of the last frame on the pin, as red, green, blue.
reg [23:0] lit = 24'hxxxxxx, frame = 0;
integer frame_bits = 0;
realtime rose = 0;
always @(posedge rgb_led) begin
  if ($realtime - rose > 300000) frame_bits = 0;
  rose = $realtime;
end
always @(negedge rgb_led) begin
  frame = { frame[22:0], $realtime - rose > 600 };
  frame_bits = frame_bits + 1;
  if (frame_bits == 24) lit = { frame[15:8], frame[23:16], frame[7:0] };
end
task led(input [23:0] color); begin
  send("L"); send(color[23:16]); send(color[15:8]); send(color[7:0]);
  expect_n(1); check(0, "K", "led"); clear;
  #800000;           // two frames
  if (lit !== color) begin $display("FAIL: LED color %06x, expected %06x", lit, color); errors = errors + 1; end
end endtask
// LDA #$5A / STA $4001 / INC $4001 / JMP *, at the address of the overlay.
reg [87:0] prog = 88'ha95a_8d1040_ee1040_4c0840;
initial begin
  #20000;
  send("?"); expect_n(1); check(0, "V", "id"); clear;
  led(24'h123456);
  repeat (2) begin   // twice: a second start must not spoil the new image
    send("W"); send(8'h00); send(8'h40); send(8'd17); send(8'd0);
    for (i = 10; i >= 0; i = i - 1) send(prog[i*8 +: 8]);
    for (i = 0; i < 6; i = i + 1) send(8'he0 + i[7:0]);
    expect_n(1); check(0, "K", "write"); clear;
    send("G"); send(8'h00); send(8'h40); expect_n(1); check(0, "K", "go"); clear;
    #1200000;        // the core waits 12000 steps after reset
    send("I"); expect_n(10); clear;
    led(24'h8001a5);   // while the program runs
    send("I"); expect_n(10);
    check(0, 1, "run"); check(1, 8'h08, "low"); check(2, 8'h40, "low hi");
    check(3, 8'h0a, "high"); check(4, 8'h40, "high hi"); check(5, 0, "outside"); clear;
    send("S"); expect_n(1); check(0, "K", "stop"); clear;
    send("R"); send(8'h00); send(8'h40); send(8'd17); send(8'd0); expect_n(17);
    for (i = 0; i < 11; i = i + 1) check(i, prog[(10-i)*8 +: 8], "program");
    for (i = 0; i < 5; i = i + 1) check(11 + i, 8'he0 + i[7:0], "tail");
    check(16, 8'h5b, "result"); clear;
  end
  led(24'hfffe7f);     // 'L' did not spoil the write and read address
  send("R"); send(8'h00); send(8'h40); send(8'd1); send(8'd0); expect_n(1); check(0, 8'ha9, "after led"); clear;
  if (errors == 0) $display("tb_cputest: ALL TESTS PASSED"); else $display("tb_cputest: FAILED (%0d)", errors);
  $finish;
end
initial begin #30000000; $display("tb_cputest: FAILED (timeout)"); $finish; end
endmodule
