// The monitor design without the video. The bench asks for a new screen after each
// instruction, as the vertical blank does, and adds the text memory to the log of
// monitor_log.v:
//   T <page> <the 4096 characters of both pages>    then the same for the colors:
//   C <4096 colors>
// run_monitor_tb.py makes the expected screens from the log and from tools/layout.py.
//
//   +screens=<n>  end after n screens
//   +speed=5      full speed, after some slow instructions. The bench does not wait
//   +free         the bench does not wait for the CPU: a new screen each 5000 clocks
//   +commands     commands of the PC and both buttons at some screens
//   +pages        page 2 for 40 screens, then page 1 for 40 screens, and so on
//   +stops=<seed> full speed with stops: the key, breakpoints, a number of steps. Some stops
//                 come while the painter works
//   +card         an SD card with the contents of card.txt
//   +both=<n>     both buttons for more than 1 second before screen n
//   +rates        only count the instructions in each second for each speed
//   +demo         a wait for the SD card, STP and a stop with an error are failures
//   +irq=<n>, +nmi=<n>, +pulse=<n>   the key IRQ or NMI before screen n. pulse: an IRQ
//                 for a WAI
`timescale 1ns/1ps
`define SYSTEM tb_monitor.dut
module tb_monitor;
parameter CLOCK = 100;
parameter UART = 234;
parameter LIMIT = 10000;                // clocks for the painter
reg clk = 0, vblank = 0, s1 = 0, s2 = 0;
always #18.5 clk = ~clk;
wire text_write, text_page, page_shown;
wire [12:0] text_address;
wire [7:0]  text_data;
wire sd_clk, sd_cmd, sd_out, sd_select;
reg card = 0;
monitor_system #(.CLOCK (CLOCK), .UART_CLKS_PER_BIT (UART), .ROM_FILE ("build/program")) dut(
  .clk(clk), .s1(s1), .s2(s2), .vblank(vblank),
  .text_write(text_write), .text_page(text_page), .page_shown(page_shown), .text_address(text_address), .text_data(text_data),
  .screen_address(), .screen_data(8'd0), .ioport(), .rgb(), .uart_tx(), .uart_rx(1'b1), .lcd_miso(1'b1),
  .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat0(card ? sd_out : 1'b1), .sd_dat3(sd_select));
sd_card_model #(.IMAGE_FILE ("card.txt"), .BLOCKS (132)) sd(.sclk(sd_clk), .mosi(sd_cmd), .cs_n(sd_select), .miso(sd_out));
integer out = 0;
monitor_log log(clk, out);

reg [7:0] text [0:4095], attr [0:4095];
wire [11:0] place;
screen_place screen_place_0(.page(text_page), .row(text_address[11:7]), .column(text_address[6:0]), .place(place));
initial begin
  $readmemh("build/monitor_text_0.hex", text, 0, 2047);
  $readmemh("build/monitor_text_1.hex", text, 2048, 4095);
  $readmemh("build/monitor_attr_0.hex", attr, 0, 2047);
  $readmemh("build/monitor_attr_1.hex", attr, 2048, 4095);
end
always @(posedge clk) if (text_write)
  if (text_address[12]) attr[place] <= text_data; else text[place] <= text_data;

integer errors = 0, i, screens = 200, n = 0, irq_at = -1, nmi_at = -1, pulse_at = -1;
integer starts = 0, paint_clocks = 0, longest = 0, write_clocks = 0, both_at = -1, seed = 0;
integer since_start = 0;                // clocks
reg read_while_write = 0, waits = 0, pages = 0, page_last = 0;
reg [3:0] painting_last = 0;
reg [23:0] was_at [0:63], was_written [0:63];      // of the last instructions
reg [7:0]  was_opcode [0:63];
initial for (i = 0; i < 64; i = i + 1) { was_at[i], was_written[i], was_opcode[i] } = 0;
wire ram_write = dut.cpu.early_write && dut.cpu.early_address[23:16] == 0;    // on the next clock edge
wire demo_stops = dut.cpu.mem_bus_halted || dut.cpu.state >= 62;
task fail(input [511:0] what);
  begin
    errors = errors + 1;
    if (errors < 5) $display("FAIL: %0s, screen %0d", what, n);
  end
endtask

always @(posedge clk) begin
  if (dut.start) begin
    starts <= starts + 1;
    if (dut.painting && dut.speed != 5) fail("an instruction starts while the painter works");
  end
  if (dut.copy && dut.step && !dut.reset && dut.cpu.state != 2) fail("the copy comes inside an instruction");
  // Also at full speed, but for an instruction that does not end.
  since_start <= dut.start ? 0 : since_start + 1;
  if (dut.copy && dut.full && dut.cpu.state > 2 && since_start < 500) fail("a copy at full speed comes inside an instruction");
  if (demo_stops && !waits && !dut.reset && $test$plusargs("demo")) begin
    fail("the demo does not go on: SD card, STP or error");
    waits <= 1;
  end
  // The CPU writes into the block RAM: then the data on the second port is not valid.
  if (ram_write && (dut.fields_grant || dut.control_grant || dut.disasm_grant))
    fail("a read of memory while the CPU writes memory");
  read_while_write <= ram_write;              // the block RAM took the address one clock before
  if (dut.painter.painting && dut.painter.phase == 4 && dut.painter.reads && read_while_write)
    fail("the painter uses a byte that it read during a write");
  page_last <= page_shown;
  painting_last <= { painting_last[2:0], dut.painting };
  if (page_shown != page_last && (dut.painting || painting_last == 0)) fail("the page changes before it is painted");
  paint_clocks <= dut.painting ? paint_clocks + 1 : 0;
  if (paint_clocks > longest) longest <= paint_clocks;
  if (paint_clocks > 3 * LIMIT) begin
    fail("the painter does not end");
    $display("tb_monitor: FAILED");
    $finish;
  end
  // The PC reads the text memory between the writes. It waits 270 clocks for each byte.
  write_clocks <= text_write ? write_clocks + 1 : 0;
  if (write_clocks == 100) fail("the painter writes for 100 clocks without a gap");
  if (dut.start) begin
    was_at[starts % 64] <= { dut.cpu.pbr, dut.cpu.pc };
    was_opcode[starts % 64] <= dut.cpu.instruction;
  end
  if (dut.cpu.mem_write_enable) was_written[starts % 64] <= dut.cpu.mem_address;
end

task screen; begin start_screen; end_screen; end endtask
task start_screen;
  begin
    if (pages) force dut.page = n / 40 % 2 == 0;
    vblank = 1;
    @(posedge dut.painting);
  end
endtask
task end_screen;
  begin
    @(negedge clk) while (dut.painting) @(negedge clk);   // painting can have glitches
    repeat (3) @(negedge clk);
    vblank = 0;
    $fwrite(out, "T %0d ", page_shown);
    for (i = 0; i < 4096; i = i + 1) $fwrite(out, "%h", text[i]);
    $fwrite(out, "\nC ");
    for (i = 0; i < 4096; i = i + 1) $fwrite(out, "%h", attr[i]);
    $fwrite(out, "\n");
    n = n + 1;
    repeat (5) @(negedge clk);
  end
endtask

// ---- The commands of the PC ----

task set_speed(input [2:0] value);
  begin
    force dut.cmd_speed_value = value;
    force dut.cmd_speed = 1;
    @(negedge clk) release dut.cmd_speed;
    release dut.cmd_speed_value;
  end
endtask
task step(input [23:0] count);
  begin
    force dut.cmd_count = count;
    force dut.cmd_step = 1;
    @(negedge clk) release dut.cmd_step;
    release dut.cmd_count;
  end
endtask
task run;  begin force dut.cmd_run = 1;  @(negedge clk) release dut.cmd_run; end endtask
task stop; begin force dut.cmd_stop = 1; @(negedge clk) release dut.cmd_stop; end endtask
task irq_key; begin force dut.key_irq = 1; @(negedge clk) release dut.key_irq; end endtask
task nmi_key; begin force dut.key_nmi = 1; @(negedge clk) release dut.key_nmi; end endtask
task breakpoint(input [1:0] slot, input [1:0] kind, input [23:0] address);
  begin
    force dut.bp_slot = slot;
    force dut.bp_type = kind;
    force dut.bp_address = address;
    force dut.bp_write = 1;
    @(negedge clk) release dut.bp_write;
    release dut.bp_slot;
    release dut.bp_type;
    release dut.bp_address;
  end
endtask
task opcode(input on, input [7:0] value);
  begin
    force dut.op_on = on;
    force dut.op_value = value;
    force dut.op_write = 1;
    @(negedge clk) release dut.op_write;
    release dut.op_on;
    release dut.op_value;
  end
endtask
task switches(input [2:0] value);
  begin
    force dut.sw_value = value;
    force dut.sw_write = 1;
    @(negedge clk) release dut.sw_write;
    release dut.sw_value;
  end
endtask

task commands;                          // before screen n
  case (n)
    5: stop;
    12: begin breakpoint(0, 1, 24'h00401f); breakpoint(3, 2, 24'h000210); run; end
    20: opcode(1, 8'h08);
    24: opcode(1, 8'hf4);
    30: begin opcode(0, 8'h54); switches(3'b111); end
    36: s1 = 1;
    40: begin s1 = 0; force dut.window_set = 1; force dut.window_address = 24'h00fff0; end
    44: begin s2 = 1; force dut.window_address = 24'h014000; end
    50: begin s2 = 0; release dut.window_set; release dut.window_address; end
    55: begin breakpoint(1, 1, 24'h01fedc); breakpoint(2, 2, 24'h0089ab); breakpoint(0, 0, 0); end
    // Both buttons: an IRQ and an NMI, then the reset, which keeps the breakpoints.
    90: begin s1 = 1; s2 = 1; end
    91: begin s1 = 0; s2 = 0; end
  endcase
endtask

// Full speed until something stops the CPU. Then the screen must show the last instruction.
integer pick, some;
task stop_from_full_speed;
  begin
    pick = $unsigned($random(seed)) % 7;
    some = $unsigned($random(seed)) % 64;
    if (starts < 64) pick = 0;
    breakpoint(0, 0, 0);
    breakpoint(1, 0, 0);
    opcode(0, 0);
    if (pick == 1 || pick == 2) breakpoint(0, 1, was_at[some]);
    if (pick == 3) breakpoint(1, 2, was_written[some]);
    if (pick == 4) opcode(1, was_opcode[some]);
    if (pick == 5) step(2 + some * 3); else run;
    repeat (20) @(negedge clk);
    if (pick == 6) begin                          // the key while the painter works
      while (!dut.painting && dut.full) begin
        repeat (9) @(negedge clk) vblank = 1;
        repeat (9) @(negedge clk) vblank = 0;
      end
      repeat (20 * some) @(negedge clk);
      stop;
      end_screen;
    end
    for (i = 0; i < 20000 && dut.status < 2 && pick != 0; i = i + 1) @(negedge clk);
    if (pick == 0) repeat (50 * some) @(negedge clk);
    if (dut.status < 2) stop;
    for (i = 0; i < 3000 && !(dut.control.held && dut.control.fresh); i = i + 1) @(negedge clk);
  end
endtask

integer rate, expected, first, full = 0, with_commands;
initial begin
  out = $fopen("screens.txt", "w");
  with_commands = $test$plusargs("commands");
  pages = $test$plusargs("pages");
  i = $value$plusargs("screens=%d", screens);
  i = $value$plusargs("irq=%d", irq_at);
  i = $value$plusargs("nmi=%d", nmi_at);
  i = $value$plusargs("pulse=%d", pulse_at);
  i = $value$plusargs("speed=%d", full);
  i = $value$plusargs("both=%d", both_at);
  i = $value$plusargs("stops=%d", seed);
  card = $test$plusargs("card");
  @(negedge dut.reset);
  @(negedge clk);
  if (!$test$plusargs("rates")) screen;           // during the reset of the CPU
  @(negedge clk) dut.cpu.delay_loop = 3;
  @(negedge clk) dut.cpu.delay_loop = 3;
  if ($test$plusargs("rates")) begin
    for (rate = 0; rate < 5; rate = rate + 1) begin
      set_speed(rate);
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
  end else if (seed != 0) begin
    set_speed(5);
    while (n < screens) begin
      stop_from_full_speed;
      screen;
      if (n % 16 == 5) irq_key;
      if (n % 16 == 9) nmi_key;
    end
  end else if (full == 5) begin
    repeat (3000) @(negedge clk);                 // some slow instructions first
    set_speed(5);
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
    force dut.control.due = 0;
    for (i = 0; i < 3000 && !(dut.control.held && dut.control.fresh); i = i + 1) @(negedge clk);
    while (n < screens) begin
      if (dut.control.held && dut.control.fresh) begin
        screen;
        if (n == irq_at) irq_key;
        if (n == nmi_at) nmi_key;
        if (with_commands) commands;
        repeat (300) @(negedge clk);              // the buttons, and a reset
        // One instruction. A stopped CPU gets a step, or runs again.
        if (dut.status >= 2) begin
          if (n % 3 == 0) run; else if (n % 3 == 1) step(1); else step(3);
          repeat (20) @(negedge clk);
        end
        if (dut.control.held && dut.control.fresh && dut.control.running) begin
          release dut.control.due;
          @(posedge dut.start) @(negedge dut.start) force dut.control.due = 0;
        end
      end else begin                              // WAI, STP or no SD card
        screen;
        if (n == pulse_at) irq_key;
        if (n == both_at) begin
          s1 = 1; s2 = 1;
          repeat (CLOCK + 20) @(negedge clk);
          s1 = 0; s2 = 0;
          repeat (300) @(negedge clk);
        end
      end
      for (i = 0; i < 3000 && !(dut.control.held && dut.control.fresh); i = i + 1) @(negedge clk);
    end
  end
  if (longest > LIMIT) fail("the painter needs too much time");
  $fclose(out);
  $display("screens %0d, painter %0d clocks", n, longest);
  if (errors == 0) $display("tb_monitor: ALL TESTS PASSED"); else $display("tb_monitor: FAILED (%0d)", errors);
  $finish;
end
initial begin #2000000000; $display("FAIL: timeout, screen %0d", n); $finish; end
endmodule
