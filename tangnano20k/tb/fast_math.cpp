// The clock of tb_math_unit.v in Verilator. run_math_tb.py compiles it.
#include "Vtb_math_unit.h"
#include "verilated.h"

int main(int argc, char **argv) {
  VerilatedContext context;
  context.commandArgs(argc, argv);
  Vtb_math_unit bench(&context);
  bench.clk = 0;
  bench.eval();
  while (!context.gotFinish()) {
    context.timeInc(5000);              // ps
    bench.clk = !bench.clk;
    bench.eval();
  }
  bench.final();
  return 0;
}
