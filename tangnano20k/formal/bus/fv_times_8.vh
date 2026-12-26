// The function times_8 of multiplier.v: any 32 bits times any 8 bits. fv_multiplier.vh uses
// this result.
//
// The right value here is the school method: for each bit i of y that is 1, add x * 2^i, one
// row after the other. The simulation also compares with the operator * of the simulator.
`ANYSEQ(32, f_x, clk)
`ANYSEQ(8, f_y, clk)
function [39:0] f_rows(input [31:0] x, input [7:0] y, input integer n);
  integer i;
  begin
    f_rows = 0;
    for (i = 0; i < n; i = i + 1) f_rows = f_rows + (y[i] ? { 8'd0, x } << i : 40'd0);
  end
endfunction

`ALWAYS(clk) begin
  // Steps from the sum of one row after the other to the sum in pairs. Without them the solver
  // needs very long.
  `LINK(L_times_4_rows, f_rows(f_x, f_y, 4) == { 4'd0, times_4(f_x, f_y[3:0]) })
  `LINK(L_times_6_rows, f_rows(f_x, f_y, 6) == f_rows(f_x, f_y, 4) + { 2'd0, times_2(f_x, f_y[5:4]), 4'd0 })
  `LINK(L_times_8_rows, f_rows(f_x, f_y, 8) == f_rows(f_x, f_y, 6) + { times_2(f_x, f_y[7:6]), 6'd0 })
  `PROVE(P_times_8, times_8(f_x, f_y) == f_rows(f_x, f_y, 8))
`ifdef FV_SIM
  `PROVE(P_times_8, times_8(f_x, f_y) == { 8'd0, f_x } * f_y)
`endif
  `COVER(times_8_large, times_8(f_x, f_y) >= 40'hfe00000000)
end
