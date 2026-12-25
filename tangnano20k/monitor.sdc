# nextpnr does not find the clocks that come from a PLL (clk_ser, clk_pix).
# It gives no result for clk_ser, and it does not check the pins of the serializers (OSER10):
# data, RESET, and PCLK against FCLK. See rtl/video/hdmi_phy.v and tb/tb_hdmi_phy.v.
create_clock -name clk -period 37.037 [get_nets {clk}]
create_clock -name clk_ser -period 3.086 [get_nets {clk_ser}]
create_clock -name clk_pix -period 15.432 [get_nets {clk_pix}]
