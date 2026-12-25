// Stand-ins for the parts of rtl/video that only make the HDMI signal, for the simulation of
// the whole monitor design with Verilator (sim_link.py). fast_main.cpp makes the pixel clock
// and gets each pixel as a color.
module video_clocks(input clk_27, output clk_ser, output clk_pix, output locked);
assign clk_ser = 0;
reg pixel_clock /*verilator public_flat_rw*/ = 0;
assign clk_pix = pixel_clock;
assign locked = 1;
endmodule

module tmds_encoder(input clk, input rst, input de, input [1:0] ctrl, input [7:0] d, output [9:0] q);
assign q = { ctrl[1], de, d };
endmodule

module hdmi_phy(
  input clk_pix, input clk_ser, input rst, input [9:0] tmds0, input [9:0] tmds1, input [9:0] tmds2,
  output tmds_clk_p, output tmds_clk_n, output [2:0] tmds_d_p, output [2:0] tmds_d_n
);
import "DPI-C" function void pixel(input int color);
import "DPI-C" function void frame_end();
reg vsync_last = 1;
always @(posedge clk_pix) begin
  vsync_last <= tmds0[9];
  if (tmds0[8]) pixel({ 8'd0, tmds2[7:0], tmds1[7:0], tmds0[7:0] });
  if (vsync_last && !tmds0[9]) frame_end();
end
assign { tmds_clk_p, tmds_clk_n, tmds_d_p, tmds_d_n } = 0;
endmodule
