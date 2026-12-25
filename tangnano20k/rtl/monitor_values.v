// The values on the screen: a copy of the registers, what the last instruction changed,
// and the counters. The painter (monitor_paint.v) takes them through 4 lists. The order
// in the lists is also in tools/layout.py.
//
//   digits   4 bits each: registers, flags, counters
//   changed  1 = the last instruction changed this group of digits
//   unused   1 = the group is above the present size of the register
//   facts    1 = true: the mode, the sizes, the flags, the state, the speed
module monitor_values
(
  input          clk,
  input          reset,
  input  [229:0] dbg,             // see ../src/w65c832.v
  input          irq,
  input          full,            // full speed: show no changes
  input  [2:0]   speed,
  input          copy,            // from monitor_run.v
  input          step,
  input          first,
  output         fetch,
  output         start,
  output [347:0] digits,
  output [24:0]  changed,
  output [24:0]  unused,
  output [30:0]  facts,
  output [15:0]  stack,
  output [15:0]  window,          // start of the memory window
  output reg [2:0]  writes = 0,   // memory writes of the last instruction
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

// With 8 bit X and Y, the core clears their high bytes at the next instruction. For a
// program they are 0 at once.
wire x_8 = flags[4] || flags[9:8] == 3;
wire [169:0] live = { flags, dbr, pbr, pc, dr, sp,
                      x_8 ? { 24'd0, reg_y[7:0] } : reg_y,
                      x_8 ? { 24'd0, reg_x[7:0] } : reg_x, reg_a };

// now: the values on the screen. old: the values before the last instruction.
reg [169:0] now = 0;
reg [169:0] old = 0;
reg partial = 0;                  // now is from inside an instruction
always @(posedge clk)
  if (copy) begin
    now <= live;
    if (first) old <= live;
    else if (!partial) old <= now;
    partial <= !step && !first;
  end

wire [9:0]  n_flags, d_flags;
wire [7:0]  n_dbr, n_pbr, d_dbr, d_pbr;
wire [15:0] n_pc, n_dr, n_sp, d_pc, d_dr, d_sp;
wire [31:0] n_y, n_x, n_a, d_y, d_x, d_a;
assign { n_flags, n_dbr, n_pbr, n_pc, n_dr, n_sp, n_y, n_x, n_a } = now;
assign { d_flags, d_dbr, d_pbr, d_pc, d_dr, d_sp, d_y, d_x, d_a } = now ^ old;

assign changed = full ? 25'd0 :
  { d_flags, |d_flags[7:0], |d_dbr, |d_pbr, |d_pc, |d_dr, |d_sp,
    { 3 { |d_y } }, { 3 { |d_x } }, { 3 { |d_a } } };

wire [2:0] size_a, size_x;        // one bit each: 32, 16, 8 bits
wire is_6502  = n_flags[9:8] == 3;
wire is_65816 = n_flags[9:8] == 2;
wire is_65832 = !n_flags[9];
assign size_a = is_6502 || n_flags[5] ? 3'b001 : is_65832 && n_flags[8] ? 3'b100 : 3'b010;
assign size_x = is_6502 || n_flags[4] ? 3'b001 : is_65832 ? 3'b100 : 3'b010;
wire [2:0] unused_a = { !size_a[2], size_a[0], 1'b0 };
wire [2:0] unused_x = { !size_x[2], size_x[0], 1'b0 };
assign unused = { 16'd0, unused_x, unused_x, unused_a };

assign stack  = n_sp + 16'd1;
assign window = n_dr;

// What the CPU does now. bus_wait: no answer from the SD card for more than 1 ms.
reg [14:0] halted_count = 0;
wire bus_wait = halted_count[14];
always @(posedge clk)
  if (!bus_halted) halted_count <= 0;
  else if (!bus_wait) halted_count <= halted_count + 1;

reg [6:0] activity = 0;           // reset, bus wait, error, stopped, wait, slow, run
always @(posedge clk)
  if (copy)
    activity <= state < FETCH ? 7'b1000000 :
                bus_wait ? 7'b0100000 :
                state == ERROR ? 7'b0010000 :
                state == HALTED ? 7'b0001000 :
                state == DECODE && opcode == 8'hcb ? 7'b0000100 :
                full ? 7'b0000001 : 7'b0000010;

wire [5:0] speeds = 6'd1 << speed;
assign facts = { speeds, activity, n_flags[7:0], size_x, size_a, is_65832, is_65816, is_6502, 1'b1 };

// Counters. A block move is one instruction, also when it is cut after each byte: the
// core then starts at the same opcode again. A CPU step takes 2 clocks.
reg [23:0] last_address = 0;
reg        last_move = 0;
wire       again = last_move && last_address == { pbr, pc };
wire       decode = cpu_step && state == DECODE;
always @(posedge clk)
  if (reset)
    last_move <= 0;
  else if (start) begin
    last_address <= { pbr, pc };
    last_move <= 0;
  end else if (decode && (opcode == 8'h44 || opcode == 8'h54))
    last_move <= 1;

wire [39:0] instructions, clocks;
wire [19:0] irqs, nmis, breaks;
monitor_counter #(.DIGITS (10)) count_instructions(clk, reset, start && !request && !again, instructions);
monitor_counter #(.DIGITS (10), .ADD (2)) count_clocks(clk, reset, cpu_enable && !reset && state >= FETCH, clocks);
monitor_counter #(.DIGITS (5)) count_irqs(clk, reset, start && request && !nmi_pending, irqs);
monitor_counter #(.DIGITS (5)) count_nmis(clk, reset, start && nmi_pending, nmis);
monitor_counter #(.DIGITS (5)) count_breaks(clk, reset, decode && (opcode == 8'h00 || opcode == 8'h02), breaks);

reg [139:0] counters = 0;
always @(posedge clk) if (copy) counters <= { breaks, nmis, irqs, clocks, instructions };

assign digits = {
  counters,
  { 3'd0, n_flags[9] }, { 3'd0, n_flags[8] },
  { 3'd0, n_flags[7] }, { 3'd0, n_flags[6] }, { 3'd0, n_flags[5] }, { 3'd0, n_flags[4] },
  { 3'd0, n_flags[3] }, { 3'd0, n_flags[2] }, { 3'd0, n_flags[1] }, { 3'd0, n_flags[0] },
  n_flags[7:0], n_dbr, n_pbr, n_pc, n_dr, n_sp, n_y, n_x, n_a
};

// The addresses that the last instruction wrote: 4 bytes at most.
always @(posedge clk)
  if (start || full || reset)
    writes <= 0;
  else if (cpu_step && bus_write && writes < 4) begin
    writes <= writes + 1;
    write_address <= { write_address[71:0], bus_address };
  end

endmodule

// A decimal counter: 4 bits for each digit.
module monitor_counter
#(
  parameter DIGITS = 10,
  parameter ADD = 1               // 1 or 2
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
      carry = value[4 * n +: 4] == (n == 0 ? 10 - ADD : 9);
      value[4 * n +: 4] <= carry ? 4'd0 : value[4 * n +: 4] + (n == 0 ? ADD : 1);
    end
  if (reset) value <= 0;
end

endmodule
