// A screen on the HDMI pins, for the benches of the HDMI designs: it gets its bit clock
// from the TMDS clock pins, finds the symbols, decodes them, measures the sync of
// 1280 x 720 at 60 Hz, and keeps one full frame.
//   in_frame  a frame started
//   done      it is complete
// The task finish writes it to frame.hex (one RGB value in each line) and prints a line
// for each kind of error.
`timescale 1ns/1ps
module hdmi_screen(
  input clk_p, input clk_n, input [2:0] d_p, input [2:0] d_n,
  output reg in_frame = 0, output reg done = 0
);

localparam H_ACTIVE = 1280, H_FP = 48, H_SYNC = 32, H_BP = 80;       // dots
localparam V_ACTIVE = 720,  V_FP = 3,  V_SYNC = 5,  V_BP = 13;       // lines
localparam H_BLANK = H_FP + H_SYNC + H_BP, H_TOTAL = H_ACTIVE + H_BLANK;
localparam V_TOTAL = V_ACTIVE + V_FP + V_SYNC + V_BP;

// One counter for each kind of error.
integer bad_pair = 0, bad_blank = 0, bad_de = 0, bad_hsync = 0, bad_vsync = 0;
integer bad_line = 0, bad_frame = 0, bad_clock = 0;

realtime rose = 0, period = 0;
reg locked = 0;
always @(posedge clk_p) begin
  if (locked && (period < 15.36 || period > 15.51)) bad_clock = bad_clock + 1;
  period = $realtime - rose;
  rose = $realtime;
end

localparam C00 = 10'b1101010100, C01 = 10'b0010101011, C10 = 10'b0101010100, C11 = 10'b1010101011;
function is_control(input [9:0] w);
  is_control = w == C00 || w == C01 || w == C10 || w == C11;
endfunction
function [7:0] decode(input [9:0] w);
  reg [7:0] t;
  begin
    t = w[9] ? ~w[7:0] : w[7:0];
    decode = w[8] ? t ^ { t[6:0], 1'b0 } : { ~(t[7:1] ^ t[6:0]), t[0] };
  end
endfunction

// Sample each bit in its middle. 100 control symbols in a row at the same place are
// the symbol edge.
reg [9:0] w0 = 0, w1 = 0, w2 = 0;
integer bits = 0, phase = 0, good = 0, i;
always @(posedge clk_p) if (period > 10 && period < 25) begin     // not the first edge
  #(period / 20.0);
  for (i = 0; i < 10; i = i + 1) begin
    if (i != 0) #(period / 10.0);
    if (d_n !== ~d_p || clk_n !== ~clk_p) bad_pair = bad_pair + 1;
    w0 = { d_p[0], w0[9:1] };
    w1 = { d_p[1], w1[9:1] };
    w2 = { d_p[2], w2[9:1] };
    bits = bits == 9 ? 0 : bits + 1;
    if (bits == phase) begin
      if (locked) symbol;
      else if (w1 == C00) begin
        good = good + 1;
        locked = good == 100;
      end else begin
        good = 0;
        phase = phase == 9 ? 0 : phase + 1;
      end
    end
  end
end

// Times in symbols (pixels). The first frame is not complete, so only its sync
// starts the measurement: in_frame.
integer now = 0, hs_on = 0, hs_off = 0, vs_fell = 0, de_rose = 0, de_fell = 0;
integer lines = 0, h_syncs = 0;
reg hs = 0, vs = 1, de = 0, hs_last = 0, vs_last = 1, de_last = 0;    // hs: 1 = pulse. vs: 0 = pulse
reg [23:0] frame [0:H_ACTIVE * V_ACTIVE - 1];

task symbol;
  begin
    now = now + 1;
    de = !is_control(w0);
    if (de == is_control(w1) || de == is_control(w2)) bad_de = bad_de + 1;
    if (!de) begin
      { vs, hs } = w0 == C00 ? 2'b00 : w0 == C01 ? 2'b01 : w0 == C10 ? 2'b10 : 2'b11;
      if (w1 != C00 || w2 != C00) bad_blank = bad_blank + 1;
    end
    // The frame starts with the vertical sync, which comes with a horizontal line start.
    if (!vs && vs_last) begin
      if (in_frame) begin
        if (now - vs_fell != H_TOTAL * V_TOTAL || lines != V_ACTIVE || h_syncs != V_TOTAL) bad_frame = bad_frame + 1;
        if (now - de_fell != H_BLANK + V_FP * H_TOTAL) bad_vsync = bad_vsync + 1;
        done = 1;
      end
      in_frame = 1;
      lines = 0;
      h_syncs = 0;
      vs_fell = now;
    end
    if (in_frame) begin
      if (vs && !vs_last && now - vs_fell != V_SYNC * H_TOTAL) bad_vsync = bad_vsync + 1;
      if (hs && !hs_last) begin
        if (h_syncs > 0 && now - hs_on != H_TOTAL) bad_hsync = bad_hsync + 1;
        if (lines > 0 && now - de_fell < H_BLANK && now - de_fell != H_FP) bad_hsync = bad_hsync + 1;
        h_syncs = h_syncs + 1;
        hs_on = now;
      end
      if (!hs && hs_last) begin
        if (h_syncs > 0 && now - hs_on != H_SYNC) bad_hsync = bad_hsync + 1;
        hs_off = now;
      end
      if (de && !de_last) begin
        if (now - hs_off != H_BP) bad_hsync = bad_hsync + 1;
        if (lines == 0 && now - vs_fell != (V_SYNC + V_BP) * H_TOTAL) bad_vsync = bad_vsync + 1;
        de_rose = now;
      end
      if (de && lines < V_ACTIVE && now - de_rose < H_ACTIVE && !done)
        frame[lines * H_ACTIVE + now - de_rose] = { decode(w2), decode(w1), decode(w0) };
      if (!de && de_last) begin
        if (now - de_rose != H_ACTIVE) bad_line = bad_line + 1;
        lines = lines + 1;
        de_fell = now;
      end
    end
    hs_last = hs;
    vs_last = vs;
    de_last = de;
  end
endtask

task check(input [255:0] what, input integer count);
  if (count != 0) $display("FAIL: %0s (%0d)", what, count);
endtask

task finish(output integer errors);
  begin
    $writememh("frame.hex", frame);
    check("pairs", bad_pair);
    check("blank", bad_blank);
    check("de", bad_de);
    check("hsync", bad_hsync);
    check("vsync", bad_vsync);
    check("line", bad_line);
    check("frame", bad_frame);
    check("clock", bad_clock);
    errors = bad_pair + bad_blank + bad_de + bad_hsync + bad_vsync + bad_line + bad_frame + bad_clock;
  end
endtask
endmodule
