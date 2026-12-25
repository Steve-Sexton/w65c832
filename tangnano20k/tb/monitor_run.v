// The part of monitor_control.v that has no commands and no breakpoints. The bench
// tb_control +same compares the two in each clock.
//
// Run control of the monitor: when the CPU runs one instruction, when the values are
// copied for the screen, and when the painter starts.
//
//   speed 0 to 4   1, 2, 5, 10 or 50 instructions each second. One byte of a block move
//                  counts as an instruction here. The CPU is held between them
//   speed 5        full speed. The screen changes 4 times each second
//
// The values are copied when an instruction is complete (step = 1), so that the screen
// shows the time between two instructions. An instruction that does not end (WAI, STP,
// no SD card) is copied after 512 clocks (step = 0). While the painter works, the CPU
// does not start an instruction and the values do not change.
module monitor_run
#(
  parameter CLOCK = 27000000      // clocks in a second
)
(
  input        clk,
  input        reset,
  input  [2:0] speed,
  input        vblank,            // from the pixel clock
  input        fetch,             // the CPU is before an instruction
  input        start,             // it starts one in this clock
  output       stop,              // holds the CPU, also in the clock in which it arrives
  output       full,
  output reg   copy = 0,
  output reg   step = 0,          // with copy: an instruction is complete
  output reg   first = 1,         // with copy: nothing was complete before
  output reg   paint = 0,
  input        painting
);

assign full = speed == 5;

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

// At full speed the CPU can start in the clock in which it arrives. A copy for the screen
// holds it for this clock.
reg  stop_on = 1;
reg  seen = 0;                    // not the first clock before this instruction
always @(posedge clk) seen <= fetch && !reset;
wire want_copy = want && !copy && !paint && !painting;
assign stop = stop_on || (fetch && !seen && !reset && full && want_copy);

wire held = stop && fetch;
wire busy = want || copy || paint || painting;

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
    stop_on <= 0;
    fresh <= 0;
  end else if (start) begin
    stop_on <= 1;
    fresh <= 0;
  end else if (held && fresh && due && !busy && !frame) begin
    stop_on <= 0;
    due <= 0;
  end else if (!stop_on && !fetch)
    stop_on <= 1;

  // The CPU stopped before the next instruction.
  if (held && !fresh && !full && !copy && !paint && !painting) begin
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

  if (reset) begin
    stop_on <= 1;
    due <= 0;
    fresh <= 0;
    first <= 1;
    ticks <= 0;
  end
end

endmodule
