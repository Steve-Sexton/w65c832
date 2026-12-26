// The history and the 9 printed lines, with the CPU. It runs tb_history.asm:
//   +stops=0 full speed, 1 single steps, 2 a random stop at each clock
//            3 single steps, and none while the painter works (as monitor_control.v)
//   +ints=1  IRQ and NMI at random times
//   +paints=1  the stand-in of the painter starts at random times
// A model with a list of all entries checks the 8 entries of monitor_history in each clock.
// Each printed line goes to the output, for run_disasm_tb.py. Without interrupts, the list
// of all entries (LOG) must be the same with and without stops.
`timescale 1ns/1ps
module tb_history;
reg clk = 0, reset_n = 0, stop = 1, irq = 0, nmi = 0;
always #1 clk = ~clk;
integer stops = 0, ints = 0, paints = 0, seed = 1, k, errors = 0;
wire [229:0] dbg;
wire [7:0] mem_data;
wire [15:0] mem_address;
wire paint_here, mem_busy;
w65c832 cpu(
  .raw_clk(clk), .button_reset(reset_n), .button_halt(1'b1), .button_program_select(1'b1),
  .button_0(1'b1), .sd_card_do(1'b1), .spi_miso_0(1'b1), .spi_miso_1(1'b1), .uart_rx_0(1'b1),
  .irq(irq), .nmi(nmi), .dbg_stop(stop || paint_here), .dbg(dbg),
  .dbg_mem_address({ 8'd0, mem_address }), .dbg_mem_data_in(8'd0), .dbg_mem_write(1'b0), .dbg_mem_data_out(mem_data),
  .dbg_mem_busy(mem_busy)
);

// As in monitor_values.v.
wire bus_halted, bus_write, bus_enable, cpu_enable, nmi_pending, irq_masked;
wire [5:0] state;
wire [7:0] opcode;
wire [39:0] bus;
wire [9:0] flags;
wire [15:0] dbr_pbr, pc;
wire [127:0] others;
assign { bus_halted, bus_write, bus_enable, cpu_enable, nmi_pending, irq_masked, state, opcode, bus,
         flags, dbr_pbr, pc, others } = dbg;
wire reset = !reset_n;
wire cpu_step = cpu_enable && !bus_halted && !reset;
wire start = cpu_step && state == 2;
wire move = cpu_step && state == 4 && (opcode == 8'h44 || opcode == 8'h54);
wire is_irq = irq && !irq_masked && !nmi_pending;
wire [23:0] address = { dbr_pbr[7:0], pc };

reg paint = 0;
wire painting;
wire freeze = paint || painting;
// As monitor_control.v: the painter starts only before an instruction. The CPU is held in
// the clock before.
reg lucky = 0;
assign paint_here = paints != 0 && !freeze && state == 2 && lucky;
wire [2:0] index;
wire [36:0] entry;
monitor_history dut(.clk(clk), .reset(reset), .start(start), .address(address), .flags(flags),
  .is_irq(is_irq), .is_nmi(nmi_pending), .move(move), .freeze(freeze), .index(index), .entry(entry));

reg [33:0] copy = 0;               // PC and flags for the line NEXT
always @(posedge clk) if (paint) copy <= { flags, address };
wire request, done, char_write, mem_request, text_write;
wire [1:0] kind;
wire [23:0] line_address;
wire [9:0] line_flags;
wire [2:0] length;
wire [39:0] bytes;
wire [4:0] no_data, char_column;
wire [7:0] char, text_data;
wire [12:0] text_address;
wire [2:0] paint_index;
monitor_lines #(.NEXT_ROW (14), .HISTORY_ROW (18)) painter(.clk(clk), .start(paint), .painting(painting), .address(copy[23:0]), .flags(copy[33:24]),
  .index(paint_index), .entry(entry), .request(request), .kind(kind), .line_address(line_address), .line_flags(line_flags),
  .done(done), .length(length), .bytes(bytes), .no_data(no_data), .char_write(char_write), .char_column(char_column),
  .char(char), .text_write(text_write), .text_address(text_address), .text_data(text_data));
monitor_disasm disasm(.clk(clk), .request(request), .kind(kind), .address(line_address), .flags(line_flags),
  .done(done), .length(length), .bytes(bytes), .no_data(no_data), .char_write(char_write), .char_column(char_column),
  .char(char), .mem_request(mem_request), .mem_address(mem_address), .mem_grant(mem_request && !mem_busy), .mem_data(mem_data));

// The bench reads all 8 entries when the painter does not use the port.
reg [2:0] look = 0;
assign index = painting ? paint_index : look;
always @(posedge clk) look <= look + 1;

reg [7:0] screen [0:8191];
always @(posedge clk) if (text_write) screen[text_address] <= text_data;

// The model.
reg [36:0] log [0:65535];
integer total = 0, from = 0, shown = 0, n;
reg gap = 0, merged;
reg [7:0] byte_at;
always @(posedge clk)
  if (reset) begin total = 0; from = 0; shown = 0; gap = 0; end
  else if (start) begin
    byte_at = cpu.memory_bus_0.memory[pc];
    merged = total > 0 && !cpu.interrupt_request && log[total - 1][36:34] == 1 && log[total - 1][23:0] == address &&
             (byte_at == 8'h44 || byte_at == 8'h54);
    if (!merged) begin
      log[total] = { cpu.interrupt_request ? (cpu.nmi_pending ? 3'd3 : 3'd2) : 3'd1, flags, address };
      total = total + 1;
    end
    if (freeze) gap = gap || !merged;
    else begin
      if (gap) from = total - 1;
      gap = 0;
      shown = total;
    end
  end
function [36:0] expected(input [2:0] i);
  expected = i < shown - from ? log[shown - 1 - i] : 37'd0;
endfunction

integer entries = 0, clocks = 0, most = 0, pictures = 0, ends = 0;
reg [36:0] want [0:8];
reg [36:0] line;
reg painting_last = 0, held_last = 0;
reg [8*40-1:0] row;
integer r, c;
reg [31:0] dice;
reg [2:0] chance = 7;
always @(negedge clk) if (reset_n) begin
  if (entry !== expected(index)) begin
    errors = errors + 1;
    if (errors < 5) $display("FAIL: entry %0d is %h, must be %h", index, entry, expected(index));
  end
  if (paint) for (n = 0; n < 9; n = n + 1) want[n] = n == 0 ? { 3'd1, flags, address } : expected(n - 1);
  clocks = painting ? clocks + 1 : 0;
  if (clocks > most) most = clocks;
  painting_last <= painting;
  if (painting_last && !painting) begin
    pictures = pictures + 1;
    #0.1;
    for (r = 0; r < 9; r = r + 1) begin
      for (c = 0; c < 40; c = c + 1) row[8 * (39 - c) +: 8] = r == 0 ? screen[14 * 128 + 7 + c] : screen[(17 + r) * 128 + c];
      $display("LINE %0d %h |%s|", r, want[r], row);
    end
  end
end

always @(posedge clk) begin
  dice = $random(seed);
  stop <= stops == 0 ? 0 : stops == 2 ? dice[4] : !(state == 2 && dice[1:0] == 0 && !(stops == 3 && (freeze || dice[24:22] == 0)));
  if (ints) begin
    // At most one request for each start, some clocks after it or while the CPU is held.
    if (start) chance <= dice[7:5];
    else if (chance < 2 && dice[10:8] == 0) begin
      if (chance == 0) irq <= 1; else nmi <= 1;
      chance <= 7;
    end else nmi <= 0;
    if (start && is_irq) irq <= 0;
  end
  lucky <= dice[24:22] == 0;
  paint <= paint_here;
  if (start && address == cpu.memory_bus_0.memory[16'hff00] + 256 * cpu.memory_bus_0.memory[16'hff01]) ends = ends + 1;
end

initial begin
  k = $value$plusargs("stops=%d", stops);
  k = $value$plusargs("ints=%d", ints);
  k = $value$plusargs("paints=%d", paints);
  k = $value$plusargs("seed=%d", seed);
  $readmemh("history.txt", cpu.memory_bus_0.memory);
  for (k = 0; k < 8192; k = k + 1) screen[k] = 8'h20;
  repeat (6) @(posedge clk);
  reset_n = 1;
  repeat (6) @(negedge clk);
  cpu.delay_loop = 3;
  k = 0;
  while (ends < 12 && k < 3000000) begin @(posedge clk); k = k + 1; end
  while (painting) @(posedge clk);
  repeat (2) @(posedge clk);               // less than one pass of "bra end" (5 clocks)
  if (ends < 12) begin errors = errors + 1; $display("FAIL: the program does not end"); end
  if (!ints) for (n = 0; n < total && n < 200; n = n + 1) if (log[n][15:0] < 16'hff00) $display("LOG %h", log[n]);
  entries = total;
  // A reset makes the list empty.
  reset_n = 0;
  repeat (3) @(posedge clk);
  #0.1 if (entry !== 0) begin errors = errors + 1; $display("FAIL: not empty after reset"); end
  if (errors == 0) $display("tb_history: ALL TESTS PASSED, %0d entries, %0d pictures, at most %0d clocks", entries, pictures, most);
  else $display("tb_history: FAILED (%0d)", errors);
  $finish;
end
endmodule
