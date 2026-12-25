// The values on the screen: a copy of the registers, what the last instruction changed,
// its last data access, the counters, and the state of the run control and the buttons.
// The painter (monitor_paint.v) takes them through 4 lists. The order
// in the lists is also in tools/layout.py.
//
//   digits   4 bits each: registers, flags, counters
//   changed  1 = the last instruction changed this group of digits
//   unused   1 = the group is above the present size of the register
//   facts    1 = true: the mode, the sizes, the flags, the state, the speed and so on
module monitor_values
(
  input          clk,
  input          reset,
  input  [229:0] dbg,             // see ../src/w65c832.v
  input          irq,
  input          full,            // from monitor_control.v. Full speed: show no changes
  input  [2:0]   speed,
  input          copy,
  input          paint,
  input  [2:0]   status,
  input  [3:0]   reason,
  input  [19:0]  hits,
  input  [7:0]   bp_types,
  input  [95:0]  bp_addresses,
  input  [8:0]   op_state,
  input  [2:0]   sw_state,
  input          s1_down,         // from buttons.v
  input          s2_down,
  input          window_set,      // memory window: 0 = follow D, 1 = window_address
  input  [23:0]  window_address,
  output         fetch,
  output         start,
  output         is_irq,          // with start: it is the entry of an IRQ or NMI
  output         is_nmi,
  output         move,            // the instruction is MVN or MVP
  output [539:0] digits,
  output [27:0]  changed,
  output [27:0]  unused,
  output [61:0]  facts,
  output [23:0]  next_address,    // PBR and PC on the screen
  output [9:0]   next_flags,
  output [15:0]  stack,
  output [23:0]  window,          // start of the memory window
  output [139:0] counters_now,    // not the copy: breaks, NMIs, IRQs, clocks, instructions
  output [2:0]   writes,          // memory writes of the last instruction
  output reg [95:0] write_address = 0
);

wire bus_halted, bus_write, bus_enable, cpu_enable, nmi_pending, irq_masked;
wire [5:0]  state;
wire [7:0]  opcode, bus_read_data, bus_write_data;
wire [23:0] bus_address;
wire [9:0]  flags;                // E16 E8 N V M X D I Z C
wire [7:0]  dbr, pbr;
wire [15:0] pc, dr, sp;
wire [31:0] reg_y, reg_x, reg_a;
assign { bus_halted, bus_write, bus_enable, cpu_enable, nmi_pending, irq_masked,
         state, opcode, bus_read_data, bus_write_data, bus_address,
         flags, dbr, pbr, pc, dr, sp, reg_y, reg_x, reg_a } = dbg;

localparam FETCH = 2, DECODE = 4, ERROR = 62, HALTED = 63;

wire   cpu_step = cpu_enable && !bus_halted && !reset;
wire   request  = nmi_pending || (irq && !irq_masked);
assign fetch    = state == FETCH;
assign start    = cpu_step && fetch;
assign is_nmi   = nmi_pending;
assign is_irq   = request && !nmi_pending;

// With 8 bit X and Y, the core clears their high bytes at the next instruction. For a
// program they are 0 at once.
wire x_8 = flags[4] || flags[9:8] == 3;
wire [169:0] live = { flags, dbr, pbr, pc, dr, sp,
                      x_8 ? { 24'd0, reg_y[7:0] } : reg_y,
                      x_8 ? { 24'd0, reg_x[7:0] } : reg_x, reg_a };

reg        p_full = 0;            // full speed: the screen shows no changes

// The registers when the last instruction started, also at full speed. So the difference
// is always what this one instruction changed.
reg [169:0] at_start = 0;
reg started = 0;                  // an instruction started since the reset
always @(posedge clk)
  if (reset) started <= 0;
  else if (start) begin
    started <= 1;
    at_start <= live;
  end

// now: the values on the screen. old: the values before the last instruction.
reg [169:0] now = 0;
reg [169:0] old = 0;
always @(posedge clk)
  if (copy) begin
    now <= live;
    old <= started ? at_start : live;
  end

wire [9:0]  n_flags, d_flags;
wire [7:0]  n_dbr, n_pbr, d_dbr, d_pbr;
wire [15:0] n_pc, n_dr, n_sp, d_pc, d_dr, d_sp;
wire [31:0] n_y, n_x, n_a, d_y, d_x, d_a;
assign { n_flags, n_dbr, n_pbr, n_pc, n_dr, n_sp, n_y, n_x, n_a } = now;
assign { d_flags, d_dbr, d_pbr, d_pc, d_dr, d_sp, d_y, d_x, d_a } = now ^ old;

// ---- The last data access: not an opcode, an operand, a pointer or a vector ----

reg [23:0] last_address = 0;      // of the last start
// STATE_FETCH_IMMEDIATE_1 also reads operands and vectors, STATE_POP_1, STATE_RTI_1 and
// STATE_MOVE_BLOCK_3 only data.
wire in_instruction = bus_address[23:16] == last_address[23:16] &&
                      bus_address[15:0] - last_address[15:0] < pc - last_address[15:0];
wire data_read = cpu_step && bus_enable && !bus_write &&
                 (state == 37 || state == 44 || state == 49 ||
                  (state == 16 && !in_instruction && opcode != 8'h00 && opcode != 8'h02));
wire data_write = cpu_step && bus_write;

// The bytes of one access can come with the low or the high byte first.
reg [23:0] data_address = 0;      // the lowest one
reg [31:0] data = 0;
reg [2:0]  data_count = 0;
reg        data_is_write = 0, data_new = 0;
wire       data_goes_on = data_new && data_is_write == data_write && data_count != 4;
wire [7:0] data_byte = data_write ? bus_write_data : bus_read_data;
always @(posedge clk)
  if (reset) begin
    data_count <= 0;
    data_new <= 0;
  end else if (start)
    data_new <= 0;
  else if (data_read || data_write) begin
    data_new <= 1;
    data_is_write <= data_write;
    if (data_goes_on && bus_address == data_address + data_count) begin
      data[8 * data_count[1:0] +: 8] <= data_byte;
      data_count <= data_count + 1;
    end else if (data_goes_on && bus_address == data_address - 24'd1) begin
      data <= { data[23:0], data_byte };
      data_address <= bus_address;
      data_count <= data_count + 1;
    end else begin
      data <= data_byte;
      data_address <= bus_address;
      data_count <= 1;
    end
  end

reg [23:0] n_data_address = 0;
reg [31:0] n_data = 0;
reg [2:0]  n_data_count = 0;
reg        n_data_write = 0, n_data_new = 0;
always @(posedge clk)
  if (copy)
    { n_data_address, n_data, n_data_count, n_data_write, n_data_new } <=
      { data_address, data_count == 0 ? 32'd0 : data, data_count, data_is_write, data_new };

assign changed = p_full ? 28'd0 :
  { { 3 { n_data_new } }, d_flags, |d_flags[7:0], |d_dbr, |d_pbr, |d_pc, |d_dr, |d_sp,
    { 3 { |d_y } }, { 3 { |d_x } }, { 3 { |d_a } } };

wire [2:0] size_a, size_x;        // one bit each: 32, 16, 8 bits
wire is_6502  = n_flags[9:8] == 3;
wire is_65816 = n_flags[9:8] == 2;
wire is_65832 = !n_flags[9];
assign size_a = is_6502 || n_flags[5] ? 3'b001 : is_65832 && n_flags[8] ? 3'b100 : 3'b010;
assign size_x = is_6502 || n_flags[4] ? 3'b001 : is_65832 ? 3'b100 : 3'b010;
wire [2:0] unused_a = { !size_a[2], size_a[0], 1'b0 };
wire [2:0] unused_x = { !size_x[2], size_x[0], 1'b0 };
assign unused = { n_data_count < 3, n_data_count < 2, n_data_count < 1, 16'd0, unused_x, unused_x, unused_a };

assign next_address = { n_pbr, n_pc };
assign next_flags   = n_flags;
assign stack  = n_sp + 16'd1;
assign window = window_set ? window_address : { 8'd0, n_dr };

// What the CPU does now. bus_wait: no answer from the SD card for more than 1 ms.
reg [14:0] halted_count = 0;
wire bus_wait = halted_count[14];
always @(posedge clk)
  if (!bus_halted) halted_count <= 0;
  else if (!bus_wait) halted_count <= halted_count + 1;

reg [4:0] activity = 0;           // reset, bus wait, error, stopped (STP), wait (WAI)
always @(posedge clk)
  if (copy)
    activity <= state < FETCH ? 5'b10000 :
                bus_wait ? 5'b01000 :
                state == ERROR ? 5'b00100 :
                state == HALTED ? 5'b00010 :
                state == DECODE && opcode == 8'hcb ? 5'b00001 : 5'd0;

// These can change while the CPU is stopped: one copy for each screen.
reg [2:0]  p_speed = 0, p_status = 0;
reg [3:0]  p_reason = 0;
reg [19:0] p_hits = 0;
reg [4:0]  p_buttons = 0;         // NMI waits, IRQ waits and I = 1, IRQ waits, S2, S1
always @(posedge clk)
  if (paint) begin
    p_full <= full;
    p_speed <= speed;
    p_status <= status;
    p_reason <= reason;
    p_hits <= hits;
    p_buttons <= { nmi_pending, irq && irq_masked, irq, s2_down, s1_down };
  end

wire [5:0]  speeds = 6'd1 << p_speed;
wire [10:0] reasons = 11'd1 << p_reason;      // bit 0: no reason
// Break, step, slow, run.
wire [3:0]  runs = activity != 0 ? 4'd0 : 4'd1 << p_status;
wire [3:0]  bp_off, bp_write;
genvar i;
generate
  for (i = 0; i < 4; i = i + 1) begin : slot
    assign bp_off[i] = bp_types[2 * i +: 2] == 0;
    assign bp_write[i] = bp_types[2 * i +: 2] == 2;
  end
endgenerate
assign facts = { p_buttons, sw_state, op_state[8], bp_write, bp_off, n_data_write && n_data_count != 0,
                 !n_data_write && n_data_count != 0, reasons[10:1], speeds, activity, runs, n_flags[7:0],
                 size_x, size_a, is_65832, is_65816, is_6502, 1'b1 };

// Counters. A block move is one instruction, also when it is cut after each byte: the
// core then starts at the same opcode again. The clocks are those of CPU steps and those
// in which the CPU waits for memory, but not those in which dbg_stop holds it.
reg        last_move = 0;
wire       again = last_move && last_address == { pbr, pc };
wire       decode = cpu_step && state == DECODE;
assign     move = decode && (opcode == 8'h44 || opcode == 8'h54);
always @(posedge clk)
  if (reset)
    last_move <= 0;
  else if (start) begin
    last_address <= { pbr, pc };
    last_move <= 0;
  end else if (move)
    last_move <= 1;

wire [39:0] instructions, clocks;
wire [19:0] irqs, nmis, breaks;
monitor_counter #(.DIGITS (10)) count_instructions(clk, reset, start && !request && !again, instructions);
monitor_counter #(.DIGITS (10)) count_clocks(clk, reset, (cpu_enable || bus_enable) && !reset && state >= FETCH, clocks);
monitor_counter #(.DIGITS (5)) count_irqs(clk, reset, start && is_irq, irqs);
monitor_counter #(.DIGITS (5)) count_nmis(clk, reset, start && is_nmi, nmis);
monitor_counter #(.DIGITS (5)) count_breaks(clk, reset, decode && (opcode == 8'h00 || opcode == 8'h02), breaks);

assign counters_now = { breaks, nmis, irqs, clocks, instructions };
reg [139:0] counters = 0;
always @(posedge clk) if (copy) counters <= counters_now;

assign digits = {
  window[23:16], op_state[7:0], bp_addresses, { 1'b0, n_data_count }, n_data, n_data_address, p_hits, counters,
  { 3'd0, n_flags[9] }, { 3'd0, n_flags[8] },
  { 3'd0, n_flags[7] }, { 3'd0, n_flags[6] }, { 3'd0, n_flags[5] }, { 3'd0, n_flags[4] },
  { 3'd0, n_flags[3] }, { 3'd0, n_flags[2] }, { 3'd0, n_flags[1] }, { 3'd0, n_flags[0] },
  n_flags[7:0], n_dbr, n_pbr, n_pc, n_dr, n_sp, n_y, n_x, n_a
};

// The addresses that the last instruction wrote: 4 bytes at most.
reg [2:0]  write_count = 0, n_writes = 0;
reg [95:0] written = 0;
always @(posedge clk)
  if (start || reset)
    write_count <= 0;
  else if (cpu_step && bus_write && write_count < 4) begin
    write_count <= write_count + 1;
    written <= { written[71:0], bus_address };
  end
always @(posedge clk)
  if (copy) { n_writes, write_address } <= { write_count, written };
assign writes = p_full ? 3'd0 : n_writes;

endmodule

// A decimal counter: 4 bits for each digit.
module monitor_counter
#(
  parameter DIGITS = 10
)
(
  input clk,
  input reset,
  input add,
  output reg [4 * DIGITS - 1:0] value = 0
);

integer n;
reg carry;
always @(posedge clk) begin
  carry = add;
  for (n = 0; n < DIGITS; n = n + 1)
    if (carry) begin
      carry = value[4 * n +: 4] == 9;
      value[4 * n +: 4] <= carry ? 4'd0 : value[4 * n +: 4] + 1;
    end
  if (reset) value <= 0;
end

endmodule
