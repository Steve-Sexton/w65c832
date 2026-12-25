// The disassembler against the CPU: the length of each opcode in all 13 modes. The CPU is
// held before an instruction (dbg_stop), gets random registers and the mode, runs one
// instruction, and stops at the next one. Its PC and what it pushes must agree with the
// length and the target address of the disassembler. No list of lengths is in this bench.
`timescale 1ns/1ps
module tb_disasm_core;
reg clk = 0, reset_n = 0, stop = 1, irq = 0;
always #1 clk = ~clk;
wire [229:0] dbg;
wire [7:0] mem_data;
wire [15:0] mem_address;
w65c832 cpu(
  .raw_clk(clk), .button_reset(reset_n), .button_halt(1'b1), .button_program_select(1'b1),
  .button_0(1'b1), .sd_card_do(1'b1), .spi_miso_0(1'b1), .spi_miso_1(1'b1), .uart_rx_0(1'b1),
  .irq(irq), .nmi(1'b0), .dbg_stop(stop), .dbg(dbg),
  .dbg_mem_address({ 8'd0, mem_address }), .dbg_mem_data_in(8'd0), .dbg_mem_write(1'b0), .dbg_mem_data_out(mem_data)
);

reg request = 0;
wire done, mem_request;
wire [2:0] length;
wire [159:0] text;
wire [169:0] live = dbg[169:0];
monitor_disasm dut(
  .clk(clk), .request(request), .kind(2'd1), .address({ live[151:144], live[143:128] }), .flags(live[169:160]),
  .done(done), .length(length), .text(text),
  .mem_request(mem_request), .mem_address(mem_address), .mem_grant(mem_request && !dbg[228]), .mem_data(mem_data));

// The bytes that the instruction writes, the last one in 7:0.
reg [31:0] written = 0;
always @(posedge clk) if (dbg[226] && dbg[228]) written <= { written[23:0], dbg[201:194] };

function [23:0] hex(input [47:0] s);     // 6 characters, spaces are 0
  integer i;
  for (i = 5; i >= 0; i = i - 1)
    hex[4 * i +: 4] = s[8 * i +: 8] == 8'h20 ? 0 : s[8 * i + 6] ? s[8 * i +: 4] + 9 : s[8 * i +: 4];
endfunction

integer errors = 0, checked = 0, op, mode, turn, n, waited, jumps = 0, passed = 0, k;
reg [3:0] modes [0:12];                  // E16 E8 M X
reg [15:0] pc, next, after;
reg [23:0] target4, target6;
reg [7:0] opcode, second;
reg bad;
initial begin
  for (n = 0; n < 12; n = n + 1) modes[n] = n;
  modes[12] = 15;
  repeat (10) @(negedge clk);
  reset_n = 1;
  repeat (6) @(negedge clk);
  cpu.delay_loop = 3;
  while (cpu.state != 2) @(negedge clk);
  cpu.memory_bus_0.read_only = 1;
  for (n = 0; n < 65536; n = n + 1) cpu.memory_bus_0.memory[n] = $random;
  for (op = 0; op < 256; op = op + 1)
  for (mode = 0; mode < 13; mode = mode + 1)
  for (turn = 0; turn < 6; turn = turn + 1) begin
    opcode = op;
    pc = turn == 5 ? 16'hfffc + $random % 4 : 16'h4100 + ($random & 16'h1fff);
    for (n = 0; n < 5; n = n + 1) begin
      after = pc + n;
      cpu.memory_bus_0.memory[after] = n == 0 ? op : n == 1 && op == 8'h42 && turn[0] ? 8'hfb : $random;
    end
    // The CPU is held: nothing changes these registers.
    cpu.reg_a = op == 8'h44 || op == 8'h54 ? 0 : $random;
    cpu.reg_x = $random;
    cpu.reg_y = $random;
    cpu.sp = $random;
    cpu.dr = $random;
    cpu.dbr = $random;
    cpu.pbr = 0;
    cpu.pc = pc;
    cpu.flags = $random;
    cpu.flags[10] = 0;
    { cpu.flags[9:8], cpu.flags[5:4] } = modes[mode];
    if (!modes[mode][3]) ; else begin cpu.reg_x[31:16] = 0; cpu.reg_y[31:16] = 0; end
    if (modes[mode][0]) begin cpu.reg_x[31:8] = 0; cpu.reg_y[31:8] = 0; end
    if (mode == 12) cpu.sp[15:8] = 1;
    // WAI ends with an IRQ that is masked.
    if (op == 8'hcb) cpu.flags[2] = 1;
    cpu.irq_masked = 1;
    @(negedge clk) request = 1;
    @(negedge clk) request = 0;
    while (!done) @(negedge clk);
    after = pc + length;
    target4 = hex({ 16'h2020, text[127:96] });
    target6 = hex(text[127:80]);
    irq = op == 8'hcb;
    stop = 0;
    while (cpu.state == 2) @(negedge clk);
    stop = 1;
    waited = 0;
    while (cpu.state != 2 && cpu.state != 63 && waited < 1000) begin @(negedge clk); waited = waited + 1; end
    irq = 0;
    next = cpu.pc;
    bad = waited == 1000;
    case (opcode)
      8'h10, 8'h30, 8'h50, 8'h70, 8'h90, 8'hb0, 8'hd0, 8'hf0: begin
          bad = bad || (next != after && next != target4[15:0]) || length != 2;
          if (next == after) passed = passed + 1; else jumps = jumps + 1;
        end
      8'h80, 8'h82, 8'h4c: bad = bad || next != target4[15:0];
      8'h20: bad = bad || next != target4[15:0] || written[15:0] + 16'd1 != after;
      8'h5c: bad = bad || { cpu.pbr, next } != target6;
      8'h22: bad = bad || { cpu.pbr, next } != target6 || written[15:0] + 16'd1 != after;
      8'hfc: bad = bad || written[15:0] + 16'd1 != after;
      8'h00, 8'h02: bad = bad || written[23:8] != after;
      8'h62: bad = bad || next != after || written[15:0] != target4[15:0];
      // The next address comes from the stack or a pointer: the length cannot be seen.
      8'h40, 8'h60, 8'h6b, 8'h6c, 8'h7c, 8'hdc: checked = checked - 1;
      8'hdb: begin
          bad = bad || cpu.state != 63 || next != after;
          cpu.state = 2;
        end
      default: bad = bad || next != after;
    endcase
    checked = checked + 1;
    if (bad) begin
      errors = errors + 1;
      if (errors <= 5)
        $display("FAIL: opcode %h E16 E8 M X %b at %h: '%s' length %0d, the CPU goes to %h, wrote %h",
                 opcode, modes[mode], pc, text, length, { cpu.pbr, next }, written);
    end
  end
  if (jumps < 100 || passed < 100) begin errors = errors + 1; $display("FAIL: %0d jumps, %0d no jumps", jumps, passed); end
  if (errors == 0) $display("tb_disasm_core: ALL TESTS PASSED, %0d instructions, %0d of the branches jump, %0d do not", checked, jumps, passed);
  else $display("tb_disasm_core: FAILED (%0d)", errors);
  $finish;
end
endmodule
