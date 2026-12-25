// The clock of tb_klaus.v in Verilator, 27 MHz. run_cpu_tests.py compiles it.
#include "Vtb_klaus.h"
#include "verilated.h"

int main(int argc, char **argv) {
  VerilatedContext context;
  context.commandArgs(argc, argv);
  Vtb_klaus bench(&context);
  bench.clk = 0;
  bench.eval();
  while (!context.gotFinish()) {
    context.timeInc(18518);             // ps
    bench.clk = !bench.clk;
    bench.eval();
  }
  bench.final();
  return 0;
}
