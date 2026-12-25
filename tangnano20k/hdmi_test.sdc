# nextpnr does not find the clocks that come from a PLL.
create_clock -name clk_ser -period 2.245 [get_nets {clk_ser}]
create_clock -name clk_pix -period 11.223 [get_nets {clk_pix}]
