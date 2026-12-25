// gowin_prims_sim.v - simulation models of the Gowin parts that hdmi_phy.v and
// video_clocks.v use. cells_sim.v of yosys has only empty models of OSER10,
// rPLL and CLKDIV.
//   OSER10  sends 10 bits, D0 first, one bit at each edge of FCLK. PCLK = FCLK / 5. The
//           release of RESET sets the time of the transfer between the clocks, as in the chip.
//   rPLL    CLKOUT = CLKIN * (FBDIV_SEL+1) / (IDIV_SEL+1). LOCK after 32 input
//           clocks. The model does not check the VCO limits of the chip.
//   CLKDIV  HCLKIN / DIV_MODE ("2", "4", "5"), low while RESETN = 0.
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see
// ../rtl/video/LICENSE).
`timescale 1ns / 1ps

module TLVDS_OBUF (input I, output O, output OB);
    assign O  = I;
    assign OB = ~I;
endmodule

// The word goes into a first register at PCLK, and from there into the shift register once in
// 5 clocks of FCLK. The release of RESET says in which one: the first FCLK edge that sees
// RESET = 0 starts a counter, and the transfer comes 4 edges later, then each 5 edges.
// If the first register changes at the time of the transfer, the bits are not known: x.
module OSER10 (D9, D8, D7, D6, D5, D4, D3, D2, D1, D0, FCLK, PCLK, RESET, Q);
    input D9, D8, D7, D6, D5, D4, D3, D2, D1, D0, FCLK, PCLK, RESET;
    output reg Q;
    parameter GSREN = "false";
    parameter LSREN = "true";

    real      reset_delay = 0;    // ns. A bench can set the delay of the wire to RESET
    reg       reset = 1'b1;
    always @(RESET) reset <= #(reset_delay) RESET;

    reg [9:0] hold = 10'd0;       // the first register
    reg [9:0] cur  = 10'd0;       // the shift register
    reg       running = 1'b0;
    integer   count = 0;
    realtime  changed = -100, transfer = -100;
    reg       stop = 0;           // a bench can stop the output to save time
    initial Q = 1'b0;

    always @(posedge PCLK or posedge reset)
        if (reset) hold <= 10'd0;
        else begin
            hold <= {D9, D8, D7, D6, D5, D4, D3, D2, D1, D0};
            changed = $realtime;
            if (changed - transfer < 0.1) cur = 10'bx;
        end

    always @(posedge FCLK or posedge reset)
        if (reset) begin
            running = 1'b0;
            count   = 0;
            cur     = 10'd0;
        end else begin
            if (running && count == 3) begin
                transfer = $realtime;
                cur      = transfer - changed < 0.4 ? 10'bx : hold;
            end else
                cur = cur >> 2;
            if (running) count = (count == 4) ? 0 : count + 1;
            running = 1'b1;
        end

    // One bit after each edge of FCLK.
    always @(FCLK) if (!stop) begin
        #0.15;
        Q = FCLK ? cur[0] : cur[1];
    end
endmodule

module rPLL (CLKOUT, CLKOUTP, CLKOUTD, CLKOUTD3, LOCK, CLKIN, CLKFB, FBDSEL, IDSEL, ODSEL, DUTYDA, PSDA, FDLY, RESET, RESET_P);
    input CLKIN, CLKFB, RESET, RESET_P;
    input [5:0] FBDSEL, IDSEL, ODSEL;
    input [3:0] PSDA, FDLY, DUTYDA;
    output reg CLKOUT = 1'b0;
    output reg LOCK = 1'b0;
    output CLKOUTP, CLKOUTD, CLKOUTD3;
    parameter FCLKIN = "100.0";
    parameter DYN_IDIV_SEL = "false";
    parameter IDIV_SEL = 0;
    parameter DYN_FBDIV_SEL = "false";
    parameter FBDIV_SEL = 0;
    parameter DYN_ODIV_SEL = "false";
    parameter ODIV_SEL = 8;
    parameter PSDA_SEL = "0000";
    parameter DYN_DA_EN = "false";
    parameter DUTYDA_SEL = "1000";
    parameter CLKOUT_FT_DIR = 1'b1;
    parameter CLKOUTP_FT_DIR = 1'b1;
    parameter CLKOUT_DLY_STEP = 0;
    parameter CLKOUTP_DLY_STEP = 0;
    parameter CLKFB_SEL = "internal";
    parameter CLKOUT_BYPASS = "false";
    parameter CLKOUTP_BYPASS = "false";
    parameter CLKOUTD_BYPASS = "false";
    parameter DYN_SDIV_SEL = 2;
    parameter CLKOUTD_SRC = "CLKOUT";
    parameter CLKOUTD3_SRC = "CLKOUT";
    parameter DEVICE = "GW1N-1";

    assign CLKOUTP = CLKOUT;
    assign CLKOUTD = 1'b0;
    assign CLKOUTD3 = 1'b0;

    realtime t_last = 0, t_in = 0, half_out = 0;
    integer  n_in = 0;
    always @(posedge CLKIN) begin
        if (t_last > 0) t_in = $realtime - t_last;
        t_last = $realtime;
        n_in = n_in + 1;
        if (n_in == 4) half_out = t_in * (IDIV_SEL + 1) / (FBDIV_SEL + 1) / 2.0;
        if (n_in == 32) LOCK <= 1'b1;
    end
    initial begin
        wait (half_out > 0);
        forever #(half_out) CLKOUT = ~CLKOUT;
    end
endmodule

module CLKDIV (HCLKIN, RESETN, CALIB, CLKOUT);
    input HCLKIN, RESETN, CALIB;
    output reg CLKOUT = 1'b0;
    parameter DIV_MODE = "2";
    parameter GSREN = "false";
    localparam integer EDGES = (DIV_MODE == "5") ? 10 : (DIV_MODE == "4") ? 8 : 4;
    integer cnt = 0;
    // count both edges of HCLKIN; CLKOUT is high for the first half
    always @(HCLKIN) begin
        if (!RESETN) begin
            cnt    = 0;
            CLKOUT = 1'b0;
        end else if (HCLKIN || cnt != 0) begin
            CLKOUT = (cnt < EDGES / 2);
            cnt    = (cnt == EDGES - 1) ? 0 : cnt + 1;
        end
    end
endmodule
