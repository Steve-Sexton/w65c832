// Plays the serial bytes of build/sst_in.txt into the single step build and
// writes its answers to build/sst_out.txt (run_board_tb.py compares).
`timescale 1ns/1ps
module tb_sst;
reg clk = 0;
always #18.518 clk = ~clk;
reg rx = 1;
wire tx;
wire [5:0] led_n;
cputest_top dut(.clk(clk), .led_n(led_n), .uart_tx(tx), .uart_rx(rx));
localparam BIT = 1000;
reg [11:0] in [0:65535];
integer out, n = 0, want = 0, i, b, c, t;
reg [7:0] sh;
always @(negedge tx) begin
  #(BIT * 3 / 2);
  for (b = 0; b < 8; b = b + 1) begin sh[b] = tx; #(BIT); end
  $fwrite(out, "%02x\n", sh); n = n + 1;
end
initial begin
  $readmemh("build/sst_in.txt", in);
  out = $fopen("build/sst_out.txt", "w");
  #20000;
  for (i = 0; in[i] != 12'h200; i = i + 1)
    if (in[i][8]) begin
      want = want + in[i][7:0]; t = 0;
      while (n < want && t < 5000) begin #(BIT); t = t + 1; end
      if (n < want) begin $display("tb_sst: FAILED, no answer"); $finish; end
    end else begin
      rx = 0; #(BIT);
      for (c = 0; c < 8; c = c + 1) begin rx = in[i][c]; #(BIT); end
      rx = 1; #(BIT);
    end
  #20000; $fclose(out); $display("tb_sst: %0d bytes", n); $finish;
end
endmodule
