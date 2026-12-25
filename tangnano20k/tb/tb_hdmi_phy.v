// tb_hdmi_phy.v - serializer path test: hdmi_phy (4 x OSER10 + 4 x TLVDS_OBUF)
// with the behavioural Gowin models in gowin_prims_sim.v.
// A different pseudo-random 10-bit symbol is presented on each lane every
// pixel clock. The TB samples the serial outputs in the middle of every bit
// (both FCLK edges), finds the word alignment and latency once, and then
// requires every deserialised word to equal the symbol sent, for 4000 words
// per lane. It also checks O/OB are complementary, and that the clock lane sends
// 5 bits 1 and 5 bits 0 for each symbol, with bit 0 of the data on its rising edge.
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see
// ../rtl/video/LICENSE).
`timescale 1ns / 1ps
`default_nettype none

module tb_hdmi_phy;
    localparam real TPIX = 11.2233;      // 89.1 MHz
    reg clk_ser = 0, clk_pix = 0, rst = 1;
    // 445.5 MHz serial clock; pixel clock = /5, rising edges aligned
    initial forever #(TPIX / 10.0) clk_ser = ~clk_ser;
    integer sc = 0;
    always @(posedge clk_ser) begin
        sc = (sc == 4) ? 0 : sc + 1;
        if (sc == 0) clk_pix <= 1;
    end
    always @(negedge clk_ser) if (sc == 2) clk_pix <= 0;

    reg  [9:0] s0 = 0, s1 = 0, s2 = 0;
    wire tclk_p, tclk_n;
    wire [2:0] tp, tn;
    hdmi_phy dut (.clk_pix(clk_pix), .clk_ser(clk_ser), .rst(rst),
                  .tmds0(s0), .tmds1(s1), .tmds2(s2),
                  .tmds_clk_p(tclk_p), .tmds_clk_n(tclk_n), .tmds_d_p(tp), .tmds_d_n(tn));

    localparam NW = 4000;
    reg [9:0] sent [0:2][0:NW+20];
    reg       bits [0:3][0:(NW+30)*10];
    integer   nsent = 0, nbits = 0;
    integer   errors = 0, comp_err = 0, clk_err = 0;
    reg [31:0] lfsr = 32'hACE1_2345;

    always @(posedge clk_pix) if (!rst && nsent < NW + 20) begin
        lfsr = {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
        s0 <= lfsr[9:0];
        s1 <= lfsr[19:10];
        s2 <= lfsr[29:20] ^ 10'h155;
        sent[0][nsent] = lfsr[9:0];
        sent[1][nsent] = lfsr[19:10];
        sent[2][nsent] = lfsr[29:20] ^ 10'h155;
        nsent = nsent + 1;
    end

    // sample mid-bit: a quarter serial period after each FCLK edge
    always @(clk_ser) if (!rst) begin
        #(TPIX / 20.0);
        if (nbits < (NW + 30) * 10) begin
            bits[0][nbits] = tp[0];
            bits[1][nbits] = tp[1];
            bits[2][nbits] = tp[2];
            bits[3][nbits] = tclk_p;
            nbits = nbits + 1;
        end
        if (tn !== ~tp || tclk_n !== ~tclk_p) comp_err = comp_err + 1;
    end

    integer lane, off, lat, j, b, ok, best_off, best_lat, good, bad;
    reg [9:0] w;
    initial begin
        repeat (20) @(posedge clk_pix);
        rst <= 0;
        wait (nsent >= NW + 20 && nbits >= (NW + 20) * 10);
        for (lane = 0; lane < 3; lane = lane + 1) begin
            best_off = -1; best_lat = -1;
            // search the bit offset (0..9) and word latency (0..5) that
            // explains the first 50 words, then verify all words with it
            for (off = 0; off < 10; off = off + 1)
                for (lat = 0; lat < 6; lat = lat + 1) begin
                    ok = 1;
                    for (j = 10; j < 60; j = j + 1) begin
                        for (b = 0; b < 10; b = b + 1) w[b] = bits[lane][off + 10 * j + b];
                        if (w !== sent[lane][j - lat]) ok = 0;
                    end
                    if (ok && best_off < 0) begin best_off = off; best_lat = lat; end
                end
            if (best_off < 0) begin
                errors = errors + 1;
                $display("FAIL: lane %0d: no alignment found", lane);
            end else begin
                good = 0; bad = 0;
                for (j = 10; j < NW; j = j + 1) begin
                    for (b = 0; b < 10; b = b + 1) w[b] = bits[lane][best_off + 10 * j + b];
                    if (w === sent[lane][j - best_lat]) good = good + 1; else bad = bad + 1;
                end
                $display("lane %0d: bit offset %0d, latency %0d pixel clocks, %0d words match, %0d mismatch (D0 sent first)",
                         lane, best_off, best_lat, good, bad);
                if (bad != 0) errors = errors + 1;
                for (j = 100; j < NW * 10; j = j + 1)
                    if (bits[3][best_off + j] !== (j % 10 < 5)) clk_err = clk_err + 1;
            end
        end
        if (comp_err != 0) begin errors = errors + 1; $display("FAIL: TLVDS O/OB not complementary"); end
        if (clk_err != 0)  begin errors = errors + 1; $display("FAIL: TMDS clock lane: not 5 bits 1 and 5 bits 0 with the symbols"); end
        if (errors == 0) $display("tb_hdmi_phy: ALL TESTS PASSED");
        else             $display("tb_hdmi_phy: FAILED (%0d)", errors);
        $finish;
    end
endmodule

`default_nettype wire
