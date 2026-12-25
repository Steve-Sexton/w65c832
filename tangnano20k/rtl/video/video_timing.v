// video_timing.v - raster timing generator (default VESA/CEA 640x480 @ 60 Hz).
//
// hcount/vcount are registered counters. hsync/vsync/de/vblank are registered
// too and describe the SAME pixel as (hcount, vcount) - all outputs are
// aligned ("pipeline stage 0" of the video core).
//
// 640x480@60: 800 x 525 total, 25.175 MHz nominal (25.2 MHz used here),
// hsync 96 px after a 16 px front porch, vsync 2 lines after a 10 line
// front porch; both syncs are active LOW (negative polarity).
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see LICENSE).
`timescale 1ns / 1ps
`default_nettype none

module video_timing #(
    parameter H_ACTIVE = 640,
    parameter H_FP     = 16,
    parameter H_SYNC   = 96,
    parameter H_BP     = 48,
    parameter V_ACTIVE = 480,
    parameter V_FP     = 10,
    parameter V_SYNC   = 2,
    parameter V_BP     = 33,
    parameter H_POL    = 0,      // sync level during the pulse: 0 = active low
    parameter V_POL    = 0
) (
    input  wire        clk,
    input  wire        rst,
    output reg  [10:0] hcount,
    output reg  [9:0]  vcount,
    output reg         hsync,
    output reg         vsync,
    output reg         de,
    output reg         vblank,      // 1 while vcount >= V_ACTIVE
    output reg         frame_start  // 1 for the first pixel (0,0) of a frame
);
    localparam H_TOTAL = H_ACTIVE + H_FP + H_SYNC + H_BP;
    localparam V_TOTAL = V_ACTIVE + V_FP + V_SYNC + V_BP;

    // next-state counters
    wire        h_last = (hcount == H_TOTAL - 1);
    wire        v_last = (vcount == V_TOTAL - 1);
    wire [10:0] h_n = h_last ? 11'd0 : hcount + 11'd1;
    wire [9:0]  v_n = h_last ? (v_last ? 10'd0 : vcount + 10'd1) : vcount;

    initial begin
        hcount = H_TOTAL - 1; vcount = V_TOTAL - 1;
        hsync = !H_POL; vsync = !V_POL; de = 0; vblank = 1; frame_start = 0;
    end

    always @(posedge clk) begin
        if (rst) begin
            hcount      <= H_TOTAL - 1;
            vcount      <= V_TOTAL - 1;
            hsync       <= !H_POL;
            vsync       <= !V_POL;
            de          <= 1'b0;
            vblank      <= 1'b1;
            frame_start <= 1'b0;
        end else begin
            hcount      <= h_n;
            vcount      <= v_n;
            de          <= (h_n < H_ACTIVE) && (v_n < V_ACTIVE);
            hsync       <= ((h_n >= H_ACTIVE + H_FP) && (h_n < H_ACTIVE + H_FP + H_SYNC)) ? H_POL[0] : !H_POL[0];
            vsync       <= ((v_n >= V_ACTIVE + V_FP) && (v_n < V_ACTIVE + V_FP + V_SYNC)) ? V_POL[0] : !V_POL[0];
            vblank      <= (v_n >= V_ACTIVE);
            frame_start <= (h_n == 0) && (v_n == 0);
        end
    end
endmodule

`default_nettype wire
