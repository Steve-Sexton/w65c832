# nextpnr does not find the clocks that come from a PLL (clk_ser, clk_pix).
create_clock -name clk -period 37.037 [get_nets {clk}]
create_clock -name clk_ser -period 7.937 [get_nets {clk_ser}]
create_clock -name clk_pix -period 39.683 [get_nets {clk_pix}]
