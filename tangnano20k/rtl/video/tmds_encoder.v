// DVI 1.0 TMDS encoder, one channel. A symbol comes 4 clocks after its byte: the work is cut
// into 4 short steps for a fast pixel clock. q[0] is the first bit on the wire.
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see LICENSE), with
// the same symbols, but more steps.
`default_nettype none
module tmds_encoder
(
  input  wire       clk,
  input  wire       rst,
  input  wire       de,
  input  wire [1:0] ctrl,   // { C1, C0 }, sent while de = 0
  input  wire [7:0] d,
  output reg  [9:0] q
);
integer i;

// 1: count the ones.
reg [7:0] d1 = 0;
reg [3:0] ones1 = 0;
reg de1 = 0;
reg [1:0] ctrl1 = 0;
always @(posedge clk) begin
  d1    <= d;
  ones1 <= d[0] + d[1] + d[2] + d[3] + d[4] + d[5] + d[6] + d[7];
  de1   <= de;
  ctrl1 <= ctrl;
end

// 2: the XOR or XNOR chain. Bit i is the parity of d[i:0], turned over for odd i with XNOR.
wire xnor1 = ones1 > 4 || (ones1 == 4 && !d1[0]);
reg [8:0] m2 = 0;
reg de2 = 0;
reg [1:0] ctrl2 = 0;
always @(posedge clk) begin
  for (i = 0; i < 8; i = i + 1) m2[i] <= ^(d1 & (8'hff >> (7 - i))) ^ (xnor1 & i[0]);
  m2[8] <= !xnor1;
  de2   <= de1;
  ctrl2 <= ctrl1;
end

// 3: (ones - zeros) / 2 of the new byte.
reg [8:0] m3 = 0;
reg signed [4:0] diff3 = 0;
reg even3 = 0;
reg de3 = 0;
reg [1:0] ctrl3 = 0;
wire [3:0] ones2 = m2[0] + m2[1] + m2[2] + m2[3] + m2[4] + m2[5] + m2[6] + m2[7];
always @(posedge clk) begin
  m3    <= m2;
  diff3 <= $signed({ 1'b0, ones2 }) - 5'sd4;
  even3 <= ones2 == 4;
  de3   <= de2;
  ctrl3 <= ctrl2;
end

// 4: DC balance.
reg signed [4:0] cnt = 0;
wire free = cnt == 0 || even3;
wire turn = free ? !m3[8] : cnt[4] == diff3[4];
always @(posedge clk)
  if (rst || !de3) begin
    cnt <= 0;
    case (rst ? 2'b00 : ctrl3)
      2'b00:   q <= 10'b1101010100;
      2'b01:   q <= 10'b0010101011;
      2'b10:   q <= 10'b0101010100;
      default: q <= 10'b1010101011;
    endcase
  end else begin
    q <= { turn, m3[8], m3[7:0] ^ { 8 { turn } } };
    if (free)      cnt <= m3[8] ? cnt + diff3 : cnt - diff3;
    else if (turn) cnt <= cnt + $signed({ 4'b0, m3[8] }) - diff3;
    else           cnt <= cnt - $signed({ 4'b0, !m3[8] }) + diff3;
  end
initial q = 10'b1101010100;
endmodule
`default_nettype wire
