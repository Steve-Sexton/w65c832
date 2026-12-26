// tb_reset_bus: reset (button_reset) in the middle of a CPU bus cycle, on the
// real memory_bus.v, ROM and UART. The program sends 0xff bytes. For each
// moment from 0 to PMAX clocks after the write to the UART, reset is held for
// four byte times. The bus enables must drop at the first CPU step of the reset
// and the byte must be sent once: a write enable that stays on made the UART
// send the byte again and again.
// After the release each clock edge is a CPU step, but for the first clock of a
// bus access: the CPU waits in it for the memory. So at any press offset.
// With the define UART_BUFFER the program waits for bit 2 of 0x800D, so that a frame ends
// before the next write.
// With NO_POWER_UP = 1 the registers of the CPU have no value at the start
// (x), as in a chip. The reset alone must start the CPU.
`timescale 1ns/1ps
module tb_reset_bus;

parameter NO_POWER_UP = 0;
localparam CPB  = 16;                 // UART clocks per bit (frame = 10 bits = 160 raw clocks)
localparam HOLD = 4 * 10 * CPB;       // S1 held for 4 frame times
localparam PMAX = 40;                 // press offsets 0..PMAX raw clocks after the write strobe
localparam [15:0] ORG = 16'h4000;
`define ROMB(a) dut.memory_bus_0.rom_0.memory[(a) & 16'h0FFF]

reg clk = 0;
always #13.889 clk = ~clk;            // 36 MHz
reg button_reset = 0;
wire uart_tx;

w65c832 #(.ROM_FILE("rom.txt"), .UART_CLKS_PER_BIT(CPB)
) dut (
  .raw_clk(clk), .sd_card_do(1'b1), .button_reset(button_reset), .button_halt(1'b1),
  .button_program_select(1'b1), .button_0(1'b1), .spi_miso_0(1'b1), .spi_miso_1(1'b1),
  .uart_tx_0(uart_tx), .irq(1'b0), .nmi(1'b0),
  .uart_rx_0(1'b1)
);

integer cycle = 0;
always @(posedge clk) cycle <= cycle + 1;

integer fails = 0, checks = 0;
task check(input [767:0] what, input cond);
  begin
    checks = checks + 1;
    if (!cond) begin $display("FAIL: %0s", what); fails = fails + 1; end
  end
endtask

// UART frame starts: the program sends $FF (start bit, eight 1s, stop bit), so each frame has exactly one
// falling edge of the line.
integer frames = 0;
reg tx_q = 1;
always @(posedge clk) begin
  if (tx_q && !uart_tx) frames = frames + 1;
  tx_q <= uart_tx;
end

// Write strobes to $800B as the bus sees them (one per raw clock edge with write_enable).
wire bus_wr_tx = dut.mem_write_enable && dut.mem_address == 24'h00800B;
integer tx_writes = 0;
always @(posedge clk) if (bus_wr_tx) tx_writes = tx_writes + 1;

// While S1 is held: after the first CPU step with S1 low, no bus enable may stay asserted.
reg     pressed = 0, seen_ce = 0;
integer stuck = 0;
always @(posedge clk) begin
  if (pressed && seen_ce && (dut.mem_bus_enable || dut.mem_write_enable)) stuck = stuck + 1;
  if (pressed && dut.cpu_enable) seen_ce = 1;
end

// The CPU step enable from the release on, and in the wait after it, when
// mem_bus_reset = 1 (the bus parts run on raw_clk and need its edges).
reg     enable_last = 0;
wire    first_clock = dut.mem_bus_enable && !enable_last &&
                      dut.mem_address >= 24'h008000;          // of an access that is not RAM or ROM
integer wrong_step = 0, reset_clocks = 0, reset_steps = 0, waits = 0, steps = 0;
always @(posedge clk) begin
  if (button_reset && dut.cpu_enable !== !first_clock) wrong_step = wrong_step + 1;
  if (button_reset && first_clock) waits = waits + 1;
  if (button_reset && dut.cpu_enable === 1'b1) steps = steps + 1;
  enable_last <= dut.mem_bus_enable;
  if (button_reset && dut.mem_bus_reset === 1'b1) begin
    reset_clocks = reset_clocks + 1;
    if (dut.cpu_enable === 1'b1) reset_steps = reset_steps + 1;
  end
end

initial if (NO_POWER_UP) begin
  #0 dut.waited = 1'bx; dut.count = 22'bx; dut.state = 6'bx; dut.next_state = 6'bx; dut.wb_state = 6'bx;
  dut.mem_address = 24'bx; dut.mem_write = 8'bx; dut.mem_write_enable = 1'bx; dut.mem_bus_enable = 1'bx;
  dut.mem_bus_reset = 1'bx; dut.pc = 16'bx; dut.ea = 24'bx; dut.bank = 8'bx; dut.ea_wrap = 1'bx;
  dut.irq_masked = 1'bx; dut.nmi_last = 1'bx; dut.nmi_pending = 1'bx;
end

task load_rom;
  reg [7:0] prog [0:13];
  integer i;
  begin
    prog[0]  = 8'hA9; prog[1]  = 8'hFF;                    // start: LDA #$FF
    prog[2]  = 8'h8D; prog[3]  = 8'h0B; prog[4] = 8'h80;   //        STA $800B
    prog[5]  = 8'hAD; prog[6]  = 8'h0D; prog[7] = 8'h80;   // wait:  LDA $800D
`ifdef UART_BUFFER
    prog[8]  = 8'h29; prog[9]  = 8'h04;                    //        AND #$04
`else
    prog[8]  = 8'h29; prog[9]  = 8'h01;                    //        AND #$01
`endif
    prog[10] = 8'hD0; prog[11] = 8'hF9;                    //        BNE wait
    prog[12] = 8'h80; prog[13] = 8'hF2;                    //        BRA start
    for (i = 0; i < 14; i = i + 1) `ROMB(ORG + i) = prog[i];
  end
endtask

// cut the power-up delay loop (12000 CPU states) after every release
always @(negedge clk) if (button_reset && dut.state == 6'd1 && dut.delay_loop > 4) dut.delay_loop = 2;

integer p, w0, w1, f0, t, bad = 0, n_wr_cycle = 0;
reg in_write;
initial begin
  #1 load_rom;                        // after rom.v's $readmemh
  repeat (8) @(posedge clk);
  @(negedge clk); button_reset = 1;
  // first byte, so the line is idle-high and counted from a clean frame boundary
  t = cycle; while (frames < 1 && cycle - t < 20000) @(posedge clk);
  check("the program sends a byte after reset", frames == 1);
  if (frames != 1) begin
    $display("tb_reset_bus: %0d FAILED (%0d checks): the CPU does not start", fails, checks);
    $finish;
  end
  for (p = 0; p <= PMAX; p = p + 1) begin
    // wait for the next write strobe to $800B
    t = cycle;
    @(posedge clk); while (!bus_wr_tx && cycle - t < 20000) @(posedge clk);
    check("the STA $800B write strobe is seen", bus_wr_tx);
    f0 = frames; w0 = tx_writes;
    // press p raw clocks after the strobe edge (at a falling edge)
    repeat (p) @(posedge clk);
    @(negedge clk);
    in_write = dut.mem_write_enable;
    if (in_write) n_wr_cycle = n_wr_cycle + 1;
    button_reset = 0; stuck = 0; seen_ce = 0; pressed = 1;
    repeat (HOLD) @(posedge clk);
    @(negedge clk);
    pressed = 0; button_reset = 1;
    // count frames until the restarted program's next STA $800B strobe: the only frame in that window is
    // the one the STA before the press started
    w1 = tx_writes; t = cycle;
    while (tx_writes == w1 && cycle - t < 20000) @(posedge clk);
    check("after release the CPU restarts and writes $800B again", tx_writes > w1);
    check("S1 held: no bus enable stays asserted after the first CPU step of the press", stuck == 0);
    check("one UART frame from the STA until the CPU restarts (no resend while S1 is held)", frames - f0 == 1);
    if (stuck != 0 || frames - f0 != 1) begin
      bad = bad + 1;
      if (bad <= 8)
        $display("  press %0d clocks after the strobe (write cycle %0s): %0d clocks with an enable held, %0d frames, %0d write strobes",
                 p, in_write ? "in progress" : "over", stuck, frames - f0, tx_writes - w0);
    end
    // and that write sends the next byte
    f0 = frames; t = cycle;
    while (frames == f0 && cycle - t < 20000) @(posedge clk);
    check("after release the CPU sends the next byte", frames == f0 + 1);
  end
  check("the sweep pressed S1 during the write cycle", n_wr_cycle > 0);
  check("after each release each clock edge is a CPU step, but for the first clock of an I/O access", wrong_step == 0);
  check("the sweep has accesses, and more steps than accesses", waits > PMAX && steps > 2 * waits);
  if (wrong_step != 0) $display("  %0d clocks with a wrong cpu_enable", wrong_step);
  check("the bus reset lasts some CPU steps, with one raw clock each",
        reset_steps > PMAX && reset_clocks == reset_steps);
  $display("%0s: S1 pressed at %0d offsets after a UART TX write (%0d in the write cycle), %0d bad",
           bad == 0 ? "PASS" : "FAIL", PMAX + 1, n_wr_cycle, bad);
  if (fails == 0) $display("tb_reset_bus: ALL TESTS PASSED (%0d checks)", checks);
  else $display("tb_reset_bus: %0d FAILED (%0d checks)", fails, checks);
  $finish;
end

initial begin #50_000_000; $display("FAIL: global timeout"); $display("tb_reset_bus: TIMEOUT"); $finish; end
endmodule
