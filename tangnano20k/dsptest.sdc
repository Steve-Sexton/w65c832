# nextpnr does not find the clock that comes from the PLL (rtl/cpu_clock.v). The same placement is
# used for 27, 40.5, 54 and 67.5 MHz, so the check is for the fastest one.
# clk is the crystal: the PLL, the serial port and the LEDs use it.
create_clock -name clk -period 37.037 [get_nets {clk}]
create_clock -name clk_test -period 14.815 [get_nets {clk_test}]
