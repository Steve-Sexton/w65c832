// Runs the iotest build (build/iotest.txt) and writes what it prints on the
// serial port to iotest_out.txt. run_board_tb.py checks it.
`timescale 1ns/1ps
// The buffer of a pin, with a delay: 6 ns out and 4 ns in.
module IOBUF(output O, inout IO, input I, input OEN);
assign #6 IO = OEN ? 1'bz : I;
assign #4 O = IO;
endmodule

module tb_iotest;
localparam CPB = 16;
parameter ROM = "build/iotest.txt";
reg clk = 0;
always #18.5185 clk = ~clk;
wire clk_cpu = dut.clk_cpu;
wire tx;
wire [5:0] led_n;
iotest_top #(.ROM_FILE (ROM), .UART_CLKS_PER_BIT (CPB)) dut(.clk(clk), .led_n(led_n), .uart_tx(tx), .uart_rx(1'b1), .s1(1'b0), .s2(1'b0));
integer out, b;
reg [7:0] sh = 0, last = 0;
reg leds = 0;
initial begin
  out = $fopen("iotest_out.txt", "wb");
  // cells without a start value are 0 in the FPGA
  dut.system.w65c832_0.memory_bus_0.peripherals_0.spi_0.div_count = 0;
  dut.system.w65c832_0.memory_bus_0.peripherals_0.spi_1.div_count = 0;
  dut.system.w65c832_0.memory_bus_0.peripherals_0.speaker_toggle = 0;
end
always @(negedge clk_cpu) if (dut.system.w65c832_0.state == 1 && dut.system.w65c832_0.delay_loop > 4) dut.system.w65c832_0.delay_loop = 2;
always @(negedge tx) if ($time > 1000) begin
  repeat (CPB * 3 / 2) @(posedge clk_cpu);
  for (b = 0; b < 8; b = b + 1) begin sh[b] = tx; repeat (CPB) @(posedge clk_cpu); end
  $fwrite(out, "%c", sh);
  if (last == "l" && sh == "e") leds = 1;            // the last line
  if (leds && sh == 10) begin repeat (CPB * 24) @(posedge clk_cpu); $fclose(out); $finish; end
  last = sh;
end
initial begin #400_000_000; $display("tb_iotest: TIMEOUT"); $fclose(out); $finish; end
endmodule
