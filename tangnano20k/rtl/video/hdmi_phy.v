// hdmi_phy.v - Gowin GW2A TMDS output: 3 x OSER10 (10:1 DDR serializers)
// feeding true LVDS output buffers, plus the pixel clock as TMDS clock.
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see LICENSE),
// with TLVDS_OBUF: the HDMI pins of this board, 33 to 40, are true LVDS pairs.
//
// Same structure as the DVI example of apicula for this board:
// D0 is sent first, PCLK = pixel clock, FCLK = 5 x pixel clock.
`timescale 1ns / 1ps
`default_nettype none

module hdmi_phy (
    input  wire       clk_pix,      // pixel clock (from CLKDIV /5)
    input  wire       clk_ser,      // 5 x pixel clock (from rPLL)
    input  wire       rst,          // pixel-domain reset
    input  wire [9:0] tmds0,        // blue  + hsync/vsync
    input  wire [9:0] tmds1,        // green
    input  wire [9:0] tmds2,        // red
    output wire       tmds_clk_p,
    output wire       tmds_clk_n,
    output wire [2:0] tmds_d_p,
    output wire [2:0] tmds_d_n
);
    wire [2:0]  ser;
    wire [29:0] sym = {tmds2, tmds1, tmds0};

    genvar i;
    generate
        for (i = 0; i < 3; i = i + 1) begin : g_ser
            OSER10 u_oser (
                .Q    (ser[i]),
                .D0   (sym[i*10+0]), .D1(sym[i*10+1]), .D2(sym[i*10+2]),
                .D3   (sym[i*10+3]), .D4(sym[i*10+4]), .D5(sym[i*10+5]),
                .D6   (sym[i*10+6]), .D7(sym[i*10+7]), .D8(sym[i*10+8]),
                .D9   (sym[i*10+9]),
                .PCLK (clk_pix),
                .FCLK (clk_ser),
                .RESET(rst)
            );
        end
    endgenerate

    TLVDS_OBUF u_obuf_clk (.I(clk_pix), .O(tmds_clk_p), .OB(tmds_clk_n));
    TLVDS_OBUF u_obuf_d0  (.I(ser[0]),  .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
    TLVDS_OBUF u_obuf_d1  (.I(ser[1]),  .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
    TLVDS_OBUF u_obuf_d2  (.I(ser[2]),  .O(tmds_d_p[2]), .OB(tmds_d_n[2]));
endmodule

`default_nettype wire
