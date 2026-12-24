// T14/T19: copied from review/compliance/tb/flat_memory_bus.v (the compliance
// harness keeps its own copy as the record). Used by tb/tb_opcodes.v only.
// With -DSYS_CPU it also has the system copy's extra memory_bus ports
// (ROM_AW, cpu_ce, vid_*), so system/sim.ps1 can run tb_opcodes against
// system/rtl/w65c832.v.
// Flat 64 KB RAM that replaces w65c832/rtl/memory_bus.v for the compliance
// harness. Same module name and port list, so the CPU file (w65c832.v) is
// compiled unchanged and its memory_bus_0 instance binds to this model.
//
// Timing mirrors rtl/ram.v: one synchronous read/write port on raw_clk. The
// CPU changes mem_address on a cpu_ce edge, the RAM registers data_out (or
// performs the write) on the raw_clk edge in between, and the CPU samples
// mem_read on the next cpu_ce edge. Like ram.v, a write cycle does not
// update data_out, and bus_enable does not gate the RAM.
//
// Address bits [23:16] are ignored for the data (64 KB wrap), but every
// enabled access with a non-zero bank is counted and the first few are
// logged: in 6502 emulation mode the core should never leave bank 0.
//
// bus_halt is 0 unless the testbench sets halt_req (stall injection).
//
// The image is loaded from +image=<file> ($readmemh, one byte per line,
// 65536 lines, address 0 first).
//
// T20: the interrupt outputs irq and nmi (rtl/memory_bus.v ties them 0, the
// system's memory_bus drives them from irq_ctrl.v). Here they are 0 unless a
// testbench uses the bench hook: it may set irq_hook / nmi_hook
// hierarchically at any time, or ask for them on the command line:
//   +irq_at=N [+irq_len=L]   irq = 1 from raw clock N (counted from time 0)
//                            for L clocks (default: until the end)
//   +nmi_at=N [+nmi_len=L]   the same for nmi (the CPU acts on its rising edge)
// (docs/kernal_design.md 5.5 item 12: raise IRQ/NMI at a chosen clock.) With
// -DSYS_CPU the model also has the system copy's vblank input and (T31) its ps2_clk / ps2_data inputs (unused here).
module memory_bus
#(parameter ROM_FILE = "unused",
`ifdef SYS_CPU
  parameter ROM_AW = 12,
`endif
  parameter UART_CLKS_PER_BIT = 1250)
(
  input [23:0] address,
  input  [7:0] data_in,
  output reg [7:0] data_out,
  input  bus_enable,
  input  write_enable,
  output bus_halt,
  input  clk,
  input  raw_clk,
  output speaker_p,
  output speaker_m,
`ifdef TANG_NANO_9K
  output [7:0] port0,
`endif
  output ioport_0,
  output ioport_1,
  output ioport_2,
  output ioport_3,
  output ioport_4,
  input  button_0,
  output spi_clk_0,
  output spi_mosi_0,
  input  spi_miso_0,
  output spi_cs_1,
  output spi_clk_1,
  output spi_mosi_1,
  input  spi_miso_1,
  output uart_tx_0,
  input  uart_rx_0,
  output sd_card_di,
  input  sd_card_do,
  output sd_card_clk,
  output sd_card_cs,
`ifdef SYS_CPU
  input  cpu_ce,
  output vid_en,
  output vid_we,
  output [14:0] vid_addr,
  output [7:0]  vid_wdata,
  input  [7:0]  vid_rdata,
  input         vblank,      // T20: the system copy's vblank input (unused)
  input         ps2_clk,     // T31: the system copy's PS/2 inputs (unused here)
  input         ps2_data,
`endif
  input  reset,
  output irq,                // T20
  output nmi                 // T20
);

reg [7:0] mem [0:65535];

// T14/T19 (F31-F37 review): bus stall injection. The testbench may drive
// halt_req (hierarchically) to assert bus_halt, as rtl/memory_bus.v does
// while the SD pager is busy; the CPU then holds its state. Default 0.
reg halt_req = 1'b0;
assign bus_halt = halt_req;
assign speaker_p = 0, speaker_m = 0;
`ifdef TANG_NANO_9K
assign port0 = 8'h00;
`endif
assign ioport_0 = 0, ioport_1 = 0, ioport_2 = 0, ioport_3 = 0, ioport_4 = 0;
assign spi_clk_0 = 0, spi_mosi_0 = 0, spi_cs_1 = 1, spi_clk_1 = 0, spi_mosi_1 = 0;
assign uart_tx_0 = 1;
assign sd_card_di = 1, sd_card_clk = 0, sd_card_cs = 1;
`ifdef SYS_CPU
assign vid_en = 0, vid_we = 0, vid_addr = 0, vid_wdata = 0;
`endif

// T20 bench hook (see the header).
reg irq_hook = 1'b0, nmi_hook = 1'b0;
assign irq = irq_hook;
assign nmi = nmi_hook;
integer hook_clk = 0, irq_at = -1, irq_len = -1, nmi_at = -1, nmi_len = -1;
initial begin
  if (!$value$plusargs("irq_at=%d", irq_at)) irq_at = -1;
  if (!$value$plusargs("irq_len=%d", irq_len)) irq_len = -1;
  if (!$value$plusargs("nmi_at=%d", nmi_at)) nmi_at = -1;
  if (!$value$plusargs("nmi_len=%d", nmi_len)) nmi_len = -1;
end
always @(posedge raw_clk) begin
  hook_clk <= hook_clk + 1;
  if (irq_at >= 0 && hook_clk == irq_at) irq_hook <= 1'b1;
  if (irq_at >= 0 && irq_len >= 0 && hook_clk == irq_at + irq_len) irq_hook <= 1'b0;
  if (nmi_at >= 0 && hook_clk == nmi_at) nmi_hook <= 1'b1;
  if (nmi_at >= 0 && nmi_len >= 0 && hook_clk == nmi_at + nmi_len) nmi_hook <= 1'b0;
end

integer i;
reg [8*256-1:0] image;
initial begin
  for (i = 0; i < 65536; i = i + 1) mem[i] = 8'h00;
  data_out = 8'h00;
  if ($value$plusargs("image=%s", image)) $readmemh(image, mem);
  else $display("WARNING: flat_memory_bus: no +image=, RAM is all zero");
end

always @(posedge raw_clk) begin
  if (write_enable)
    mem[address[15:0]] <= data_in;
  else
    data_out <= mem[address[15:0]];
end

// Bank (address[23:16]) monitor.
integer high_bank_accesses = 0;
always @(posedge raw_clk)
  if ((bus_enable || write_enable) && address[23:16] != 8'h00) begin
    if (high_bank_accesses < 5)
      $display("WARNING: access outside bank 0: address %06x %s data %02x",
               address, write_enable ? "write" : "read", data_in);
    high_bank_accesses = high_bank_accesses + 1;
  end

endmodule
