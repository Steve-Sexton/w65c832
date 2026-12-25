// Driver for one WS2812B color LED. It sends the color all the time: 24 bits
// (green, red, blue, high bit first), then a low level of 303 us, which makes
// the LED take the color. Clocks at 27 MHz, and the same times at another CLOCK:
//   bit 0  11 clocks high (0.41 us), 23 clocks low (0.85 us)
//   bit 1  22 clocks high (0.81 us), 12 clocks low (0.44 us)
// The color is taken at the start of a frame only.
module ws2812
#(
  parameter CLOCK = 27000000    // clk in Hz
)
(
  input        clk,
  input [23:0] rgb,     // red 23:16, green 15:8, blue 7:0
  output reg   out = 0
);

localparam KHZ = CLOCK / 1000;
localparam T0_HIGH = 11 * KHZ / 27000, T1_HIGH = 22 * KHZ / 27000;
localparam BIT_CLKS = 34 * KHZ / 27000, GAP_CLKS = 8192 * KHZ / 27000;

reg [$clog2(GAP_CLKS):0] count = 0;
reg [4:0]  bits = 0;
reg        gap = 1;
reg [23:0] shift = 0;

always @(posedge clk) begin
  count <= count + 1;

  if (gap) begin
    out <= 0;
    if (count == GAP_CLKS - 1) begin
      gap   <= 0;
      count <= 0;
      bits  <= 0;
      shift <= { rgb[15:8], rgb[23:16], rgb[7:0] };
    end
  end else begin
    out <= count < (shift[23] ? T1_HIGH : T0_HIGH);
    if (count == BIT_CLKS - 1) begin
      count <= 0;
      shift <= shift << 1;
      bits  <= bits + 1;
      if (bits == 23) gap <= 1;
    end
  end
end

endmodule
