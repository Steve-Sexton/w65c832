// The last 8 instructions and interrupt entries, for the lines HISTORY on the screen.
//
// start = 1 in the clock when the CPU starts something at address: an instruction, or
// the entry of an IRQ or NMI (is_irq or is_nmi = 1). A block move that is cut after a byte
// starts again at the same address. It stays one entry, but a new one after an interrupt.
//
//   move    1 for one clock between two starts: the instruction is MVN or MVP
//   freeze  1 while the painter works: nothing changes. If the CPU started something in
//           this time, the next start makes the list empty first. So the entries always
//           follow each other
//   entry   address 23:0, flags 33:24, kind 36:34: 0 empty, 1 instruction, 2 IRQ, 3 NMI
//           index 0 is the newest one. It comes in the same clock as index
module monitor_history
(
  input         clk,
  input         reset,
  input         start,
  input  [23:0] address,
  input  [9:0]  flags,             // E16 E8 N V M X D I Z C
  input         is_irq,
  input         is_nmi,
  input         move,
  input         freeze,
  input  [2:0]  index,
  output [36:0] entry
);

reg [35:0] entries [0:7];          // LUT RAM
reg [2:0]  newest = 0;
reg [3:0]  count = 0;
reg        missed = 0;             // the CPU started something while freeze was 1
reg [23:0] last_address = 0;
reg        last_move = 0;

wire again = last_move && last_address == address && !is_irq && !is_nmi;
wire write = start && !reset && !freeze && (!again || missed);
wire [2:0] next = newest + 1;
wire [2:0] from = newest - index;
assign entry = index < count ? { 1'b0, entries[from] } : 37'd0;

always @(posedge clk)
  if (write) entries[next] <= { is_nmi ? 2'd3 : is_irq ? 2'd2 : 2'd1, flags, address };

always @(posedge clk) begin
  if (start) begin
    last_address <= address;
    last_move <= 0;
  end else if (move)
    last_move <= 1;

  if (write) begin
    newest <= next;
    count <= missed ? 1 : count[3] ? 8 : count + 1;
    missed <= 0;
  end else if (start && freeze && !again)
    missed <= 1;

  if (reset) begin
    count <= 0;
    missed <= 0;
    last_move <= 0;
  end
end

endmodule
