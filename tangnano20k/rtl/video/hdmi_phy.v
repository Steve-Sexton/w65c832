// The HDMI output pins: 4 serializers of the chip (OSER10, 10 bits in each pixel clock) and
// true LVDS outputs. The TMDS clock comes from a serializer too (5 bits 1, then 5 bits 0),
// so all 4 pairs have the same delay. D0 is sent first.
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see LICENSE), with
// TLVDS_OBUF: the HDMI pins of this board, 33 to 40, are true LVDS pairs.
`default_nettype none
module hdmi_phy
(
  input  wire       clk_pix,
  input  wire       clk_ser,      // 5 x clk_pix, two bits in each clock
  input  wire       rst,
  input  wire [9:0] tmds0,        // blue and sync
  input  wire [9:0] tmds1,        // green
  input  wire [9:0] tmds2,        // red
  output wire       tmds_clk_p,
  output wire       tmds_clk_n,
  output wire [2:0] tmds_d_p,
  output wire [2:0] tmds_d_n
);
wire [39:0] symbols = { 10'b0000011111, tmds2, tmds1, tmds0 };
wire [3:0] bits;

// The release of RESET sets the moment when a serializer takes its word from the pixel clock
// into the serial clock: near the release, once in each pixel clock. The word changes at the
// rising edge of clk_pix. So the release comes at the falling edge, far from it. With a release
// at the rising edge, the delays of the wires decided if a lane took the old or the new word.
// The tools do not check these delays.
reg reset_serial = 1;
always @(negedge clk_pix) reset_serial <= rst;

genvar i;
generate for (i = 0; i < 4; i = i + 1) begin : lane
  OSER10 serializer(
    .Q    (bits[i]),
    .D0   (symbols[i * 10 + 0]), .D1 (symbols[i * 10 + 1]), .D2 (symbols[i * 10 + 2]),
    .D3   (symbols[i * 10 + 3]), .D4 (symbols[i * 10 + 4]), .D5 (symbols[i * 10 + 5]),
    .D6   (symbols[i * 10 + 6]), .D7 (symbols[i * 10 + 7]), .D8 (symbols[i * 10 + 8]),
    .D9   (symbols[i * 10 + 9]),
    .PCLK (clk_pix), .FCLK (clk_ser), .RESET (reset_serial)
  );
end endgenerate
TLVDS_OBUF buffer_clk(.I(bits[3]), .O(tmds_clk_p),  .OB(tmds_clk_n));
TLVDS_OBUF buffer_0  (.I(bits[0]), .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
TLVDS_OBUF buffer_1  (.I(bits[1]), .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
TLVDS_OBUF buffer_2  (.I(bits[2]), .O(tmds_d_p[2]), .OB(tmds_d_n[2]));
endmodule
`default_nettype wire
