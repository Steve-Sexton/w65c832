// tb_video_timing.v - self-checking test of video_timing (640x480@60).
// Everything is measured from the hsync/vsync/de outputs alone (clock counts
// between edges), then cross-checked against hcount/vcount/vblank/frame_start.
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see
// ../rtl/video/LICENSE).
`timescale 1ns / 1ps
`default_nettype none

module tb_video_timing;
    reg clk = 0, rst = 1;
    always #19.841 clk = ~clk;       // 25.2 MHz

    wire [10:0] h;
    wire [9:0]  v;
    wire hs, vs, de, vb, fs;
    video_timing dut (.clk(clk), .rst(rst), .hcount(h), .vcount(v), .hsync(hs),
                      .vsync(vs), .de(de), .vblank(vb), .frame_start(fs));

    integer errors = 0;
    task check(input cond, input [8*80-1:0] msg);
        if (!cond) begin errors = errors + 1; $display("FAIL: %0s", msg); end
    endtask

    // edge timestamps in clock cycles
    integer cyc = 0;
    integer hs_fall = -1, hs_rise = -1, de_rise = -1, de_fall = -1;
    integer vs_fall = -1, vs_rise = -1;
    integer hfp_seen = 0;
    integer hs_period_bad = 0, hs_width_bad = 0, hfp_bad = 0, hbp_bad = 0, de_len_bad = 0;
    integer n_hs = 0, n_lines_de = 0, de_count = 0;
    integer frame = 0;
    integer frame_de [0:3];
    integer frame_hs [0:3];
    integer vs_period [0:3];
    integer vs_width [0:3];
    integer vfp [0:3], vbp [0:3];
    integer last_de_fall_frame = -1;
    integer cnt_bad = 0, vb_bad = 0, fs_bad = 0, pol_bad = 0;
    reg hs_q = 1, vs_q = 1, de_q = 0;
    integer k;

    always @(posedge clk) if (!rst) begin
        cyc = cyc + 1;
        // ---- horizontal ----
        if (!hs && hs_q) begin
            if (hs_fall >= 0 && cyc - hs_fall != 800) hs_period_bad = hs_period_bad + 1;
            if (de_fall >= 0 && cyc - de_fall < 800) begin
                hfp_seen = hfp_seen + 1;
                if (cyc - de_fall != 16) hfp_bad = hfp_bad + 1;
            end
            hs_fall = cyc;
            n_hs = n_hs + 1;
        end
        if (hs && !hs_q) begin
            if (cyc - hs_fall != 96) hs_width_bad = hs_width_bad + 1;
            hs_rise = cyc;
        end
        if (de && !de_q) begin
            if (hs_rise >= 0 && cyc - hs_rise != 48) hbp_bad = hbp_bad + 1;
            de_rise = cyc;
            if (de_fall < 0 || cyc - de_fall > 800) begin
                // first active line of a frame: back porch from vsync end
                if (frame < 4 && vs_rise >= 0) vbp[frame] = cyc - vs_rise;
            end
            // counters must say (0, line) at the start of every active line
            if (h != 0) cnt_bad = cnt_bad + 1;
            if (fs != (v == 0)) fs_bad = fs_bad + 1;
        end
        if (!de && de_q) begin
            if (cyc - de_rise != 640) de_len_bad = de_len_bad + 1;
            de_fall = cyc;
            n_lines_de = n_lines_de + 1;
        end
        if (de) de_count = de_count + 1;
        if (de && (h >= 640 || v >= 480)) cnt_bad = cnt_bad + 1;
        if (fs && !(h == 0 && v == 0)) fs_bad = fs_bad + 1;
        if (vb != (v >= 480)) vb_bad = vb_bad + 1;
        // ---- vertical ----
        if (!vs && vs_q) begin
            if (vs_fall >= 0 && frame < 4) begin
                vs_period[frame] = cyc - vs_fall;
                frame_de[frame]  = de_count;
                frame_hs[frame]  = n_hs;
            end
            if (frame < 4 && vs_fall >= 0) vfp[frame] = cyc - de_fall;
            if (vs_fall >= 0) frame = frame + 1;
            de_count = 0;
            n_hs = 0;
            vs_fall = cyc;
            // vsync must start at the start of a line (h = 0)
            if (h != 0) cnt_bad = cnt_bad + 1;
        end
        if (vs && !vs_q) begin
            if (frame < 4) vs_width[frame] = cyc - vs_fall;
            vs_rise = cyc;
        end
        hs_q = hs; vs_q = vs; de_q = de;
    end

    initial begin
        for (k = 0; k < 4; k = k + 1) begin
            frame_de[k] = -1; frame_hs[k] = -1; vs_period[k] = -1;
            vs_width[k] = -1; vfp[k] = -1; vbp[k] = -1;
        end
        // idle levels during reset: syncs de-asserted (high), no DE
        repeat (5) @(posedge clk);
        #1;
        check(hs === 1'b1 && vs === 1'b1 && de === 1'b0, "reset levels: hsync/vsync high, de low");
        rst = 0;
        wait (frame == 4);
        @(posedge clk);

        // frame 0 begins with the first vsync -> measure frames 1..3 fully
        for (k = 1; k < 4; k = k + 1) begin
            $display("frame %0d: vs period %0d clk, vs width %0d clk, DE pixels %0d, hsync pulses %0d, vfp %0d clk, vbp %0d clk",
                     k, vs_period[k], vs_width[k], frame_de[k], frame_hs[k], vfp[k], vbp[k]);
            check(vs_period[k] == 800 * 525, "frame period = 800*525 clocks");
            check(vs_width[k]  == 2 * 800,   "vsync width = 2 lines");
            check(frame_de[k]  == 640 * 480, "DE pixels per frame = 640*480");
            check(frame_hs[k]  == 525,       "hsync pulses per frame = 525");
            // last active pixel -> vsync start: rest of line (160) + 10 lines
            check(vfp[k] == 160 + 10 * 800,  "vertical front porch = 10 lines");
            // vsync end -> first active pixel: 33 lines
            check(vbp[k] == 33 * 800,        "vertical back porch = 33 lines");
        end
        check(hs_period_bad == 0, "hsync period = 800 clocks");
        check(hs_width_bad  == 0, "hsync width = 96 clocks (active low)");
        check(hbp_bad       == 0, "horizontal back porch = 48 clocks");
        check(hfp_bad == 0 && hfp_seen >= 3 * 480, "horizontal front porch = 16 clocks");
        check(de_len_bad    == 0, "DE = 640 clocks per line");
        check(cnt_bad       == 0, "hcount/vcount aligned with DE/vsync");
        check(vb_bad        == 0, "vblank == (vcount >= 480)");
        check(fs_bad        == 0, "frame_start only at (0,0)");
        $display("hsync period/width/front/back-porch errors: %0d/%0d/%0d/%0d (%0d front porches seen), DE length errors %0d",
                 hs_period_bad, hs_width_bad, hfp_bad, hbp_bad, hfp_seen, de_len_bad);
        if (errors == 0) $display("tb_video_timing: ALL TESTS PASSED");
        else             $display("tb_video_timing: FAILED (%0d)", errors);
        $finish;
    end

endmodule

`default_nettype wire
