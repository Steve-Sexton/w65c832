// tb_tmds_encoder.v - self-checking test of tmds_encoder.
//  1. all 256 data values in sequence, then 20000 pseudo-random values, with
//     de=1: every output symbol is compared with a reference model written
//     directly from the DVI 1.0 spec flow chart (integer arithmetic, disparity
//     counted in bits), and decoded back to the input byte;
//  2. running disparity of the transmitted data stream is checked to stay
//     bounded (|ones - zeros| <= 10 bits at every symbol boundary);
//  3. the four control codes for de=0;
//  4. disparity resets during blanking (first data symbol after blanking
//     matches the model started from cnt = 0).
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see
// ../rtl/video/LICENSE).
`timescale 1ns / 1ps
`default_nettype none

module tb_tmds_encoder;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg        de = 0;
    reg  [1:0] ctrl = 0;
    reg  [7:0] d = 0;
    wire [9:0] q;
    tmds_encoder dut (.clk(clk), .rst(rst), .de(de), .ctrl(ctrl), .d(d), .q(q));

    integer errors = 0;

    // ---------------- reference model (DVI 1.0 spec, section 3.3.3) ---------
    integer ref_cnt = 0;           // disparity in bits (N1 - N0)
    function integer ones8(input [7:0] x);
        integer i; begin ones8 = 0; for (i = 0; i < 8; i = i + 1) ones8 = ones8 + x[i]; end
    endfunction

    task ref_encode(input [7:0] D, output [9:0] Q);
        reg [8:0] qm;
        integer i, n1d, n1q, n0q;
        begin
            n1d = ones8(D);
            qm[0] = D[0];
            if (n1d > 4 || (n1d == 4 && D[0] == 0)) begin
                for (i = 1; i < 8; i = i + 1) qm[i] = !(qm[i-1] ^ D[i]);
                qm[8] = 0;
            end else begin
                for (i = 1; i < 8; i = i + 1) qm[i] = qm[i-1] ^ D[i];
                qm[8] = 1;
            end
            n1q = ones8(qm[7:0]);
            n0q = 8 - n1q;
            if (ref_cnt == 0 || n1q == n0q) begin
                Q[9] = !qm[8];
                Q[8] = qm[8];
                Q[7:0] = qm[8] ? qm[7:0] : ~qm[7:0];
                if (qm[8] == 0) ref_cnt = ref_cnt + (n0q - n1q);
                else            ref_cnt = ref_cnt + (n1q - n0q);
            end else if ((ref_cnt > 0 && n1q > n0q) || (ref_cnt < 0 && n0q > n1q)) begin
                Q[9] = 1;
                Q[8] = qm[8];
                Q[7:0] = ~qm[7:0];
                ref_cnt = ref_cnt + 2 * qm[8] + (n0q - n1q);
            end else begin
                Q[9] = 0;
                Q[8] = qm[8];
                Q[7:0] = qm[7:0];
                ref_cnt = ref_cnt - 2 * (!qm[8]) + (n1q - n0q);
            end
        end
    endtask

    // DVI decoder (receiver side)
    function [7:0] decode(input [9:0] s);
        reg [7:0] t; integer i;
        begin
            t = s[9] ? ~s[7:0] : s[7:0];
            decode[0] = t[0];
            for (i = 1; i < 8; i = i + 1)
                decode[i] = s[8] ? (t[i] ^ t[i-1]) : !(t[i] ^ t[i-1]);
        end
    endfunction

    function integer ones10(input [9:0] x);
        integer i; begin ones10 = 0; for (i = 0; i < 10; i = i + 1) ones10 = ones10 + x[i]; end
    endfunction

    // ---------------- stimulus / checking ----------------------------------
    reg [9:0] exp_q;
    reg [7:0] prev_d;
    integer   n_checked = 0, n_mism = 0, n_dec_bad = 0;
    integer   disp = 0, disp_max = 0;
    reg [31:0] lfsr = 32'h1234_5678;
    integer   i;

    // apply one data value; check the symbol for it one clock later
    task send_data(input [7:0] v);
        begin
            de <= 1; d <= v;
            @(posedge clk); #1;            // encoder registers v at this edge
            ref_encode(v, exp_q);
            n_checked = n_checked + 1;
            if (q !== exp_q) begin
                n_mism = n_mism + 1;
                if (n_mism <= 5) $display("  mismatch d=%02h: got %b exp %b", v, q, exp_q);
            end
            if (decode(q) !== v) n_dec_bad = n_dec_bad + 1;
            disp = disp + 2 * ones10(q) - 10;
            if (disp > disp_max) disp_max = disp;
            if (-disp > disp_max) disp_max = -disp;
        end
    endtask

    task send_ctrl(input [1:0] c, input [9:0] code);
        begin
            de <= 0; ctrl <= c;
            @(posedge clk); #1;
            if (q !== code) begin
                errors = errors + 1;
                $display("FAIL: control %b -> %b, expected %b", c, q, code);
            end
        end
    endtask

    initial begin
        repeat (3) @(posedge clk);
        rst <= 0;
        @(posedge clk);
        // a blanking symbol first -> disparity counter is 0, like the model
        send_ctrl(2'b00, 10'b1101010100);
        ref_cnt = 0;
        for (i = 0; i < 256; i = i + 1) send_data(i[7:0]);
        for (i = 0; i < 20000; i = i + 1) begin
            lfsr = {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
            // mix in long runs of the same value (worst case for DC balance)
            send_data((i % 1000) < 200 ? 8'hFF : (i % 1000) < 400 ? 8'h00 :
                      (i % 1000) < 500 ? 8'h10 : lfsr[7:0]);
        end
        $display("data symbols: %0d checked, %0d model mismatches, %0d decode errors, max |disparity| %0d bits",
                 n_checked, n_mism, n_dec_bad, disp_max);
        if (n_mism != 0)    begin errors = errors + 1; $display("FAIL: encoder != reference model"); end
        if (n_dec_bad != 0) begin errors = errors + 1; $display("FAIL: decode(encode(x)) != x"); end
        if (disp_max > 10)  begin errors = errors + 1; $display("FAIL: running disparity not bounded"); end

        // control codes (C1,C0)
        send_ctrl(2'b00, 10'b1101010100);
        send_ctrl(2'b01, 10'b0010101011);
        send_ctrl(2'b10, 10'b0101010100);
        send_ctrl(2'b11, 10'b1010101011);

        // after blanking the encoder restarts from zero disparity
        ref_cnt = 0;
        n_mism = 0;
        for (i = 0; i < 64; i = i + 1) send_data(8'hA0 + i[7:0]);
        if (n_mism != 0) begin errors = errors + 1; $display("FAIL: disparity not reset in blanking"); end

        // reset forces the blanking symbol
        rst <= 1; @(posedge clk); #1;
        if (q !== 10'b1101010100) begin errors = errors + 1; $display("FAIL: reset symbol"); end

        if (errors == 0) $display("tb_tmds_encoder: ALL TESTS PASSED");
        else             $display("tb_tmds_encoder: FAILED (%0d)", errors);
        $finish;
    end
endmodule

`default_nettype wire
