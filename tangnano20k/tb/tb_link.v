// One of the two test builds for the board with its serial link on stdin and
// stdout, so the PC tools of the board run on it (class SimLink, run_board_tb.py).
//
// Commands, numbers in decimal:
//   1 n data..   send n bytes
//   2 n          wait until n bytes came in, at most LIMIT clocks for each, and
//                print a line with their number and the bytes (hex)
//   3 n          wait n clocks
//   0            end
`timescale 1ns/1ps
module tb_link;
parameter BIT = 4;          // clocks for each serial bit
parameter LIMIT = 100000;
reg clk = 0;
always #18.518 clk = ~clk;

wire rx, tx, rgb_led;
wire [5:0] led_n;
cputest_top dut(.clk(clk), .led_n(led_n), .uart_tx(tx), .uart_rx(rx), .rgb_led(rgb_led));

wire [7:0] got;
wire       got_valid, idle;
reg  [7:0] data = 0;
reg        start = 0;
serial #(.BIT_CLKS (BIT)) serial_pc(
  .clk(clk), .rx(tx), .rx_data(got), .rx_valid(got_valid),
  .tx(rx), .tx_data(data), .tx_start(start), .tx_idle(idle)
);

reg [7:0] buffer [0:65535];
reg [15:0] in = 0, out = 0;
always @(posedge clk) if (got_valid) begin buffer[in] <= got; in <= in + 1; end

integer command, n, i, value, clocks, ok;
reg [15:0] last, waiting;
initial begin
  repeat (20) @(negedge clk);
  command = 1;
  while (command != 0) begin
    ok = $fscanf(32'h8000_0000, "%d", command);
    if (ok != 1) command = 0;
    if (command != 0) ok = $fscanf(32'h8000_0000, "%d", n);
    case (command)
      1:
        for (i = 0; i < n; i = i + 1) begin
          ok = $fscanf(32'h8000_0000, "%d", value);
          data = value; start = 1;
          @(negedge clk) start = 0;
          @(negedge clk);
          while (!idle) @(negedge clk);
        end
      2:
        begin
          clocks = 0; last = in; waiting = in - out;
          while (waiting < n && clocks < LIMIT) begin
            @(negedge clk);
            clocks = in == last ? clocks + 1 : 0;
            last = in;
            waiting = in - out;
          end
          last = waiting < n ? waiting : n;
          $write("%0d", last);
          for (i = 0; i < last; i = i + 1) begin $write(" %02x", buffer[out]); out = out + 1; end
          $write("\n");
          $fflush;
        end
      3: repeat (n) @(negedge clk);
    endcase
  end
  $finish;
end
endmodule
