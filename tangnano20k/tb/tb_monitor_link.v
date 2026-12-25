// rtl/monitor_link.v alone. The bench is the PC, the program with
// the serial port of the core, the memory with a slow arbiter, and the values for Q and C.
// Each check has the number of its group:
//   1 commands  2 wrong values  3 commands that stop in the middle  4 memory
//   5 memory without a grant  6 text at the full rate  7 bytes to the program
//   8 random bytes
// BIT = 27 and UART = 234 are the real baud rates. 4 and 35 have the same ratio.
`timescale 1ns/1ps
module tb_monitor_link;
parameter SCREEN = 1;
localparam TIMEOUT = 20000;
parameter BIT = 27;
parameter UART = 234;
reg clk = 0;
always #18.518 clk = ~clk;

integer group = 0, errors = 0, i, j, k, n, seed = 1;
reg [8:1] failed = 0;
// +group=n runs only this group. It ends at the 20th error.
task fail(input [400:1] text);
  begin
    errors = errors + 1;
    failed[group] = 1;
    if (errors < 6) $display("FAIL group %0d: %0s (%0t)", group, text, $time);
    if (errors == 20) report;
  end
endtask

// ---- The link ----
reg reset = 0;
reg [229:0] dbg = 0;
wire tx, core_rx, core_tx;
wire cmd_run, cmd_stop, cmd_step, cmd_speed, bp_write, op_write, op_on, sw_write;
wire key_reset, key_irq, key_nmi, page, window_set, mode_system, program_select;
wire [23:0] cmd_count, bp_address, window_address;
wire [2:0] cmd_speed_value, sw_value;
wire [1:0] bp_slot, bp_type;
wire [7:0] op_value, text_byte, mem_data_out;
wire text_valid, mem_request, mem_write, hold_cpu;
wire [15:0] mem_address;
wire [8:0] query_address;
wire [12:0] screen_address;
reg mem_grant;
reg [7:0] mem_data = 0, query_data = 0, screen_data = 0;
wire pc_tx, pc_idle;
monitor_link #(.TIMEOUT (TIMEOUT), .SCREEN (SCREEN), .QUERY_BYTES (300),
               .BIT_CLKS (BIT), .UART_CLKS_PER_BIT (UART)) dut(
  .clk(clk), .reset(reset), .uart_rx(pc_tx), .uart_tx(tx), .dbg(dbg),
  .cmd_run(cmd_run), .cmd_stop(cmd_stop), .cmd_step(cmd_step), .cmd_count(cmd_count),
  .cmd_speed(cmd_speed), .cmd_speed_value(cmd_speed_value), .bp_write(bp_write), .bp_slot(bp_slot),
  .bp_type(bp_type), .bp_address(bp_address), .op_write(op_write), .op_on(op_on), .op_value(op_value),
  .sw_write(sw_write), .sw_value(sw_value), .key_reset(key_reset), .key_irq(key_irq), .key_nmi(key_nmi),
  .page(page), .window_set(window_set), .window_address(window_address), .mode_system(mode_system),
  .program_select(program_select), .core_tx(core_tx), .core_rx(core_rx), .text_valid(text_valid),
  .text_byte(text_byte), .mem_request(mem_request), .mem_address(mem_address), .mem_write(mem_write),
  .mem_data_out(mem_data_out), .mem_grant(mem_grant), .mem_data(mem_data), .hold_cpu(hold_cpu),
  .query_address(query_address), .query_data(query_data), .screen_address(screen_address),
  .screen_data(screen_data)
);

function [7:0] query_value(input [8:0] a); query_value = a[7:0] * 8'd37 ^ { 7'd0, a[8] } ^ 8'h74; endfunction
function [7:0] screen_value(input [12:0] a); screen_value = a[7:0] * 8'd11 ^ a[12:5] ^ 8'h74; endfunction
always @(posedge clk) query_data <= query_value(query_address);
always @(posedge clk) screen_data <= screen_value(screen_address);

// ---- Pulses: count them, and keep the last one ----
integer pulses = 0;
reg [10:0] event_ = 0;
reg [23:0] event_value = 0;
wire [10:0] now = { cmd_run, cmd_stop, cmd_step, cmd_speed, bp_write, op_write, sw_write, key_reset, key_irq, key_nmi, 1'b0 };
always @(posedge clk) if (now != 0) begin
  pulses <= pulses + 1;
  event_ <= now;
  event_value <= cmd_step ? cmd_count : cmd_speed ? cmd_speed_value : bp_write ? bp_address ^ { bp_slot, bp_type, 20'd0 } :
                 op_write ? { op_on, op_value } : sw_write ? sw_value : key_reset ? program_select : 0;
end

// ---- Memory. The read data is right only in the clock after the grant ----
reg [7:0] memory [0:65535];
reg [7:0] model [0:65535];
integer grants = 0;               // 0 always, 1 each 8th clock, 2 blocked for the time of 13 bytes, 3 never
integer clocks = 0;
reg lucky = 0;
always @(posedge clk) begin
  clocks <= clocks + 1;
  lucky <= $random(seed) % 8 == 0;
end
always @* mem_grant = mem_request && (grants == 0 || (grants == 1 && lucky) || (grants == 2 && clocks % (148 * BIT) > 130 * BIT));
integer writes = 0;
always @(posedge clk) begin
  mem_data <= $random(seed);
  if (mem_grant) begin
    if (mem_address[15:14] == 2) fail("the link asks for an I/O address");
    if (mem_write) begin
      memory[mem_address] <= mem_data_out;
      writes <= writes + 1;
      if (!hold_cpu) fail("a write without hold_cpu");
    end else
      mem_data <= memory[mem_address];
  end
  if (mem_write && !mem_request) fail("mem_write without mem_request");
end
integer held = 0;
always @(posedge clk) held <= hold_cpu ? held + 1 : 0;

// ---- The program sends ----
reg [7:0] sent [0:65535];
reg [15:0] sent_in = 0, sent_out = 0, seen = 0;
reg talk = 0, strobe = 0;
reg [7:0] talk_byte = 0;
wire talk_busy;
integer kind = 0;                 // the bytes: 0 random, 1 the letters of the protocol
always @(posedge clk) begin
  strobe <= 0;
  if (talk && !talk_busy && !strobe) begin
    talk_byte = $random(seed);
    if (kind == 1) case (talk_byte[1:0]) 0: talk_byte = "t"; 1: talk_byte = "D"; 2: talk_byte = "K"; 3: talk_byte = "E"; endcase
    strobe <= 1;
    sent[sent_in] <= talk_byte;
    sent_in <= sent_in + 1;
  end
  if (text_valid) begin
    if (text_byte !== sent[seen]) fail("text_byte is wrong");
    seen <= seen + 1;
  end
end

// ---- The serial port of the core, and the program that reads it ----
wire [7:0] core_data;
wire core_ready;
wire is_read = dbg[227] && !dbg[228];
reg  is_read_last = 0;
always @(posedge clk) is_read_last <= is_read;
uart #(.CLKS_PER_BIT (UART)) uart_core(
  .raw_clk(clk), .tx_data(talk_byte), .tx_strobe(strobe), .tx_busy(talk_busy), .tx_pin(core_tx),
  .rx_data(core_data), .rx_ready(core_ready), .rx_ready_clear(is_read && !is_read_last), .rx_pin(core_rx)
);
integer reading = 0;              // 0 not, 1 when a byte is there, 2 at any time, 3 at one clock
integer moment = 0, since = 0;    // reading 3: this clock after the start of a byte
localparam ARRIVAL = 10 * UART - UART / 2;  // the clock of a byte in which rx_ready becomes 1
reg core_ready_last = 0, core_idle_last = 1;
integer pause = 0;
reg [7:0] typed [0:4095];
integer typed_in = 0, typed_out = 0;
always @(posedge clk) begin
  core_ready_last <= core_ready;
  core_idle_last <= uart_core.rx_state == 0;
  since <= uart_core.rx_state == 0 ? 0 : since + 1;
  if (core_ready && !core_ready_last && (since < ARRIVAL - 5 || since > ARRIVAL + 5)) fail("ARRIVAL is wrong");
  if (uart_core.rx_state != 0 && core_idle_last && core_ready) fail("a byte goes out before the last one is read");
  if (is_read && is_read_last) dbg[227] <= 0;
  else if (!is_read) begin
    pause <= pause + 1;
    if (reading == 2 ? $random(seed) % 64 == 0 :
        reading == 3 ? since == moment || (core_ready && pause > 50) :
        reading == 1 && core_ready && pause > 50) begin
      dbg[227:170] <= { 1'b1, 33'd0, 24'h00800c };
      pause <= 0;
    end else if ($random(seed) % 64 == 0) begin           // accesses that are not a read of 0x800C
      dbg[228:170] <= pause[0] ? { 2'b11, 33'd0, 24'h00800c } : { 2'b01, 33'd0, 24'h01800c };
      if (!pause[0]) dbg[227] <= 0;
    end
  end
  if (dbg[228]) dbg[228:227] <= 0;
  if (is_read && !is_read_last && core_ready) begin
    if (core_data !== typed[typed_out]) fail("the program reads a wrong byte");
    typed_out <= typed_out + 1;
  end
end

// ---- The PC ----
reg [7:0] data = 0;
reg start = 0;
wire [7:0] got;
wire got_valid;
serial #(.BIT_CLKS (BIT)) serial_pc(.clk(clk), .rx(tx), .rx_data(got), .rx_valid(got_valid), .tx(pc_tx), .tx_data(data),
                 .tx_start(start), .tx_idle(pc_idle));
reg [7:0] answer [0:8191];
integer answers = 0, want = 0, more = 0, fill = 0, fullest = 0;
reg half = 0, free = 0;           // free: any answer is good
reg [7:0] first;
always @(posedge clk) begin
  if (got_valid) begin
    if (more > 0) begin
      answer[want - more] = got;
      more = more - 1;
      if (more == 0) answers = answers + 1;
    end else if (half) begin
      half = 0;
      if (!free && got !== sent[sent_out]) fail("the PC gets wrong text");
      sent_out = sent_out + 1;
    end else if (got == "t") half = 1;
    else begin
      if (!free && got != "K" && got != "D" && got != "E") fail("a byte outside an answer");
      first = got;
      if (got == "D" && want > 0) more = want;
      else answers = answers + 1;
    end
  end
  fill = dut.text_in - dut.text_out & 2047;
  if (fill > fullest) fullest = fill;
end

task send(input [7:0] value);
  begin
    @(negedge clk) data = value; start = 1;
    @(negedge clk) start = 0;
    @(negedge clk);
    while (!pc_idle) @(negedge clk);
  end
endtask

// Waits for the answer to the command that began when answers was n.
integer patience, quiet;
task finish(input [7:0] expected, input [400:1] text);
  begin
    patience = 0;
    while (answers == n && patience < 600000) begin
      @(negedge clk);
      patience = more > 0 || fill > 0 ? patience : patience + 1;
    end
    if (answers == n) begin
      fail("no answer");
      more = 0;
    end else if (first !== expected) fail(text);
    if (answers > n + 1) fail("more than one answer");
  end
endtask

// A command with up to 5 arguments. The low byte of a goes first.
integer pulses_before;
task ask(input [7:0] letter, input integer count, input [39:0] a, input [7:0] expected);
  begin
    n = answers;
    pulses_before = pulses;
    if (letter != "?" && letter != "Q" && letter != "C" && letter != "G") want = 0;
    send(letter);
    for (i = 0; i < count; i = i + 1) send(a[8 * i +: 8]);
    finish(expected, { "wrong answer to ", letter });
    repeat (3) @(negedge clk);
  end
endtask

task pulse(input [10:0] expected, input [23:0] value);
  if (pulses != pulses_before + (expected != 0) || (expected != 0 && (event_ !== expected || event_value !== value)))
    fail("wrong pulse or value");
endtask

task version;
  begin
    want = 2;
    ask("?", 0, 0, "D");
    if (answer[0] != "M" || answer[1] != (SCREEN ? 8'h11 : 8'h01)) fail("wrong version");
  end
endtask

task query;
  begin
    want = 300;
    ask("Q", 0, 0, "D");
    for (i = 0; i < 300; i = i + 1) if (answer[i] !== query_value(i)) begin fail("Q: wrong data"); i = 300; end
  end
endtask

task screen;
  begin
    want = SCREEN ? 4800 : 0;
    ask("C", 0, 0, "D");
    for (i = 0; i < want; i = i + 1)
      if (answer[i] !== screen_value((i / 2400) * 4096 + (i % 2400) / 80 * 128 + i % 80)) begin fail("C: wrong data"); i = want; end
  end
endtask

// Each byte of a block must be in memory. The model has the same bytes.
function reachable(input integer a, input integer count);
  reachable = a + count <= 32'h8000 || (a >= 32'hc000 && a + count <= 32'h10000);
endfunction
task write_block(input integer a, input integer count);
  begin
    n = answers;
    want = 0;
    send("W"); send(a); send(a >> 8); send(count); send(count >> 8);
    for (i = 0; i < count; i = i + 1) begin
      j = $random(seed);
      if (reachable(a, count)) model[a + i] = j;
      send(j);
    end
    finish(reachable(a, count) ? "K" : "E", "W: wrong answer");
    repeat (3) @(negedge clk);
    if (hold_cpu) fail("hold_cpu stays after W");
  end
endtask
task read_block(input integer a, input integer count);
  begin
    want = count;
    ask("G", 4, a | count << 16, reachable(a, count) && count <= 2048 ? "D" : "E");
    if (first == "D")
      for (i = 0; i < count; i = i + 1) if (answer[i] !== model[a + i]) begin fail("G: wrong data"); i = count; end
  end
endtask
task compare_memory;
  for (i = 0; i < 65536; i = i + 1) if (memory[i] !== model[i]) begin fail("wrong memory"); i = 65536; end
endtask

task type_byte(input [7:0] value, input [7:0] expected);
  begin
    // The PC sends 4 times faster than the program can take the bytes.
    patience = 0;
    while (reading != 0 && typed_in - typed_out > 15 && patience < 100000) begin @(negedge clk); patience = patience + 1; end
    if (expected == "K") begin typed[typed_in] = value; typed_in = typed_in + 1; end
    ask("T", 1, value, expected);
    pulse(0, 0);
  end
endtask
task all_read;
  begin
    patience = 0;
    while (typed_out != typed_in && patience < 100000) begin @(negedge clk); patience = patience + 1; end
    if (typed_out != typed_in) fail("bytes to the program are lost");
  end
endtask
task text_end;                    // the program stops to talk: all of its text must come
  begin
    talk = 0;
    repeat (4000) @(negedge clk);
    patience = 0;
    while (sent_out != sent_in && patience < 200000) begin @(negedge clk); patience = patience + 1; end
    if (sent_out != sent_in || seen != sent_in) fail("text is lost");
  end
endtask

integer only = 0, rounds = 4, g;
task report;
  begin
    if (errors == 0) $display("tb_monitor_link: ALL TESTS PASSED, %0d text bytes, at most %0d of 2048 wait, %0d writes, %0d typed",
                              sent_in, fullest, writes, typed_in);
    else begin
      $write("tb_monitor_link: %0d errors in groups", errors);
      for (g = 1; g < 9; g = g + 1) if (failed[g]) $write(" %0d", g);
      $write("\n");
    end
    $finish;
  end
endtask

initial begin
  for (i = 0; i < 65536; i = i + 1) begin model[i] = $random(seed); memory[i] = model[i]; end
  i = $value$plusargs("group=%d", only);
  i = $value$plusargs("rounds=%d", rounds);         // of group 6
  repeat (50) @(negedge clk);

  if (only == 0 || only == 1) begin group = 1;
  if (program_select !== 1 || mode_system !== 0 || page !== 0 || window_set !== 0) fail("wrong start values");
  version;
  ask("R", 0, 0, "K");                 pulse(1 << 10, 0);
  ask("H", 0, 0, "K");                 pulse(1 << 9, 0);
  ask("S", 4, 32'h00000001, "K");      pulse(1 << 8, 1);
  ask("S", 4, 32'h00c35a96, "K");      pulse(1 << 8, 24'hc35a96);
  for (k = 0; k < 6; k = k + 1) begin
    ask("V", 1, k, "K");               pulse(1 << 7, k);
  end
  for (k = 0; k < 12; k = k + 1) begin
    ask("B", 5, { 24'h123456 + k[23:0], 8'd0 + k[7:0] / 8'd4, 6'd0, k[1:0] }, "K");
    pulse(1 << 6, 24'h123456 + k ^ { k[1:0], 2'd0 + k[3:2], 20'd0 });
    if (bp_slot != k % 4 || bp_type != k / 4 || bp_address != 24'h123456 + k) fail("wrong breakpoint");
  end
  ask("O", 2, 16'h0154, "K");          pulse(1 << 5, 9'h154);
  ask("O", 2, 16'h00a9, "K");          pulse(1 << 5, 9'h0a9);
  for (k = 0; k < 8; k = k + 1) begin
    ask("F", 1, k, "K");               pulse(1 << 4, k);
  end
  ask("X", 1, 0, "K");                 pulse(1 << 3, 0);
  if (program_select) fail("X 0: wrong start");
  ask("X", 1, 1, "K");                 pulse(1 << 3, 1);
  ask("1", 0, 0, "K");                 pulse(1 << 2, 0);
  ask("2", 0, 0, "K");                 pulse(1 << 1, 0);
  ask("P", 1, 1, "K");                 pulse(0, 0); if (page !== 1) fail("P");
  ask("P", 1, 0, "K");                 pulse(0, 0); if (page !== 0) fail("P");
  ask("U", 1, 1, "K");                 pulse(0, 0); if (mode_system !== 1) fail("U");
  ask("U", 1, 0, "K");                 pulse(0, 0); if (mode_system !== 0) fail("U");
  ask("A", 4, 32'hfedcba01, "K");      pulse(0, 0); if (!window_set || window_address != 24'hfedcba) fail("A");
  ask("A", 4, 32'h00020000, "K");      pulse(0, 0); if (window_set || window_address != 24'h000200) fail("A");
  query;
  screen;
  end

  if (only == 0 || only == 2) begin group = 2;
  ask("A", 4, 32'h00020000, "K");
  ask("S", 4, 0, "E");                 pulse(0, 0);
  ask("S", 4, 32'h01000005, "E");      pulse(0, 0);
  ask("V", 1, 6, "E");                 pulse(0, 0);
  ask("V", 1, 8'h82, "E");             pulse(0, 0);
  ask("B", 5, 40'h0040120104, "E");    pulse(0, 0);
  ask("B", 5, 40'h0040120300, "E");    pulse(0, 0);
  ask("O", 2, 16'h0254, "E");          pulse(0, 0);
  ask("F", 1, 8, "E");                 pulse(0, 0);
  ask("X", 1, 2, "E");                 pulse(0, 0);
  ask("P", 1, 2, "E");                 if (page) fail("P 2");
  ask("U", 1, 255, "E");               if (mode_system) fail("U 255");
  ask("A", 4, 32'hfedcba02, "E");      if (window_address != 24'h000200) fail("A 2");
  for (k = 0; k < 256; k = k + 1)
    case (k)
      "?", "X", "R", "H", "S", "V", "B", "O", "F", "A", "P", "U", "W", "G", "T", "1", "2", "Q", "C": ;
      default: begin ask(k, 0, 0, "E"); pulse(0, 0); end
    endcase
  version;
  end

  if (only == 0 || only == 3) begin group = 3;
  for (k = 0; k < 11; k = k + 1)
    case (k)
      0: ask("X", 0, 0, "E");
      1: ask("S", 3, 1, "E");
      2: ask("B", 4, 0, "E");
      3: ask("O", 1, 0, "E");
      4: ask("A", 1, 1, "E");
      5: ask("W", 0, 0, "E");
      6: ask("W", 3, 24'h010200, "E");
      7: ask("W", 4, 32'h00054000, "E");            // no data
      8: ask("W", 4, 32'hffff9000, "E");            // no data, I/O
      9: ask("G", 2, 0, "E");
      10: ask("T", 0, 0, "E");
    endcase
  pulse(0, 0);
  if (hold_cpu) fail("hold_cpu stays");
  // A slow PC: each byte comes just in time.
  n = answers; want = 0; pulses_before = pulses;
  send("V"); repeat (TIMEOUT - 1000) @(negedge clk); send(3);
  finish("K", "V with a pause"); repeat (3) @(negedge clk); pulse(1 << 7, 3);
  n = answers;
  send("W"); send(8'h00); send(8'h02); send(2); send(0);
  repeat (TIMEOUT - 1000) @(negedge clk); send(8'h55);
  repeat (TIMEOUT - 1000) @(negedge clk); send(8'haa);
  model[16'h0200] = 8'h55; model[16'h0201] = 8'haa;
  finish("K", "W with a pause");
  version;
  compare_memory;
  end

  if (only == 0 || only == 4) begin group = 4;
  for (k = 0; k < 3; k = k + 1) begin
    grants = k;
    write_block(16'h0000, 3);       read_block(16'h0000, 3);
    write_block(16'h7ffd, 3);       read_block(16'h7ffd, 3);
    write_block(16'hc000, 3);       read_block(16'hc000, 3);
    write_block(16'hfffd, 3);       read_block(16'hfffd, 3);
    write_block(16'h7fff, 2);       read_block(16'h7fff, 2);      // into I/O
    write_block(16'h7ff0, 17);      read_block(16'h7fff, 2048);
    write_block(16'h8000, 1);       read_block(16'h8000, 1);
    write_block(16'h800c, 4);       read_block(16'h800c, 4);
    write_block(16'hbfff, 1);       read_block(16'hbfff, 1);
    write_block(16'hbfff, 2);       read_block(16'hbfff, 2);
    write_block(16'hffff, 1);       read_block(16'hffff, 1);
    write_block(16'hffff, 2);       read_block(16'hffff, 2);      // past the end
    write_block(16'hc000, 0);       read_block(16'hc000, 0);
    if (k == 0) read_block(16'h0000, 2048);
    if (k == 1) read_block(16'h7000, 2048);
    if (k == 2) read_block(16'hf000, 2048);
    read_block(16'h0000, 2049);     read_block(16'h7000, 16'hffff);
    write_block(16'h1234, 700);     read_block(16'h1200, 800);
    write_block(16'hdff0, 40);      read_block(16'hdff0, 40);
    compare_memory;
  end
  end

  if (only == 0 || only == 5) begin group = 5;
  grants = 3;
  want = 0;
  ask("G", 4, 32'h00054000, "E");
  // The data of a W that cannot write must not become commands.
  pulses_before = pulses;
  n = answers;
  send("W"); send(0); send(2); send(200); send(0);
  for (i = 0; i < 200; i = i + 1) send("R");
  finish("E", "W without a grant");
  repeat (2 * TIMEOUT) @(negedge clk);
  if (pulses != pulses_before) fail("data became a command");
  if (mem_request) fail("mem_request stays");
  if (answers != n + 1) fail("more than one answer to W");
  // The grant stops inside an answer: it is short, and the link goes on.
  grants = 0;
  want = 100;
  n = answers;
  send("G"); send(0); send(8'h40); send(100); send(0);
  patience = 0;
  while (more != 50 && patience < 100000) begin @(negedge clk); patience = patience + 1; end
  grants = 3;
  repeat (2 * TIMEOUT) @(negedge clk);
  if (more == 0) fail("data without a grant");
  more = 0; answers = answers + 1;
  grants = 0;
  version;
  compare_memory;
  end

  if (only == 0 || only == 6) begin group = 6;
  for (k = 0; k < rounds; k = k + 1) begin
    grants = 2 - k % 3;
    kind = !k[0];
    talk = 1;
    repeat (3000 + 777 * k) @(negedge clk);
    version;
    query;
    screen;
    read_block(16'h7000, 2048);
    read_block(16'hf000, 2048);
    screen;
    write_block(16'h4100, 300);
    for (j = 0; j < 40; j = j + 1) begin
      ask("V", 1, 2, "K");
      ask("Z", 0, 0, "E");
    end
    query;
    text_end;
    version;
  end
  grants = 0;
  compare_memory;
  if (fullest > 1800) fail("the text memory is too full");
  end

  if (only == 0 || only == 7) begin group = 7;
  reading = 1;
  for (k = 0; k < 40; k = k + 1) type_byte($random(seed), "K");
  all_read;
  reading = 0;                      // the CPU is stopped
  for (k = 0; k < 17; k = k + 1) type_byte($random(seed), "K");
  repeat (10 * 12 * UART) @(negedge clk);
  type_byte(8'h01, "E");            // 1 in the core and 16 that wait
  if (typed_in != typed_out + 17) fail("the program reads while it is stopped");
  type_byte(8'h02, "E");
  version;
  reading = 1;
  all_read;
  reading = 0;                      // a reset deletes what waits, but not the byte in the core
  for (k = 0; k < 5; k = k + 1) type_byte(8'h40 + k, "K");
  repeat (12 * UART) @(negedge clk);
  reset = 1; repeat (100) @(negedge clk); reset = 0;
  typed_in = typed_in - 4;
  reading = 1;
  all_read;
  reading = 3;                      // reads at each clock next to the end of a byte
  for (k = -12; k <= 12; k = k + 1) begin
    moment = ARRIVAL + k;
    repeat (3) type_byte($random(seed), "K");
    all_read;
  end
  reading = 2;                      // reads at any time
  talk = 1;
  for (k = 0; k < 400; k = k + 1) begin
    type_byte($random(seed), "K");
    if (k % 8 == 7) all_read;
  end
  all_read;
  text_end;
  reading = 1;
  end

  if (only == 0 || only == 8) begin group = 8;
  free = 1;
  reading = 0;
  want = 0;
  for (k = 0; k < 3000; k = k + 1) send($random(seed));
  quiet = 0;
  while (quiet < 3 * TIMEOUT) @(negedge clk) quiet = got_valid ? 0 : quiet + 1;
  more = 0; half = 0; free = 0;
  if (hold_cpu) fail("hold_cpu stays");
  version;
  query;
  end

  report;
end
endmodule
