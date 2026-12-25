# nextpnr does not find the clock that comes from the PLL: 67.5 MHz (rtl/cpu_clock.v).
# clk is the crystal. Only the PLL uses it.
create_clock -name clk -period 37.037 [get_nets {clk}]
create_clock -name clk_cpu -period 14.815 [get_nets {clk_cpu}]
