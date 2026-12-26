// The CPU obeys the rules of bus_rules.v. The bus is a model that can halt at
// any time and returns any data (formal/fv_memory_bus.v).
wire f_step, f_first, f_stopped;
bus_rules f_rules (.clk(raw_clk), .restart(!button_reset), .reset(mem_bus_reset), .enable(mem_bus_enable),
  .write_enable(mem_write_enable), .halt(mem_bus_halted), .fast(mem_bus_fast), .address(mem_address), .data(mem_write), 
  .step(f_step), .first(f_first), .stopped(f_stopped), .init());
early_rules f_early (.clk(raw_clk), .enable(mem_bus_enable), .write_enable(mem_write_enable), .early_write(early_write), .address(mem_address),
  .early_address(early_address), .data(mem_write), .early_data(early_data_in));
reg f_after_first = 0, f_fast = 0;
always @(posedge raw_clk) begin f_after_first <= f_first; f_fast <= mem_bus_fast; end

// The states that follow a state with an access. They end it.
wire f_second = state == STATE_FETCH_OP_1 || state == STATE_FETCH_INDIRECT_1 || state == STATE_FETCH_INDIRECT_3 ||
  state == STATE_FETCH_ABSOLUTE_1 || state == STATE_FETCH_IMMEDIATE_1 || state == STATE_WRITEBACK_MEM_1 ||
  state == STATE_BRANCH_1 || state == STATE_SET_FLAGS_1 || state == STATE_PUSH_2 || state == STATE_POP_1 ||
  state == STATE_CALC_PEI_1 || state == STATE_RTI_1 || state == STATE_MOVE_BLOCK_1 || state == STATE_MOVE_BLOCK_3 ||
  state == STATE_MOVE_BLOCK_5 || state == STATE_JMP_ABS_1 || state == STATE_JMP_ABS_3 || state == STATE_WDM;
`ALWAYS(raw_clk) begin
  // Each raw_clk is a CPU step. An access that is not fast waits for one raw_clk, not more.
  // bus_fast belongs to the address (P_map_fast), so it does not change in an access.
  if (!mem_bus_enable || f_first || (f_after_first && mem_bus_fast == f_fast)) `PROVE(P_cpu_wait_clock, cpu_enable == (!f_first || mem_bus_fast))
  `LINK(L_cpu_step, f_step == cpu_enable)
  if (mem_bus_enable) `LINK(L_cpu_access, f_second)
  if (mem_write_enable) `LINK(L_cpu_write, mem_bus_enable && (state == STATE_WRITEBACK_MEM_1 || state == STATE_PUSH_2 || state == STATE_MOVE_BLOCK_5))
  if (mem_bus_reset) `LINK(L_cpu_reset, state == STATE_RESET || state == STATE_DELAY_LOOP || state == STATE_HALTED)
  if (f_stopped) `LINK(L_cpu_stopped, state == STATE_RESET || state == STATE_HALTED || mem_bus_reset)
  `COVER(cpu_write, mem_write_enable)
  `COVER(cpu_reads_after_reset, mem_bus_enable && !mem_write_enable)
  `COVER(cpu_fast_access, f_first && mem_bus_fast)
  `COVER(cpu_slow_access, f_first && !mem_bus_fast)
  `COVER(cpu_reset_starts_no_write, !button_reset && (state == STATE_PUSH_1 || state == STATE_WRITEBACK_MEM_0))
  `COVER(cpu_halt_in_write, mem_write_enable && mem_bus_halted)
  `COVER(cpu_stopped_in_halt, f_stopped)
  `COVER(cpu_reset_in_write, mem_write_enable && !button_reset)
  `COVER(cpu_reset_between_steps, !cpu_enable && !button_reset)
end
