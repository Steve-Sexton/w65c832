// The complete design dsptest from the 27 MHz pin to the serial pin. It writes the bytes of the serial
// port to the output. run_dsptest_tb.py starts it and judges the lines with ../tools/dsptest_board.py.
`timescale 1ps / 1ps
module tb_dsptest;

integer multipliers = 0, rams = 0;      // the models of dsptest_prims_sim.v count themselves
reg        clk = 0;
wire [5:0] led_n;
wire       uart_tx, rgb_led;

always #18518 clk = !clk;

dsptest_top #(
`ifndef NETLIST
  .PAIRS (`PAIRS), .PLANT (`PLANT), .ALONE (`ALONE), .TICK (`TICK), .START (`START), .BIT_CLKS (4)
`endif
) dut(.clk (clk), .led_n (led_n), .uart_tx (uart_tx), .rgb_led (rgb_led));

localparam BIT = 4 * 37036;
reg [7:0] data;
integer i, lines = 0;
initial begin
  #(BIT);
  forever begin
    @(negedge uart_tx) #(BIT / 2);
    for (i = 0; i < 8; i = i + 1) #(BIT) data[i] = uart_tx;
    #(BIT);
    if (uart_tx !== 1) $display("no stop bit");
    $write("%c", data);
    if (data == 10) lines = lines + 1;
    if (lines == 6) begin
      #(200 * 37036);
      $display("LEDs %b", ~led_n[5:1]);
      $finish;
    end
  end
end
initial #(64'd1000000 * `LIMIT_US) begin
  $display("time limit");
  $finish;
end

endmodule
