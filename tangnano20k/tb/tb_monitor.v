// The monitor design without the video. After each instruction the bench asks for a new
// screen, as the vertical blank does, and writes to screens.txt what the CPU did and
// what the text memory holds. run_monitor_tb.py makes the expected screen from that and
// from tools/layout.py. The lines of the file:
//   S <kind> <address>     an instruction (0), IRQ (1) or NMI (2) starts
//   O <opcode>             the opcode of the instruction
//   W <address> <byte>     a write
//   P <step> <A> <X> <Y> <S> <D> <PC> <PBR> <DBR> <E16 E8 P> <state> <opcode> <CPU steps>
//                          the values that go to the screen. step = 1: after an instruction
//   T <2400 characters>    the text memory, then the same for the colors
//   C <2400 colors>
//
//   +screens=<n>  end after n screens
//   +speed=5      full speed, after some slow instructions. The bench does not wait
//   +demo         a wait for the SD card, STP and a stop with an error are failures
//   +irq=<n>, +nmi=<n>, +pulse=<n>   IRQ until it is taken, NMI edge, or IRQ for a WAI,
//                 before screen n
//   +free         the bench does not wait for the CPU: a new screen each 5000 clocks
//   +rates        only count the instructions in each second for each speed
`timescale 1ns/1ps
module tb_monitor;
parameter CLOCK = 100;
reg clk = 0, reset = 1, irq = 0, nmi = 0, vblank = 0;
always #18.5 clk = ~clk;
reg [2:0] speed = 2;
wire text_write;
wire [12:0] text_address;
wire [7:0]  text_data;
monitor_system #(.CLOCK (CLOCK), .ROM_FILE ("build/program")) dut(
  .clk(clk), .reset(reset), .speed(speed), .irq(irq), .nmi(nmi), .vblank(vblank),
  .text_write(text_write), .text_address(text_address), .text_data(text_data),
  .ioport(), .rgb(), .uart_tx(), .uart_rx(1'b1),
  .sd_clk(), .sd_cmd(), .sd_dat0(1'b1), .sd_dat3());

reg [7:0] text_0 [0:2047], text_1 [0:2047], attr_0 [0:2047], attr_1 [0:2047];
initial begin
  $readmemh("build/monitor_text_0.hex", text_0);
  $readmemh("build/monitor_text_1.hex", text_1);
  $readmemh("build/monitor_attr_0.hex", attr_0);
  $readmemh("build/monitor_attr_1.hex", attr_1);
end
always @(posedge clk) if (text_write)
  case (text_address[12:11])
    0: text_0[text_address[10:0]] <= text_data;
    1: text_1[text_address[10:0]] <= text_data;
    2: attr_0[text_address[10:0]] <= text_data;
    3: attr_1[text_address[10:0]] <= text_data;
  endcase

integer errors = 0, out, i, screens = 200, n = 0, irq_at = -1, nmi_at = -1, pulse_at = -1;
integer cpu_steps = 0, starts = 0, paint_clocks = 0, longest = 0;
reg read_while_write = 0, waits = 0;
wire demo_stops = dut.cpu.mem_bus_halted || dut.cpu.state >= 62;
task fail(input [511:0] what);
  begin
    errors = errors + 1;
    if (errors < 5) $display("FAIL: %0s, screen %0d", what, n);
  end
endtask

wire step = dut.cpu.cpu_enable && !dut.cpu.mem_bus_halted && !reset;
wire start = step && dut.cpu.state == 2;
always @(posedge clk) begin
  if (dut.cpu.cpu_enable && !reset && dut.cpu.state >= 2) cpu_steps <= cpu_steps + 1;
  if (dut.copy)
    $fwrite(out, "P %b %h %h %h %h %h %h %h %h %h %0d %h %0d\n", dut.step, dut.cpu.reg_a, dut.cpu.reg_x, dut.cpu.reg_y,
            dut.cpu.sp, dut.cpu.dr, dut.cpu.pc, dut.cpu.pbr, dut.cpu.dbr, dut.cpu.flags[9:0], dut.cpu.state,
            dut.cpu.instruction, cpu_steps);
  if (start) begin
    starts <= starts + 1;
    $fwrite(out, "S %0d %h%h\n", dut.cpu.nmi_pending ? 2 : dut.cpu.interrupt_request ? 1 : 0, dut.cpu.pbr, dut.cpu.pc);
    if (dut.cpu.interrupt_request && !dut.cpu.nmi_pending) irq <= 0;
    if (dut.painting && speed != 5) fail("an instruction starts while the painter works");
  end
  if (step && dut.cpu.state == 3) $fwrite(out, "O %h\n", dut.cpu.mem_read);
  if (step && dut.cpu.mem_write_enable) $fwrite(out, "W %h %h\n", dut.cpu.mem_address, dut.cpu.mem_write);
  if (demo_stops && !waits && !reset && $test$plusargs("demo")) begin
    fail("the demo does not go on: SD card, STP or error");
    waits <= 1;
  end
  // The block RAM took the address of the painter in the clock before.
  read_while_write <= dut.cpu.mem_write_enable;
  if (dut.painting && dut.painter.phase == 4 && dut.painter.kind[2] && read_while_write)
    fail("the painter uses a byte that it read during a write");
  paint_clocks <= dut.painting ? paint_clocks + 1 : 0;
  if (paint_clocks > longest) longest <= paint_clocks;
end

task screen;
  begin
    vblank = 1;
    @(posedge dut.painting);
    @(negedge dut.painting);
    repeat (3) @(negedge clk);
    vblank = 0;
    $fwrite(out, "T ");
    for (i = 0; i < 30 * 80; i = i + 1)
      $fwrite(out, "%h", i / 80 < 16 ? text_0[i / 80 * 128 + i % 80] : text_1[i / 80 * 128 + i % 80 - 2048]);
    $fwrite(out, "\nC ");
    for (i = 0; i < 30 * 80; i = i + 1)
      $fwrite(out, "%h", i / 80 < 16 ? attr_0[i / 80 * 128 + i % 80] : attr_1[i / 80 * 128 + i % 80 - 2048]);
    $fwrite(out, "\n");
    n = n + 1;
    repeat (5) @(negedge clk);
  end
endtask

integer rate, expected, first;
initial begin
  out = $fopen("screens.txt", "w");
  i = $value$plusargs("screens=%d", screens);
  i = $value$plusargs("irq=%d", irq_at);
  i = $value$plusargs("nmi=%d", nmi_at);
  i = $value$plusargs("pulse=%d", pulse_at);
  i = $value$plusargs("speed=%d", rate);
  if (i) speed = rate;
  repeat (10) @(negedge clk);
  reset = 0;
  if (!$test$plusargs("rates")) screen;           // during the reset of the CPU
  @(negedge clk) dut.cpu.delay_loop = 3;
  @(negedge clk) dut.cpu.delay_loop = 3;
  if ($test$plusargs("rates")) begin
    for (rate = 0; rate < 5; rate = rate + 1) begin
      speed = rate;
      repeat (CLOCK) @(negedge clk);
      first = starts;
      repeat (4 * CLOCK) @(negedge clk);
      expected = rate == 0 ? 4 : rate == 1 ? 8 : rate == 2 ? 20 : rate == 3 ? 40 : 200;
      if (starts - first < expected - 1 || starts - first > expected + 1) begin
        fail("wrong speed");
        $display("speed %0d: %0d instructions in 4 seconds", rate, starts - first);
      end
    end
  end else if ($test$plusargs("free")) begin
    while (n < screens) begin
      repeat (5000) @(negedge clk);
      screen;
    end
  end else if (speed == 5) begin
    speed = 2;                                    // some slow instructions first
    repeat (3000) @(negedge clk);
    speed = 5;
    while (n < screens) begin
      // Only each 15th frame makes a new screen.
      repeat (14) begin
        repeat (200) @(negedge clk) if (dut.painting) fail("more than 4 screens in a second");
        vblank = 1;
        repeat (9) @(negedge clk) if (dut.painting) fail("more than 4 screens in a second");
        vblank = 0;
      end
      repeat (200) @(negedge clk);
      screen;
    end
  end else begin
    // The bench decides when it is time for an instruction.
    force dut.run.due = 0;
    for (i = 0; i < 3000 && !(dut.run.held && dut.run.fresh); i = i + 1) @(negedge clk);
    while (n < screens) begin
      if (dut.run.held && dut.run.fresh) begin
        screen;
        if (n == irq_at) irq = 1;
        if (n == nmi_at) nmi = 1;
        // One instruction.
        release dut.run.due;
        @(posedge start) @(negedge start) force dut.run.due = 0;
      end else begin                              // WAI, STP or no SD card
        screen;
        if (n == pulse_at) irq = 1;
      end
      for (i = 0; i < 3000 && !(dut.run.held && dut.run.fresh); i = i + 1) @(negedge clk);
    end
  end
  if (longest > 26000) fail("the painter needs too much time");
  $fclose(out);
  $display("screens %0d, painter %0d clocks", n, longest);
  if (errors == 0) $display("tb_monitor: ALL TESTS PASSED"); else $display("tb_monitor: FAILED (%0d)", errors);
  $finish;
end
initial begin #2000000000; $display("FAIL: timeout, screen %0d", n); $finish; end
endmodule
