// The rules of the memory bus. In the proof of the CPU they are properties
// (FV_CPU). In the proofs of the modules on the bus they are input rules.
//   - Signals change only at a CPU step. Each raw_clk is a step, but not the first
//     one of an access to a part that is not fast (RAM and ROM are fast). While the
//     bus halts, every second raw_clk is a step. While the reset button is down
//     (restart) each raw_clk is a step. The first one ends an access.
//   - An access to a fast part lasts one raw_clk. Each other access lasts two raw_clk,
//     and longer while the bus halts. One raw_clk or more without an access follow.
//   - While the bus halts, all signals hold. Only the reset and halt buttons
//     can end such an access; then no access follows before a bus reset.
//   - A write enable comes only with a bus enable. No access during reset.
module bus_rules #(parameter HALTS = 1)       // 0: the target never halts
(
  input clk, restart, reset, enable, write_enable, halt,
  input fast,                  // the address belongs to a part that took the early address
  input [23:0] address,
  input [7:0] data,
  output step,                 // the next raw_clk edge is a CPU step
  output first,                // first clock of an access
  output init,                 // first clock after power-up
  output stopped               // a button ended an access: no access before a reset
);
reg f_waited = 0;              // the CPU steps in an access when this is 1
reg f_past = 0, f_stop = 0;
reg p_first = 0;              // first clock of an access that is not fast
reg p_restart, p_step, p_halt, p_reset, p_enable, p_write;
reg [23:0] p_address;
reg [7:0]  p_data;
wire same = reset == p_reset && enable == p_enable && write_enable == p_write;
wire same_data = address == p_address && data == p_data;
assign step = !enable || f_waited || fast;
assign init = !f_past;
assign first = enable && !p_enable;
assign stopped = f_stop || (f_past && p_step && p_enable && p_halt && !enable);

always @(posedge clk) begin
  f_waited <= restart || !step; f_past <= 1; p_first <= first && !fast;
  p_restart <= restart; p_step <= step; p_halt <= enable && halt; p_reset <= reset; p_enable <= enable; p_write <= write_enable;
  p_address <= address; p_data <= data;
  f_stop <= stopped && !reset;
end

`ifdef FV_CPU
  `define RULE(name, expr) `PROVE(P_``name, expr)
`else
  `define RULE(name, expr) `ASSUME(A_``name, expr)
`endif
`ALWAYS(clk) begin
  if (f_past) `LINK(L_rules_step, step == (p_restart || !enable || !p_step || fast))
  if (f_past && !HALTS) `LINK(L_rules_no_halt, !p_halt)
  if (enable && step && !fast) `LINK(L_rules_first, !first)
  if (!f_past) `RULE(bus_starts_in_reset, reset && !enable && !write_enable)
  // Not RAM or ROM: the data comes one raw_clk after the address, so an access lasts two raw_clk or more.
  if (p_first) `RULE(bus_access_two_clocks, same && same_data)
  if (f_past && !p_step) `RULE(bus_changes_at_cpu_step, same && same_data)
  if (f_past && p_step && p_halt && enable) `RULE(bus_holds_in_halt, same && same_data)
  if (f_past && p_step && p_enable && !p_halt) `RULE(bus_pause_after_access, !enable)
  if (enable || write_enable) `RULE(bus_write_only_in_access, enable)
  if (f_past && p_step && p_restart) `RULE(bus_idle_after_button, !enable && !write_enable)
  `COVER(bus_button_in_access, restart && enable)
  if (reset) `RULE(bus_quiet_in_reset, !enable && !write_enable)
  if (stopped && !reset) `RULE(bus_reset_after_stop, !enable)
end
endmodule

// The early signals. RAM and ROM take them on the edge that starts an access. The other
// parts see the same access in the registers one raw_clk later.
//   - early_address and early_data are always what address and data will be.
//   - early_write is 1 in the one raw_clk before a write access begins. So RAM writes each
//     byte one time, also when the bus halts or a button ends the access.
module early_rules
(
  input clk, enable, write_enable, early_write,
  input [23:0] address, early_address,
  input [7:0] data, early_data
);
reg f_past = 0;
reg p_enable, p_early_write;
reg [23:0] p_early_address;
reg [7:0]  p_early_data;
always @(posedge clk) begin
  f_past <= 1; p_enable <= enable;
  p_early_write <= early_write; p_early_address <= early_address; p_early_data <= early_data;
end
`ALWAYS(clk) if (f_past) begin
  `RULE(bus_early_address, address == p_early_address)
  `RULE(bus_early_data, data == p_early_data)
  `RULE(bus_early_write, p_early_write == (enable && write_enable && !p_enable))
end
endmodule
