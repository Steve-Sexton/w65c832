// video_clocks.v - 27 MHz -> 324 MHz serial clock (rPLL) and 64.8 MHz pixel
// clock (CLKDIV /5) for 1280x720 at 60 Hz on the GW2AR-18C (Tang Nano 20K).
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see LICENSE),
// with the PLL values of this chip.
//
// rPLL: CLKOUT = 27 * (FBDIV_SEL+1) / (IDIV_SEL+1) = 27 * 12 / 1 = 324 MHz
//       VCO    = CLKOUT * ODIV_SEL = 324 * 2 = 648 MHz (GW2A C8/I7: 500..1250)
//
// Keep IDIV_SEL = 0: then the PLL compares its output with the input 27 million times each
// second. With IDIV_SEL = 1 (13.5 million) and a faster serial clock, a busy CPU disturbed
// the picture on the board. See ../../../docs/hdmi-monitor.md. check_netlist.py checks it.
`timescale 1ns / 1ps
`default_nettype none

module video_clocks #(
    parameter STABLE = 1024  // clocks of clk_27 that LOCK must be 1 before the picture starts
) (
    input  wire clk_27,
    output wire clk_ser,     // 324 MHz
    output wire clk_pix,     // 64.8 MHz
    output wire locked
);
    wire gnd = 1'b0;

    // A short drop of LOCK after the start does not stop the picture.
    wire lock;
    reg [1:0]  lock_sync = 0;
    reg [10:0] stable = 0;
    reg        run = 0;
    always @(posedge clk_27) begin
        lock_sync <= {lock_sync[0], lock};
        stable <= lock_sync[1] ? stable + 11'd1 : 11'd0;
        if (stable == STABLE) run <= 1;
    end
    assign locked = run;

    rPLL #(
        .FCLKIN          ("27"),
        .DYN_IDIV_SEL    ("false"),
        .IDIV_SEL        (0),
        .DYN_FBDIV_SEL   ("false"),
        .FBDIV_SEL       (11),
        .DYN_ODIV_SEL    ("false"),
        .ODIV_SEL        (2),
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
        .LOCK    (lock),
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
