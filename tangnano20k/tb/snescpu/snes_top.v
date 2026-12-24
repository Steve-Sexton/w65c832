// sst_top.v (tb/singlestep: the core, a DPI memory and a load port) plus one
// port. On posedge set_v the V flag of the core is set, for the XFE rule (see
// snes_main.cpp). The CPU source is not changed.

module snes_top
(
  input raw_clk,
  input load,
  input set_v,
  input [15:0] i_pc, input [15:0] i_s, input [7:0] i_p, input i_e,
  input [15:0] i_a, input [15:0] i_x, input [15:0] i_y,
  input [7:0] i_dbr, input [15:0] i_d, input [7:0] i_pbr,
  output [5:0] o_state, output [7:0] o_ir,
  output [15:0] o_pc, output [15:0] o_s, output [10:0] o_flags,
  output [31:0] o_a, output [31:0] o_x, output [31:0] o_y,
  output [7:0] o_dbr, output [15:0] o_d, output [7:0] o_pbr
);

sst_top t (.*);

always @(posedge set_v)
  t.dut.flags[t.dut.FLAG_V] <= 1'b1;

endmodule
