// The real CPU with monitor_control.v, buttons.v and monitor_values.v. It does the
// commands of the file script.txt and writes all events to log.txt. run_control_tb.py
// makes the script and checks the log. Here are only stand-ins for the painter, the
// picture and the other users of the second memory port.
//
// Log, one event in each line:
//   A address request        the CPU arrives before an instruction
//   S address kind registers it starts one. kind 0 instruction, 1 IRQ, 2 NMI
//   O opcode, W address data decode, write
//   H status reason address hits instructions   it is stopped
//   C command                as the script says
//   N                        a new test of the script starts with a reset
//   K kind                   an interrupt request, 1 IRQ, 2 NMI
//   T                        a wait took too long
//   Z ...                    counters in memory at the end
//   X text                   a check in this bench failed
//
// +same: another test. monitor_run.v gets the same inputs and must do the same in each
// clock, at all speeds, with resets and interrupts.
`timescale 1ns/1ps
module tb_control;
parameter CLOCK = 2000;

reg clk = 0;
always #1 clk = ~clk;
integer seed = 1;
reg same = 0, card = 0;

// Commands.
reg cmd_run = 0, cmd_stop = 0, cmd_step = 0, cmd_speed = 0, bp_write = 0, op_write = 0, sw_write = 0;
reg key_irq = 0, key_nmi = 0, key_reset = 0;
reg [23:0] a1 = 0, a2 = 0, a3 = 0;

wire [229:0] dbg;
wire stop, full, copy, step, first, paint, irq, nmi, reset, irq_taken, nmi_taken, fetch, start;
wire [2:0] speed, status;
wire [3:0] reason;
wire [19:0] hits;
wire mem_request;
wire [15:0] mem_address;
reg vblank = 0, painting = 0;

// Second memory port: another user has it from time to time. The data is right only in
// the clock after the grant, and only if the CPU did not write on the edge between them.
reg [4:0] grant_wait = 0;
wire mem_grant = mem_request && grant_wait == 0;
reg data_valid = 0;
reg [15:0] other = 0;
wire [7:0] port_data;
wire [7:0] mem_data = data_valid ? port_data : 8'hxx;
always @(posedge clk) begin
  data_valid <= mem_grant && !cpu.early_write;
  other <= $random(seed);
  if (grant_wait != 0) grant_wait <= grant_wait - 1;
  else if (other[2:0] == 0) grant_wait <= other[7:3];
end

monitor_control #(.CLOCK (CLOCK)) control(
  .clk(clk), .reset(reset), .speed(speed), .vblank(vblank), .fetch(fetch), .start(start), .stop(stop),
  .full(full), .copy(copy), .step(step), .first(first), .paint(paint), .painting(painting),
  .cmd_run(cmd_run), .cmd_stop(cmd_stop), .cmd_step(cmd_step), .cmd_count(a1),
  .cmd_speed(cmd_speed), .cmd_speed_value(a1[2:0]),
  .bp_write(bp_write), .bp_slot(a1[1:0]), .bp_type(a2[1:0]), .bp_address(a3),
  .op_write(op_write), .op_on(a1[0]), .op_value(a2[7:0]), .sw_write(sw_write), .sw_value(a1[2:0]),
  .dbg(dbg), .irq(irq),
  .mem_request(mem_request), .mem_address(mem_address), .mem_grant(mem_grant), .mem_data(mem_data),
  .status(status), .reason(reason), .bp_types(), .bp_addresses(), .op_state(), .sw_state(), .hits(hits),
  .irq_taken(irq_taken), .nmi_taken(nmi_taken)
);

buttons #(.CLOCK (100000)) buttons_0(
  .clk(clk), .s1(1'b0), .s2(1'b0), .mode_system(1'b0), .key_irq(key_irq), .key_nmi(key_nmi),
  .key_reset(key_reset), .irq_taken(irq_taken), .irq(irq), .nmi(nmi), .reset(reset),
  .button_0(), .s1_down(), .s2_down(), .irq_waits()
);

wire stop_1, full_1, copy_1, step_1, first_1, paint_1;
monitor_run #(.CLOCK (CLOCK)) run_1(
  .clk(clk), .reset(reset), .speed(speed), .vblank(vblank), .fetch(fetch), .start(start), .stop(stop_1),
  .full(full_1), .copy(copy_1), .step(step_1), .first(first_1), .paint(paint_1), .painting(painting)
);

wire [347:0] digits;
monitor_values values(
  .clk(clk), .reset(reset), .dbg(dbg), .irq(irq), .full(full), .speed(speed), .copy(copy),
  .fetch(fetch), .start(start), .digits(digits), .changed(), .unused(), .facts(),
  .stack(), .window(), .writes(), .write_address()
);

wire sd_do, sd_di, sd_clk, sd_cs;
sd_card_model #(.IMAGE_FILE ("card.txt"), .BLOCKS (168)) sd(.sclk(sd_clk), .mosi(sd_di), .cs_n(sd_cs), .miso(sd_do));

// With +hold, another module holds the CPU too from time to time.
reg holds = 0, hold = 0;
always @(posedge clk) hold <= holds && (hold ? other[4:0] != 0 : other[7:0] == 0);

w65c832 #(.ROM_FILE ("program")) cpu(
  .raw_clk(clk), .button_reset(!reset), .button_halt(1'b1), .button_program_select(1'b1),
  .button_0(1'b1), .sd_card_do(card ? sd_do : 1'b1), .sd_card_di(sd_di), .sd_card_clk(sd_clk),
  .sd_card_cs(sd_cs), .spi_miso_0(1'b1), .spi_miso_1(1'b1), .uart_rx_0(1'b1),
  .irq(irq), .nmi(nmi), .dbg_stop(stop || hold), .dbg(dbg),
  .dbg_mem_address({ 8'd0, mem_grant ? mem_address : other }), .dbg_mem_data_in(8'd0), .dbg_mem_write(1'b0),
  .dbg_mem_data_out(port_data)
);

// The picture and the painter.
integer line = 0, paint_left = 0, paints = 0;
always @(posedge clk) begin
  line <= line == 1700 ? 0 : line + 1;
  vblank <= line < 100;
  if (paint) begin
    painting <= 1;
    paint_left <= 40 + other[7:0];
    paints <= paints + 1;
  end else if (paint_left != 0) paint_left <= paint_left - 1;
  else painting <= 0;
end

// Skip most of the wait after reset. The rest is for the first commands.
always @(negedge clk) if (cpu.state == 1 && cpu.delay_loop > 50) cpu.delay_loop = 50;

// ---- Log ----
integer log, script;
wire at_fetch = cpu.state == 2 && !cpu.mem_bus_reset && !reset;
reg  at_fetch_last = 0, stopped_last = 0, paint_last = 0, stopped_paint = 0;
wire stopped = status >= 2;
wire kind_nmi = cpu.nmi_pending;
wire cpu_starts = at_fetch && cpu.cpu_enable;
integer irq_at = -1, nmi_at = -1, period = 0, clocks = 0, quiet = 0, instructions = 0;
reg arrived = 0, decoded = 0;
integer wake = 0, asleep = 0;       // after so many clocks in WAI, an IRQ
wire any_command = cmd_run | cmd_stop | cmd_step | cmd_speed | bp_write | op_write | sw_write;
wire x_8 = cpu.flags[4] || cpu.flags[9:8] == 3;
wire [31:0] live_x = x_8 ? cpu.reg_x[7:0] : cpu.reg_x;
wire [31:0] live_y = x_8 ? cpu.reg_y[7:0] : cpu.reg_y;

always @(posedge clk) if (!same) begin
  at_fetch_last <= at_fetch;
  stopped_last <= stopped;
  if (at_fetch && !at_fetch_last) $fdisplay(log, "A %h%h %0d", cpu.pbr, cpu.pc, cpu.interrupt_request);
  if (cpu_starts)
    $fdisplay(log, "S %h%h %0d %h %h %h %h %h %h %h", cpu.pbr, cpu.pc,
              cpu.nmi_pending ? 2 : cpu.interrupt_request ? 1 : 0,
              cpu.reg_a, live_x, live_y, cpu.sp, cpu.dr, cpu.dbr, cpu.flags[9:0]);
  if (!reset && cpu.cpu_enable && !cpu.mem_bus_halted) begin
    decoded <= cpu.state == 4;           // WAI stays in this state
    if (cpu.state == 4 && !decoded) $fdisplay(log, "O %h", cpu.instruction);
    if (cpu.mem_write_enable) $fdisplay(log, "W %h %h", cpu.mem_address, cpu.mem_write);
  end
  if (stopped && !stopped_last)
    $fdisplay(log, "H %0d %0d %h%h %h %h", status, reason, cpu.pbr, cpu.pc, control.hits, values.instructions);
  if (cmd_run) $fdisplay(log, "C run");
  if (cmd_stop) $fdisplay(log, "C stop");
  if (cmd_step) $fdisplay(log, "C step %0d", a1);
  if (cmd_speed) $fdisplay(log, "C speed %0d", a1);
  if (bp_write) $fdisplay(log, "C bp %0d %0d %h", a1, a2, a3);
  if (op_write) $fdisplay(log, "C op %0d %h", a1[0], a2[7:0]);
  if (sw_write) $fdisplay(log, "C sw %0d", a1);
  if (key_irq) $fdisplay(log, "K 1");
  if (key_nmi) $fdisplay(log, "K 2");
  if (key_reset) $fdisplay(log, "C reset");
  if (status < 2 && reason != 0) $fdisplay(log, "X reason %0d while the CPU is not stopped", reason);
  if (stopped && start) $fdisplay(log, "X an instruction starts while the status is stopped");

  // A slow or stopped CPU does not start an instruction while the painter works.
  quiet <= any_command || full ? 0 : quiet + 1;
  if (cpu_starts && painting && !full && quiet > 100) $fdisplay(log, "X an instruction starts while the painter works");
  // The screen shows the registers of the stopped CPU.
  paint_last <= paint;
  stopped_paint <= paint && stopped;
  if (paint_last && stopped_paint && !reset && at_fetch &&
      digits[159:0] != { cpu.dbr, cpu.pbr, cpu.pc, cpu.dr, cpu.sp, live_y, live_x, cpu.reg_a } && !cpu_starts && status >= 2)
    $fdisplay(log, "X the screen does not show the registers");

  // Interrupts at a clock of the program.
  key_irq <= 0;
  asleep <= cpu.state == 4 && cpu.instruction == 8'hcb && !reset ? asleep + 1 : 0;
  if (wake != 0 && asleep == wake) key_irq <= 1;
  key_nmi <= 0;
  if (reset) begin arrived <= 0; clocks <= 0; end
  else if (at_fetch || arrived) begin
    arrived <= 1;
    clocks <= clocks + 1;
    if (clocks == irq_at && cpu.state != 63) begin key_irq <= 1; irq_at <= period ? irq_at + period : -1; end
    if (clocks == nmi_at && cpu.state != 63) begin key_nmi <= 1; nmi_at <= period ? nmi_at + period : -1; end
  end
end

// ---- Script ----
reg [63:0] word;
integer got, left, i, n;
reg [31:0] r;

task clocks_pass(input integer count);
  begin repeat (count) @(posedge clk); end
endtask
task pulse(input integer which);
  begin
    case (which)
      0: cmd_run <= 1;    1: cmd_stop <= 1;   2: cmd_step <= 1;   3: cmd_speed <= 1;
      4: bp_write <= 1;   5: op_write <= 1;   6: sw_write <= 1;   7: key_reset <= 1;
    endcase
    @(posedge clk);
    cmd_run <= 0; cmd_stop <= 0; cmd_step <= 0; cmd_speed <= 0; bp_write <= 0; op_write <= 0; sw_write <= 0;
    key_reset <= 0;
    @(posedge clk);
  end
endtask
task until_stopped(input integer limit);     // or the end of the program
  begin
    left = limit;
    @(negedge clk);
    while (!stopped && cpu.state != 63 && left > 0) begin @(negedge clk); left = left - 1; end
    if (left == 0) $fdisplay(log, "T");
    @(posedge clk);
  end
endtask
// Goes on after each stop until the end of the program. count = 0: run. Sometimes it
// waits for a time in which the painter works, but not with fast = 1.
task go(input integer limit, input integer count, input fast);
  begin
    n = limit;
    while (cpu.state != 63 && n > 0) begin
      until_stopped(limit);
      n = left == 0 ? 0 : n - (limit - left) - 1;
      if (cpu.state != 63 && n > 0) begin
        r = $random(seed);
        clocks_pass(r[3:0] == 0 && !fast ? r[14:4] : r[7:4] & r[11:8]);
        a1 <= count;
        pulse(count == 0 ? 0 : 2);
      end
    end
  end
endtask
task random_commands(input integer limit);
  begin
    n = limit;
    while (cpu.state != 63 && n > 0) begin
      r = $random(seed);
      a1 <= r[4] ? 1 : r[7:5] + 1;
      if (r[3:0] < 3) pulse(0);
      else if (r[3:0] < 6) pulse(1);
      else if (r[3:0] < 11) pulse(2);
      else if (r[3:0] < 14) begin a1 <= 3 + r[5:4] % 3; pulse(3); end
      r = $random(seed);
      clocks_pass(r[7:0]);
      n = n - r[7:0] - 2;
    end
    a1 <= 5; pulse(3);
    while (cpu.state != 63 && n > -60000) begin
      if (stopped) pulse(0);
      @(posedge clk); n = n - 1;
    end
    if (cpu.state != 63) $fdisplay(log, "T");
  end
endtask

integer errors = 0, checks = 0;
initial if ($test$plusargs("same")) begin
  same = 1;
  for (i = 0; i < 600; i = i + 1) begin
    r = $random(seed);
    if (r[2:0] == 0) pulse(7);
    if (r[2:0] == 1) key_irq <= 1;
    if (r[2:0] == 2) key_nmi <= 1;
    @(posedge clk);
    key_irq <= 0;
    key_nmi <= 0;
    if (i % 8 == 0) begin a1 <= (i / 8) % 6; pulse(3); end
    clocks_pass(r[15:4]);
  end
  if (errors == 0 && checks > 1000000 && paints > 200) $display("same: ALL TESTS PASSED, %0d clocks, %0d paints", checks, paints);
  else $display("same: FAILED, %0d of %0d clocks differ, %0d paints", errors, checks, paints);
  $finish;
end else begin
  i = $value$plusargs("seed=%d", seed);
  card = $test$plusargs("card");
  holds = $test$plusargs("hold");
  log = $fopen("log.txt", "w");
  script = $fopen("script.txt", "r");
  while (!$feof(script)) begin
    word = "";
    got = $fscanf(script, "%s %h %h %h\n", word, a1, a2, a3);
    case (word)
      "reset": begin
        irq_at = -1; nmi_at = -1; period = 0; wake = 0;
        $fdisplay(log, "N");
        pulse(7);
        clocks_pass(10);
        for (i = 0; i < 2048; i = i + 1) begin
          cpu.memory_bus_0.blocks[0].genblk1.ram_0.memory[i] = 0;
          cpu.memory_bus_0.blocks[1].genblk1.ram_0.memory[i] = 0;
        end
        while (reset) @(posedge clk);
      end
      "keep": begin
        pulse(7);
        while (reset) @(posedge clk);
      end
      "wake": wake = a1;
      "run": pulse(0);
      "stop": pulse(1);
      "step": pulse(2);
      "speed": pulse(3);
      "bp": pulse(4);
      "op": pulse(5);
      "sw": pulse(6);
      "wait": clocks_pass(a1);
      "until": until_stopped(a1);
      "go": go(a1, a2, a3[0]);
      "random": random_commands(a1);
      "irq": begin irq_at = a1; period = a2; end
      "nmi": begin nmi_at = a1; period = a2; end
      "press": begin
        if (a1[0]) irq_at = clocks + 3;
        if (a1[1]) nmi_at = clocks + 3;
        clocks_pass(6);
      end
      "end": begin
        clocks_pass(4);
        $fdisplay(log, "Z %0d %h %h %h %h %h %h %h", cpu.state, cpu.memory_bus_0.blocks[0].genblk1.ram_0.memory[64],
          cpu.memory_bus_0.blocks[0].genblk1.ram_0.memory[72], cpu.reg_a, live_x, live_y, cpu.sp, cpu.flags[9:0]);
      end
      default: if (word != 0) $fdisplay(log, "X unknown command %s", word);
    endcase
  end
  $fclose(log);
  $display("tb_control: script done");
  $finish;
end

always @(negedge clk) if (same) begin
  checks = checks + 1;
  if ({ stop, full, copy, step, first, paint } !== { stop_1, full_1, copy_1, step_1, first_1, paint_1 }) begin
    errors = errors + 1;
    if (errors < 5) $display("FAIL: clock %0d: %b and %b", checks, { stop, full, copy, step, first, paint },
                             { stop_1, full_1, copy_1, step_1, first_1, paint_1 });
  end
end
endmodule
