// The raster: 1440 x 900 at 60 Hz with a short blank (VESA CVT, reduced blanking). All
// outputs come from flip-flops and tell of the same dot.
//
// 1600 x 926 dots in total. hsync: 32 dots, 48 dots after the picture, active high. vsync:
// 6 lines, 3 lines after the picture, active low. With 89.1 MHz: 60.1 pictures each second.
//
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see LICENSE), with
// other values, and less logic between the flip-flops.
`default_nettype none
module video_timing
#(
  parameter H_ACTIVE = 1440, H_FP = 48, H_SYNC = 32, H_BP = 80,
  parameter V_ACTIVE = 900,  V_FP = 3,  V_SYNC = 6,  V_BP = 17,
  parameter H_POL = 1, V_POL = 0                // level of the sync pulse
)
(
  input  wire        clk,
  input  wire        rst,
  output reg  [10:0] hcount,
  output reg  [10:0] vcount,
  output reg         hsync,
  output reg         vsync,
  output reg         de,
  output reg         vblank                     // 1 while vcount >= V_ACTIVE
);
localparam H_TOTAL = H_ACTIVE + H_FP + H_SYNC + H_BP;
localparam V_TOTAL = V_ACTIVE + V_FP + V_SYNC + V_BP;

initial begin
  hcount = H_TOTAL - 1; vcount = V_TOTAL - 1;
  hsync = !H_POL; vsync = !V_POL; de = 0; vblank = 1;
end

// The outputs change at fixed counts, so each needs only one compare with a constant.
wire h_last = hcount == H_TOTAL - 1;
always @(posedge clk)
  if (rst) begin
    hcount <= H_TOTAL - 1;
    vcount <= V_TOTAL - 1;
    hsync  <= !H_POL;
    vsync  <= !V_POL;
    de     <= 0;
    vblank <= 1;
  end else begin
    hcount <= h_last ? 11'd0 : hcount + 11'd1;
    if (hcount == H_ACTIVE + H_FP - 1)          hsync <= H_POL;
    if (hcount == H_ACTIVE + H_FP + H_SYNC - 1) hsync <= !H_POL;
    if (hcount == H_ACTIVE - 1)                 de    <= 0;
    if (h_last) begin
      if (vcount == V_TOTAL - 1) begin
        vcount <= 0;
        vblank <= 0;
        de     <= 1;
      end else begin
        vcount <= vcount + 11'd1;
        if (vcount == V_ACTIVE - 1) vblank <= 1;
        else if (!vblank)           de     <= 1;
      end
      if (vcount == V_ACTIVE + V_FP - 1)          vsync <= V_POL;
      if (vcount == V_ACTIVE + V_FP + V_SYNC - 1) vsync <= !V_POL;
    end
  end
endmodule
`default_nettype wire
