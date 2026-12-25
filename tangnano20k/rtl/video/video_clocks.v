// video_clocks.v - 27 MHz -> 126 MHz serial clock (rPLL) and 25.2 MHz pixel
// clock (CLKDIV /5) for 640x480 at 60 Hz on the GW2AR-18C (Tang Nano 20K).
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see LICENSE),
// with the PLL values of this chip.
//
// rPLL: CLKOUT = 27 * (FBDIV_SEL+1) / (IDIV_SEL+1) = 27 * 14 / 3 = 126 MHz
//       VCO    = CLKOUT * ODIV_SEL = 126 * 8 = 1008 MHz (GW2A C8/I7: 500..1250)
//       ODIV_SEL = 4 gives 504 MHz, which is also legal but near the limit.
`timescale 1ns / 1ps
`default_nettype none

module video_clocks (
    input  wire clk_27,
    output wire clk_ser,     // 126 MHz
    output wire clk_pix,     // 25.2 MHz
    output wire locked
);
    wire gnd = 1'b0;

    rPLL #(
        .FCLKIN          ("27"),
        .DYN_IDIV_SEL    ("false"),
        .IDIV_SEL        (2),
        .DYN_FBDIV_SEL   ("false"),
        .FBDIV_SEL       (13),
        .DYN_ODIV_SEL    ("false"),
        .ODIV_SEL        (8),
        .PSDA_SEL        ("0000"),
        .DYN_DA_EN       ("true"),
        .DUTYDA_SEL      ("1000"),
        .CLKOUT_FT_DIR   (1'b1),
        .CLKOUTP_FT_DIR  (1'b1),
        .CLKOUT_DLY_STEP (0),
        .CLKOUTP_DLY_STEP(0),
        .CLKFB_SEL       ("internal"),
        .CLKOUT_BYPASS   ("false"),
        .CLKOUTP_BYPASS  ("false"),
        .CLKOUTD_BYPASS  ("false"),
        .DYN_SDIV_SEL    (2),
        .CLKOUTD_SRC     ("CLKOUT"),
        .CLKOUTD3_SRC    ("CLKOUT"),
        .DEVICE          ("GW2AR-18C")
    ) u_pll (
        .CLKOUT  (clk_ser),
        .LOCK    (locked),
        .CLKOUTP (),
        .CLKOUTD (),
        .CLKOUTD3(),
        .RESET   (gnd),
        .RESET_P (gnd),
        .CLKIN   (clk_27),
        .CLKFB   (gnd),
        .FBDSEL  ({6{gnd}}),
        .IDSEL   ({6{gnd}}),
        .ODSEL   ({6{gnd}}),
        .PSDA    ({4{gnd}}),
        .DUTYDA  ({4{gnd}}),
        .FDLY    ({4{gnd}})
    );

    CLKDIV #(
        .DIV_MODE("5"),
        .GSREN   ("false")
    ) u_div (
        .CLKOUT (clk_pix),
        .HCLKIN (clk_ser),
        .RESETN (locked),
        .CALIB  (gnd)
    );
endmodule

`default_nettype wire
