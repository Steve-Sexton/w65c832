// tb_qa: runs one of qa/*.asm on the core with the real memory_bus.v (ROM,
// RAM, peripherals, sd_card) and an SD card model. ROM is read from rom.txt
// in the current directory (src/rom.v).
//   +pass=<hex>  address of label loop
//   +fail=<hex>  address of label error
// PASS: the CPU fetches from +pass and then drives ioport_0 high (the
// "sta 0x8008" LED write). FAIL: fetch from +fail, BRK/halt, STATE_ERROR or
// timeout.
`timescale 1ns/1ps
module tb_qa;

reg clk = 0;
always #18.518 clk = ~clk;
reg button_reset = 0;

wire ioport_0, sd_sclk, sd_mosi, sd_cs, sd_miso;

w65c832 dut (
  .raw_clk(clk), .button_reset(button_reset), .button_halt(1'b1),
  .button_program_select(1'b1), .button_0(1'b0), .spi_miso_0(1'b1), .spi_miso_1(1'b1),
  .uart_rx_0(1'b1), .irq(1'b0), .nmi(1'b0), .ioport_0(ioport_0),
  .sd_card_clk(sd_sclk), .sd_card_di(sd_mosi), .sd_card_cs(sd_cs), .sd_card_do(sd_miso)
);

sd_card_model #(.IMAGE_FILE("sd_image.txt")) sd (
  .sclk(sd_sclk), .mosi(sd_mosi), .cs_n(sd_cs), .miso(sd_miso));

reg [15:0] pass_pc, fail_pc;
reg passed_loop = 0;
integer cycle = 0, fetches = 0, loop_cycle = 0, k;
always @(posedge clk) cycle <= cycle + 1;

initial begin
  if (!$value$plusargs("pass=%h", pass_pc) || !$value$plusargs("fail=%h", fail_pc)) begin
    $display("tb_qa: FAILED (+pass= / +fail= missing)"); $finish;
  end
  // The FPGA block RAM powers up as 0; qa/test_move.asm checks RAM[2] == 0.
  for (k = 0; k < 4096; k = k + 1) dut.memory_bus_0.ram_0.memory[k] = 8'h00;
  repeat (8) @(posedge clk);
  button_reset = 1;
end

task finish_run(input ok, input [8*80-1:0] why);
  begin
    if (ok) $display("tb_qa: PASS %0s", why);
    else begin
      $display("tb_qa: FAILED %0s", why);
      // jsr error pushed its return address - 1: identifies the failing check.
      $display("INFO: sp=%h return-1=%02x%02x pc=%h A=%h X=%h Y=%h flags=%b state=%0d", dut.sp,
               dut.memory_bus_0.ram_0.memory[(dut.sp + 16'd2) & 16'h0fff],
               dut.memory_bus_0.ram_0.memory[(dut.sp + 16'd1) & 16'h0fff],
               dut.pc, dut.reg_a, dut.reg_x, dut.reg_y, dut.flags, dut.state);
    end
    $display("INFO: %0d clocks, %0d opcode fetches, %0d SD block reads", cycle, fetches, sd.reads);
    $finish;
  end
endtask

// State 2 = STATE_FETCH_OP_0, 62 = STATE_ERROR, 63 = STATE_HALTED.
always @(posedge clk) if (button_reset) begin
  if (dut.cpu_enable && dut.state == 6'd2) begin
    fetches = fetches + 1;
    if (dut.pc == fail_pc) finish_run(0, "reached the error label");
    if (dut.pc == pass_pc && !passed_loop) begin passed_loop = 1; loop_cycle = cycle; end
  end
  if (passed_loop && ioport_0 === 1'b1) finish_run(1, "reached the loop label and drove ioport_0 high");
  if (passed_loop && cycle - loop_cycle > 2000) finish_run(0, "loop label reached but ioport_0 stayed low");
  if (dut.state == 6'd62) finish_run(0, "CPU in STATE_ERROR");
  if (dut.state == 6'd63) finish_run(0, "CPU halted (brk)");
  if (cycle == 20000000) finish_run(0, "timeout");
end

endmodule
