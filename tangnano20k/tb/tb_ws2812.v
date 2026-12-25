// rtl/ws2812.v against the WS2812B data sheet, measured in time at CLOCK:
//   bit 0  high 250 to 550 ns, low 700 to 1000 ns
//   bit 1  high 650 to 950 ns, low 300 to 600 ns
//   reset  low for 300 us or more, then 24 bits: green, red, blue, high bit first
// The color is changed in the middle of frames: a frame must keep the color it
// started with.
`timescale 1ns/1ps
module tb_ws2812;
parameter CLOCK = 27000000;
localparam real HALF = 0.5e9 / CLOCK;
reg clk = 0;
always #(HALF) clk = ~clk;
reg [23:0] rgb = 0;
wire out;
ws2812 #(.CLOCK (CLOCK)) dut(.clk(clk), .rgb(rgb), .out(out));

integer errors = 0, frames = 0, bits = 0, n;
reg [23:0] got = 0;
reg [23:0] want [0:5];
reg one = 0;
realtime rose = 0, fell = 0;

task fail(input [255:0] what, input realtime value);
  begin
    errors = errors + 1;
    if (errors < 10) $display("FAIL: %0s (%0.0f) in frame %0d bit %0d", what, value, frames, bits);
  end
endtask

always @(posedge out) begin : rise
  realtime low;
  low = $realtime - fell;
  if (bits == 0) begin
    if (low < 300000) fail("reset too short, ns", low);
    if (low > 400000) fail("reset much too long, ns", low);
  end else if (one) begin
    if (low < 300 || low > 600) fail("low after a 1, ns", low);
  end else if (low < 700 || low > 1000)
    fail("low after a 0, ns", low);
  rose = $realtime;
end

always @(negedge out) if (rose != 0) begin : fall
  realtime high;
  high = $realtime - rose;
  fell = $realtime;
  one = high > 600;
  if (one ? (high < 650 || high > 950) : (high < 250 || high > 550)) fail("high time, ns", high);
  got = { got[22:0], one };
  bits = bits + 1;
  if (bits == 24) begin
    // red, green, blue of the word that came as green, red, blue
    if ({ got[15:8], got[23:16], got[7:0] } !== want[frames])
      fail("wrong color (red, green, blue)", { got[15:8], got[23:16], got[7:0] });
    frames = frames + 1;
    bits = 0;
  end
end

initial begin
  if (out !== 0) fail("the line is not low at power-up", out);
  want[0] = 24'h000000;
  want[1] = 24'h123456;
  want[2] = 24'h8001a5;
  want[3] = 24'hfffe7f;
  want[4] = 24'h000000;
  want[5] = 24'h800000;
  // Each new color comes in the middle of the frame before the one that shows it.
  for (n = 1; n < 6; n = n + 1) begin
    wait (frames == n - 1 && bits == 12);
    rgb = want[n];
  end
  wait (frames == 6);
  if (errors == 0) $display("tb_ws2812: ALL TESTS PASSED"); else $display("tb_ws2812: FAILED (%0d)", errors);
  $finish;
end
initial begin #4000000; $display("tb_ws2812: FAILED (timeout, %0d frames)", frames); $finish; end
endmodule
