// Run control of the monitor: when the CPU runs one instruction, when it stops, when the
// values are copied for the screen, and when the painter starts.
//
//   speed 0 to 4   1, 2, 5, 10 or 50 instructions each second. One byte of a block move
//                  counts as an instruction here. The CPU is held between them
//   speed 5        full speed. The screen changes 4 times each second
//
// Commands (pulses):
//   cmd_run        go on at the present speed
//   cmd_stop       stop before the next instruction. A block move stops after a byte
//   cmd_step       cmd_count = 1: one step. A step is one instruction, one byte of a
//                  block move, or the entry of an interrupt. Steps that come while the CPU
//                  waits for the painter are kept, 255 at most. A step for a CPU in WAI
//                  does nothing.
//                  cmd_count > 1: run so many instructions at the present speed, then
//                  stop. They are counted as in monitor_values.v
//   cmd_speed      new speed, 0 to 5
//
// Breaks. They are checked one time, in the first clock in which the CPU is before an
// instruction. So the first instruction after a stop is not checked again.
//   code           before the instruction at the address. Not when an interrupt comes
//                  first: then after its RTI. Not between two bytes of a block move
//   write          after the instruction (or the byte of a block move, or the entry of an
//                  interrupt) that wrote to the address
//   opcode         as code. The CPU is held until the opcode came from the second memory
//                  port. Only for code in block RAM
//   handler        at the first instruction of the handler of BRK and COP, IRQ or NMI
//
// Reset keeps the breakpoints, the speed, and running or stopped. It ends a count.
//
// The values are copied when an instruction is complete (step = 1), so that the screen
// shows the time between two instructions. An instruction that does not end (WAI, STP,
// no SD card) is copied after 512 clocks (step = 0). While the painter works, a slow or
// stopped CPU does not start an instruction and the values do not change.
// Take status, reason and hits for the screen in the clock of paint.
module monitor_control
#(
  parameter CLOCK = 27000000,     // clocks in a second
  parameter SPEED = 2             // after power-up
)
(
  input        clk,
  input        reset,
  output reg [2:0] speed = SPEED,
  input        vblank,            // from the pixel clock
  input        fetch,             // the CPU is before an instruction
  input        start,             // it starts one in this clock
  output       stop,              // holds the CPU, also in the clock in which it arrives
  output       full,              // the CPU runs at full speed
  output reg   copy = 0,
  output reg   step = 0,          // with copy: an instruction is complete
  output reg   first = 1,         // with copy: nothing was complete before
  output reg   paint = 0,
  input        painting,

  input         cmd_run,
  input         cmd_stop,
  input         cmd_step,
  input  [23:0] cmd_count,
  input         cmd_speed,
  input  [2:0]  cmd_speed_value,
  input         bp_write,
  input  [1:0]  bp_slot,
  input  [1:0]  bp_type,          // 0 off, 1 code, 2 write
  input  [23:0] bp_address,
  input         op_write,
  input         op_on,
  input  [7:0]  op_value,
  input         sw_write,
  input  [2:0]  sw_value,         // bit 0 BRK and COP, bit 1 IRQ, bit 2 NMI

  input  [229:0] dbg,             // see ../src/w65c832.v
  input          irq,

  output        mem_request,      // reads the opcode
  output [15:0] mem_address,
  input         mem_grant,
  input  [7:0]  mem_data,

  output [2:0]  status,           // 0 run, 1 slow, 2 stopped, 3 stopped by a break
  output [3:0]  reason,           // 0 while the CPU is not stopped
  output reg [7:0]  bp_types = 0,
  output reg [95:0] bp_addresses = 0,
  output reg [8:0]  op_state = 0, // on, opcode
  output reg [2:0]  sw_state = 0,
  output [19:0] hits,             // decimal

  output        irq_taken,        // the CPU enters the IRQ handler
  output        nmi_taken
);

localparam KEY = 1, SLOT_1 = 2, OPCODE = 6, BREAK = 7, IRQ = 8, NMI = 9, COUNT = 10;
localparam DECODE = 4;

wire        bus_halted = dbg[229];
wire        bus_write = dbg[228];
wire        cpu_enable = dbg[226];
wire        nmi_pending = dbg[225];
wire        irq_masked = dbg[224];
wire [5:0]  state = dbg[223:218];
wire [7:0]  opcode = dbg[217:210];
wire [23:0] bus_address = dbg[193:170];
wire [23:0] address = { dbg[151:144], dbg[143:128] };    // PBR, PC

wire request = nmi_pending || (irq && !irq_masked);
assign irq_taken = start && request && !nmi_pending;
assign nmi_taken = start && nmi_pending;

reg       running = 1;
reg       broke = 0;              // the last stop was a break
reg [3:0] why = 0;                // the reason of the last stop
reg [7:0] steps = 0;              // single steps to do
reg       counting = 0;
reg [23:0] count = 0;             // instructions until the stop
reg       seen = 0;               // not the first clock before this instruction
reg       looking = 0;            // the opcode is not known
reg       granted = 0;
reg [3:0] wrote = 0;              // breakpoints that the present instruction wrote to
reg       from_brk = 0;           // what the last start or instruction was
reg       from_irq = 0;
reg       from_nmi = 0;

assign full = running && speed == 5 && wrote == 0;
reg       stop_on = 1;            // the stop from the clock after its cause on

// ---- Commands that only set a value ----

integer n;
always @(posedge clk) begin
  if (cmd_speed && cmd_speed_value <= 5) speed <= cmd_speed_value;
  if (op_write) op_state <= { op_on, op_value };
  if (sw_write) sw_state <= sw_value;
  for (n = 0; n < 4; n = n + 1)
    if (bp_write && bp_slot == n) begin
      bp_types[2 * n +: 2] <= bp_type;
      bp_addresses[24 * n +: 24] <= bp_address;
    end
end

// ---- Breaks ----

// The rest of a block move that was cut, as in monitor_values.v.
reg [23:0] last_address = 0;
reg        last_move = 0;
wire       again = last_move && last_address == address;
wire       decode = cpu_enable && !bus_halted && !reset && state == DECODE;
wire       is_new = !request && !again;           // an instruction starts here

wire [3:0] at_code, at_write;
genvar i;
generate
  for (i = 0; i < 4; i = i + 1) begin : slot
    assign at_code[i] = bp_types[2 * i +: 2] == 1 && bp_addresses[24 * i +: 24] == address;
    assign at_write[i] = bp_types[2 * i +: 2] == 2 && bp_addresses[24 * i +: 24] == bus_address && bus_write;
  end
endgenerate

wire       arrive = fetch && !seen && !reset;
wire [3:0] slots = wrote | (is_new ? at_code : 4'd0);
wire [3:0] cause = slots[0] ? SLOT_1 :
                   slots[1] ? SLOT_1 + 1 :
                   slots[2] ? SLOT_1 + 2 :
                   slots[3] ? SLOT_1 + 3 :
                   from_brk && sw_state[0] ? BREAK :
                   from_irq && sw_state[1] ? IRQ :
                   from_nmi && sw_state[2] ? NMI : 0;
wire breaks = arrive && cause != 0;
wire counted = arrive && !breaks && counting && count == 0 && (request || !again);

// The opcode comes from the second memory port. The CPU is held for this time.
wire block_ram = address[23:16] == 0 && address[15:14] != 2;
wire look = arrive && !breaks && op_state[8] && is_new && block_ram;
wire look_end = looking && granted;
wire breaks_op = look_end && op_state == { 1'b1, mem_data } && !request;
assign mem_request = looking && !granted;
assign mem_address = address[15:0];

// ---- The screen and the slow speeds ----

// vblank is from the other clock: two flip-flops, then the edge.
reg [2:0] vblank_sync = 3'b111;
always @(posedge clk) vblank_sync <= { vblank_sync[1:0], vblank };
wire frame = vblank_sync[1] && !vblank_sync[2];

// Clocks from one instruction to the next, minus 1.
wire [24:0] period = speed == 0 ? CLOCK - 1 :
                     speed == 1 ? CLOCK / 2 - 1 :
                     speed == 2 ? CLOCK / 5 - 1 :
                     speed == 3 ? CLOCK / 10 - 1 : CLOCK / 50 - 1;

reg [24:0] ticks = 0;
reg       due = 0;                // it is time for an instruction
reg       fresh = 0;              // the copy is from the present stop of the CPU
reg       want = 0;               // the screen waits for a copy
reg [8:0] wait_count = 0;
reg [3:0] frames = 0;

// The CPU can start in the clock in which it arrives. So these stop it in this clock, and
// stop_on from the next clock on. At full speed, a copy for the screen takes one clock.
wire stop_here = breaks || counted || look || (arrive && !running);
wire want_copy = want && !copy && !paint && !painting;
// The last step of a block move looks at stop in the clock of its write. So a write
// breakpoint must stop it in this clock: the move ends after this byte.
assign stop = stop_on || stop_here || at_write != 0 || (arrive && full && want_copy);

wire held = stop && fetch;
wire busy = want || copy || paint || painting;
wire go = running ? due : steps != 0;

wire stopped = !running && held && seen && !looking && steps == 0;
assign status = stopped ? (broke ? 3 : 2) : speed == 5 ? 0 : 1;
assign reason = stopped ? why : 4'd0;

monitor_counter #(.DIGITS (5)) count_hits(clk, reset, breaks || breaks_op, hits);

wire one_step = cmd_step && cmd_count == 1;
wire waiting = state == DECODE && opcode == 8'hcb;       // WAI

always @(posedge clk) begin
  copy <= 0;
  step <= 0;
  paint <= 0;

  if (ticks >= period) begin
    ticks <= 0;
    due <= 1;
  end else
    ticks <= ticks + 1;

  if (frame) frames <= frames == 14 ? 0 : frames + 1;
  if (frame && (!full || frames == 0)) begin
    want <= 1;
    wait_count <= 0;
  end

  if (full) begin
    stop_on <= looking && !look_end;
    fresh <= 0;
  end else if (start) begin
    stop_on <= 1;
    fresh <= 0;
  end else if (held && fresh && go && !busy && !frame) begin
    stop_on <= 0;
    due <= 0;
  end else if (!stop_on && !fetch)
    stop_on <= 1;

  // The CPU stopped before the next instruction.
  if (held && !fresh && !full && !look && !looking && !copy && !paint && !painting) begin
    copy <= 1;
    step <= 1;
    fresh <= 1;
  end else if (want_copy) begin
    wait_count <= wait_count + 1;
    if (held && fresh && !full) begin
      paint <= 1;
      want <= 0;
    end else if ((full && fetch && !start) || &wait_count) begin
      copy <= 1;
      paint <= 1;
      want <= 0;
    end
  end

  if (copy && step) first <= 0;

  // What the CPU does.
  seen <= fetch;
  wrote <= arrive ? 4'd0 : wrote | at_write;
  if (start) begin
    last_address <= address;
    last_move <= 0;
    from_brk <= 0;
    from_irq <= irq_taken;
    from_nmi <= nmi_taken;
    if (is_new) count <= count - 1;
    if (!running && steps != 0) steps <= steps - 1;
  end
  if (decode && (opcode == 8'h44 || opcode == 8'h54)) last_move <= 1;
  if (decode && (opcode == 8'h00 || opcode == 8'h02)) from_brk <= 1;
  granted <= mem_request && mem_grant;
  if (look) looking <= 1;
  if (look_end) looking <= 0;

  // Commands. A break in the same clock comes after them, so it is not lost.
  if (cmd_run) begin
    running <= 1;
    counting <= 0;
    steps <= 0;
  end
  if (cmd_step && cmd_count > 1) begin
    running <= 1;
    counting <= 1;
    count <= cmd_count;
    steps <= 0;
  end
  if (one_step && (running || !waiting)) begin
    running <= 0;
    counting <= 0;
    broke <= 0;
    why <= COUNT;
    if (running)
      steps <= held;              // else the present instruction is the step
    else if (steps != 255)
      steps <= steps + !start;
  end
  if (cmd_stop && (running || steps != 0)) begin
    running <= 0;
    counting <= 0;
    steps <= 0;
    broke <= 0;
    why <= KEY;
  end

  if (counted) begin
    running <= 0;
    counting <= 0;
    broke <= 0;
    why <= COUNT;
  end
  if (breaks || breaks_op) begin
    running <= 0;
    counting <= 0;
    steps <= 0;
    broke <= 1;
    why <= breaks ? cause : OPCODE;
  end
  if (stop_here || breaks_op) stop_on <= 1;

  if (reset) begin
    stop_on <= 1;
    due <= 0;
    fresh <= 0;
    first <= 1;
    ticks <= 0;
    counting <= 0;
    steps <= 0;
    seen <= 0;
    looking <= 0;
    granted <= 0;
    wrote <= 0;
    last_move <= 0;
    from_brk <= 0;
    from_irq <= 0;
    from_nmi <= 0;
    if (!running) begin
      broke <= 0;
      why <= 0;
    end
  end
end

endmodule
