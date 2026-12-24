// 8N1 serial port.
module serial
#(
  parameter BIT_CLKS = 27
)
(
  input clk,
  input rx,
  output reg [7:0] rx_data = 0,
  output reg rx_valid = 0,
  output tx,
  input [7:0] tx_data,
  input tx_start,
  output tx_idle
);

reg [4:0] rx_div = 0;
reg [3:0] rx_bit = 0;
always @(posedge clk) begin
  rx_valid <= 0;
  if (rx_bit == 0) begin
    rx_div <= BIT_CLKS / 2 - 1;
    if (!rx) rx_bit <= 10;
  end else if (rx_div != 0)
    rx_div <= rx_div - 1;
  else begin
    rx_div <= BIT_CLKS - 1;
    rx_bit <= rx_bit - 1;
    if (rx_bit == 10) begin
      if (rx) rx_bit <= 0;              // not a start bit
    end else if (rx_bit == 1)
      rx_valid <= rx;                   // stop bit
    else
      rx_data <= { rx, rx_data[7:1] };
  end
end

reg [4:0] tx_div = 0;
reg [3:0] tx_bit = 0;
reg [8:0] tx_shift = 9'h1ff;
assign tx = tx_shift[0];
assign tx_idle = tx_bit == 0 && !tx_start;
always @(posedge clk) begin
  if (tx_bit == 0) begin
    if (tx_start) begin
      tx_shift <= { tx_data, 1'b0 };
      tx_bit <= 10;
      tx_div <= BIT_CLKS - 1;
    end
  end else if (tx_div != 0)
    tx_div <= tx_div - 1;
  else begin
    tx_div <= BIT_CLKS - 1;
    tx_shift <= { 1'b1, tx_shift[8:1] };
    tx_bit <= tx_bit - 1;
  end
end

endmodule
