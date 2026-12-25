// tmds_encoder.v - DVI 1.0 TMDS 8b/10b encoder (one channel), 1 clock latency.
// q[0] is the first bit on the wire.
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see LICENSE).
`timescale 1ns / 1ps
`default_nettype none

module tmds_encoder (
    input  wire       clk,
    input  wire       rst,
    input  wire       de,
    input  wire [1:0] ctrl,     // {C1, C0}, sent while de = 0
    input  wire [7:0] d,
    output reg  [9:0] q
);
    // Stage 1: transition-minimise (XOR or XNOR chain)
    wire [3:0] n1_d = d[0] + d[1] + d[2] + d[3] + d[4] + d[5] + d[6] + d[7];
    wire use_xnor = (n1_d > 4'd4) || (n1_d == 4'd4 && d[0] == 1'b0);

    wire [8:0] qm;
    assign qm[0] = d[0];
    genvar i;
    generate
        for (i = 1; i < 8; i = i + 1) begin : g_qm
            assign qm[i] = use_xnor ? ~(qm[i-1] ^ d[i]) : (qm[i-1] ^ d[i]);
        end
    endgenerate
    assign qm[8] = ~use_xnor;

    // Stage 2: DC balance. cnt is the running disparity (ones - zeros) / 1,
    // kept as a signed 5-bit value (range -16..+16 is never exceeded).
    wire [3:0] n1_qm = qm[0] + qm[1] + qm[2] + qm[3] + qm[4] + qm[5] + qm[6] + qm[7];
    wire signed [4:0] diff = $signed({1'b0, n1_qm}) - 5'sd4;   // (n1 - n0) / 2
    reg  signed [4:0] cnt;

    initial begin cnt = 0; q = 10'b1101010100; end

    always @(posedge clk) begin
        if (rst) begin
            cnt <= 5'sd0;
            q   <= 10'b1101010100;
        end else if (!de) begin
            cnt <= 5'sd0;
            case (ctrl)
                2'b00: q <= 10'b1101010100;
                2'b01: q <= 10'b0010101011;
                2'b10: q <= 10'b0101010100;
                default: q <= 10'b1010101011;
            endcase
        end else if (cnt == 0 || diff == 0) begin
            q[9]   <= ~qm[8];
            q[8]   <= qm[8];
            q[7:0] <= qm[8] ? qm[7:0] : ~qm[7:0];
            // disparity counted in units of 2 bits: diff = (n1-n0)/2
            cnt    <= qm[8] ? cnt + diff : cnt - diff;
        end else if ((cnt > 0 && diff > 0) || (cnt < 0 && diff < 0)) begin
            q      <= {1'b1, qm[8], ~qm[7:0]};
            cnt    <= cnt + {{4{1'b0}}, qm[8]} - diff;
        end else begin
            q      <= {1'b0, qm[8], qm[7:0]};
            cnt    <= cnt - {{4{1'b0}}, ~qm[8]} + diff;
        end
    end
endmodule

`default_nettype wire
