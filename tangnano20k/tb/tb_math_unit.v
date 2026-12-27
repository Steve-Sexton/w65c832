// Bench of src/math_unit.v. run_math_tb.py writes the file with the records, and compiles this bench
// for two simulators: Verilator is fast, Icarus Verilog shows a signal that nobody set.
//
//   +file=<name>   records of 32 bit numbers, high byte first. The first number of a record has the
//                  kind in bits 31:24 and the count of the numbers after it in bits 23:0
//
// Kind 1: one program. The bench puts words and registers directly into the unit, starts the
//         program, counts the clocks with BUSY = 1, and compares.
//           v[0] start address      v[1] clocks
//           v[2] bit 0 FLAG, 1 ERROR, 2 OVERFLOW, 12:8 RP. Bits 16, 18 and 24: 1 = compare FLAG,
//                OVERFLOW, RP
//           v[3] the registers to compare    v[4] to v[35] registers before    v[36] to v[67] after
//           then blocks: { address, count } and the words
// Kind 2: one access, as the CPU does it: it looks at halt in the 2nd, 4th, 6th ... clock
//           v[0] the clock in which it starts      v[1] { write, address, data }
//           v[2] its clocks up to the end of the wait
//           v[3] clocks more that it stays on. halt must stay 0, and there must be no second effect
//           v[4] bits 15:8 which bits of the byte to compare, 7:0 the byte
//           v[5] not 0: the access ends after this number of clocks, ready or not
// Kind 3: reset. v[0] the clock in which it starts, v[1] its clocks
// Kind 0: the end
//
// It writes each change of irq with its clock. The runner compares them.
`timescale 1ns/1ps
`ifdef VERILATOR
module tb_math_unit(input clk);         // fast_math.cpp makes the clock
`else
module tb_math_unit;
reg clk = 0;
always #5 clk = !clk;
`endif

parameter MUL_CLOCKS = 3;
parameter TIME_BITS = 20;
parameter HALT_REGISTER = 0;

reg        reset = 0, enable = 0, write_enable = 0;
reg  [3:0] address = 0;
reg  [7:0] data_in = 0;
wire [7:0] data_out;
wire       halt, irq;

math_unit #(.MUL_CLOCKS (MUL_CLOCKS), .TIME_BITS (TIME_BITS), .HALT_REGISTER (HALT_REGISTER)) dut (
  .clk (clk), .reset (reset), .enable (enable), .write_enable (write_enable), .address (address),
  .data_in (data_in), .data_out (data_out), .halt (halt), .irq (irq)
);

localparam BEGIN = 0, WAIT = 1, ACCESS = 2, RESET = 3, CLEAR = 4, PAUSE = 5, START = 6, BUSY = 7, COMPARE = 8, FINISH = 9;
integer state = BEGIN;
integer file, kind, count, records = 0, wrong = 0, clock = 0, n = 0, held = 0, got, k, m, place;
reg [31:0] v [0:1023];
reg [31:0] header;
reg [7:0]  stored = 0;                  // as in peripherals.v
reg        finished = 0, irq_last = 0;
reg [8*200:1] name;

task fail(input [8*24:1] what, input [31:0] is, input [31:0] want);
  begin
    wrong = wrong + 1;
    if (wrong <= 5) $display("WRONG record %0d, clock %0d: %0s is %h, not %h", records, clock, what, is, want);
  end
endtask

task check(input [8*24:1] what, input [31:0] is, input [31:0] want);
  if (is !== want) fail(what, is, want);
endtask

task next_record;
  begin
    got = $fread(header, file);
    kind = header[31:24];
    count = header[23:0];
    if (count > 0) got = $fread(v, file, 0, count);
    records = records + 1;
    n = 0;
    held = 0;
    finished = 0;
    state = kind == 1 ? CLEAR : kind == 0 ? FINISH : WAIT;
  end
endtask

// The words of the program in v. used = 0: set them to 0 again.
task put_words(input used);
  begin
`ifndef SYNTHESIS
    for (k = 68; k < count; k = k + 1 + v[k][15:0])
      for (m = 0; m < v[k][15:0]; m = m + 1) begin
        place = (v[k][31:16] + m) % 512;
        dut.code[2 * place]     = used ? v[k + 1 + m][15:0] : 16'd0;
        dut.code[2 * place + 1] = used ? v[k + 1 + m][31:16] : 16'd0;
      end
`endif
  end
endtask

initial begin
  if (!$value$plusargs("file=%s", name)) name = "records.bin";
  file = $fopen(name, "rb");
end

always @(posedge clk) begin
  clock <= clock + 1;
  stored <= enable && !write_enable ? data_out : stored;
  irq_last <= irq;
  if (irq !== irq_last) $display("irq %0d", clock);
  if (halt && !enable) fail("halt without an access", halt, 0);

  if (state == BEGIN) next_record;

  case (state)
    // ---- bus ----
    WAIT: if (clock + 1 >= v[0]) begin
      if (kind == 3) begin
        reset <= 1;
        state = RESET;
      end else begin
        enable <= 1;
        { write_enable, address, data_in } <= v[1][12:0];
        state = ACCESS;
      end
    end
    RESET: begin
      n = n + 1;
      if (n == v[1]) begin
        reset <= 0;
        next_record;
      end
    end
    ACCESS: begin
      n = n + 1;
      if (finished) begin
        held = held + 1;
        check("halt after the effect", halt, 0);
      end else if (v[5] == 0 && n % 2 == 0 && (halt === 0 || n > v[2] + 20)) begin
        finished = 1;
        check("clocks of the access", n, v[2]);
        check("byte", stored & v[4][15:8], v[4][7:0]);
      end
      if (v[5] != 0 ? n == v[5] : finished && held == v[3]) begin
        enable <= 0;
        write_enable <= 0;
        next_record;
      end
    end

    // ---- one program ----
    CLEAR: begin
      put_words(1);
      for (k = 0; k < 32; k = k + 1) dut.registers[k] = v[4 + k];
      enable <= 1;
      write_enable <= 1;
      address <= 4;
      data_in <= 8'h46;
      state = PAUSE;
    end
    PAUSE: begin
      enable <= 0;
      n = n + 1;
      if (n == 2) begin
        enable <= 1;
        address <= v[0][8] ? 11 : 10;
        data_in <= v[0][7:0];
        state = START;
      end
    end
    START: begin
      check("halt at the start", halt, 0);
      enable <= 0;
      write_enable <= 0;
      n = 0;
      state = BUSY;
    end
    BUSY: if (dut.busy === 1 && n < v[1] + 20) n = n + 1;
    else begin
      check("clocks", n, v[1]);
      held = 0;
      state = COMPARE;
    end
    // Not at once: something could still change after the end.
    COMPARE: if (held < 3) held = held + 1;
    else begin
      check("DONE", dut.done, 1);
      check("ERROR", dut.error, v[2][1]);
      if (v[2][16]) check("FLAG", dut.flag, v[2][0]);
      if (v[2][18]) check("OVERFLOW", dut.overflow, v[2][2]);
      if (v[2][24]) check("RP", dut.rp, v[2][12:8]);
      for (k = 0; k < 32; k = k + 1)
        if (v[3][k] && dut.registers[k] !== v[36 + k]) begin
          fail("a register", dut.registers[k], v[36 + k]);
          if (wrong <= 5) $display("      r%0d of the program at %h", k, v[0]);
        end
      put_words(0);
      if (n > v[1]) begin                 // it still runs: only a defect does this
        wrong = wrong + 1000;
        state = FINISH;
      end else
        next_record;
    end
  endcase

  if (state == FINISH || wrong > 1000) begin
    $display("%0d records, %0d wrong", records, wrong);
    $finish;
  end
end

// The path through the multiplier blocks: product can only change when a, b and the sign have not
// changed for MUL_CLOCKS clocks. The simulation has no delay there, so only this check sees it.
reg [63:0] product_last = 0;
reg [64:0] operands_last = 0;
integer age = 0, age_last = 0;
always @(posedge clk) begin
  if (dut.product !== product_last && age < MUL_CLOCKS) fail("age of the operands", age, MUL_CLOCKS);
  age = { dut.with_sign, dut.a, dut.b } === operands_last ? age + 1 : 1;
  operands_last = { dut.with_sign, dut.a, dut.b };
  product_last = dut.product;
end

endmodule
