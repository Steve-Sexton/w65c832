// tb_buttons_top: src/w65c832_buttons.v with the real core and memory_bus of the iceFUN build.
// check_buttons_top.py runs it. The program counts in RAM. The buttons change at random times,
// not at the clock edge. The core must see them change only at the edge. Reset must start the
// program again, and halt must stop it until the next reset.
`timescale 1ns / 1ps
module tb_buttons_top;

reg clk = 0, reset_n = 1, halt_n = 1;
always #41.5 clk = !clk;

w65c832_buttons dut(
  .raw_clk(clk), .button_reset(reset_n), .button_halt(halt_n), .button_program_select(1'b1), .button_0(1'b1),
  .sd_card_do(1'b1), .spi_miso_0(1'b0), .spi_miso_1(1'b0), .uart_rx_0(1'b1));

wire [5:0] state = dut.core.state;
wire [7:0] count = dut.core.memory_bus_0.ram_0.memory[16];
localparam RESET = 0, WAIT = 1, HALTED = 63;
integer bad = 0, n;
realtime edge_time = -1;
reg [7:0] old;

always @(posedge clk) edge_time = $realtime;
always @(dut.core.button_reset or dut.core.button_halt)
  if ($realtime > 0 && $realtime != edge_time) bad = bad + 1;
// The core waits 12000 clocks after a reset. That is long for a simulation.
always @(negedge clk) if (state == WAIT && dut.core.delay_loop > 4) dut.core.delay_loop = 2;

task runs(input integer wanted);
  begin
    #20000; old = count; #20000;
    if ((count !== old) !== wanted[0]) begin
      bad = bad + 1; $display("round %0d: the program %s", n, wanted ? "does not run" : "runs"); end
  end
endtask

initial begin
  dut.core.memory_bus_0.ram_0.memory[16] = 0;
  runs(1);
  for (n = 0; n < 40; n = n + 1) begin
    #($urandom_range(20000)) if (n[0]) halt_n = 0; else reset_n = 0;
    #(1000 + $urandom_range(3000)) halt_n = 1; reset_n = 1;
    if (n[0]) begin
      runs(0);
      if (state !== HALTED) begin bad = bad + 1; $display("round %0d: state %0d, not halted", n, state); end
      #($urandom_range(300)) reset_n = 0; #(500 + $urandom_range(300)) reset_n = 1;
    end
    runs(1);
  end
  $display("%s: 40 presses, %0d errors", bad == 0 ? "PASS" : "FAIL", bad);
  $finish;
end

endmodule
