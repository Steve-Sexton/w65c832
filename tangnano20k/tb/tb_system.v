// The system design (rtl/tang20k_system.v) with its serial port on stdin and stdout, so the PC tools
// run on it (class SimLink of sim_link.py, run_system_tb.py). No SD card.
//
// Commands, numbers in decimal:
//   1 n data..   send n bytes
//   2 n          wait until n bytes came in, at most LIMIT clocks for each, and
//                print a line with their number and the bytes (hex)
//   3 n          wait n clocks
//   4            print the number of bytes that wait
//   5 n          pins: bit 0 = S1, bit 1 = S2
//   0            end
`timescale 1ns/1ps
module tb_system;
localparam BIT = 16;        // clocks for each serial bit
parameter LIMIT = 100000;
reg clk = 0;
always #7.4 clk = ~clk;

reg reset = 1, s1 = 0, s2 = 0;
wire rx, tx, led;
wire [5:0] led_n;
tang20k_system #(.ROM_FILE ("rom.txt"), .CLOCK (`RAW_CLK_HZ), .UART_CLKS_PER_BIT (BIT)) dut(
  .clk(clk), .reset(reset), .s1(s1), .s2(s2), .led_n(led_n), .uart_tx(tx), .uart_rx(rx), .sd_dat0(1'b1),
  .program_select(1'b1), .spi_miso_0(1'b1), .spi_miso_1(1'b1), .irq_n(1'b1), .nmi_n(1'b1), .rgb_led(led));

// Cells without a start value are 0 in the FPGA.
initial begin
  dut.w65c832_0.memory_bus_0.peripherals_0.spi_0.div_count = 0;
  dut.w65c832_0.memory_bus_0.peripherals_0.spi_1.div_count = 0;
  dut.w65c832_0.memory_bus_0.peripherals_0.speaker_toggle = 0;
end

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
always @(posedge clk) if (got_valid && !reset) begin buffer[in] <= got; in <= in + 1; end

integer command, n, i, value, clocks, ok;
reg [15:0] last, waiting;
initial begin
  repeat (20) @(negedge clk);
  reset = 0;
  command = 1;
  while (command != 0) begin
    ok = $fscanf(32'h8000_0000, "%d", command);
    if (ok != 1) command = 0;
    if (command != 0 && command != 4) ok = $fscanf(32'h8000_0000, "%d", n);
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
      4: begin waiting = in - out; $write("%0d\n", waiting); $fflush; end
      5: { s2, s1 } = n;
    endcase
  end
  $finish;
end
endmodule
