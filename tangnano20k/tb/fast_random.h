// $random as in IEEE 1364 and in Icarus Verilog. The one of Verilator gives other numbers, so a
// bench would do another test than in vvp. fast_build.py puts this file before each model.
#include "verilated.h"
#include <cstring>

static IData random_seed = 0;                    // of $random without an argument

static IData ieee_random(IData &seed) {
  if (seed == 0) seed = 259341593;
  seed = 69069 * seed + 1;
  IData bits = seed >> 9 | 0x3f800000;
  float number;                                 // 1.0 to 2.0
  memcpy(&number, &bits, 4);
  double value = number;
  value += value * 0.00000011920928955078125;
  value = 4294967295.0 * (value - 1.0) - 2147483648.0;
  value = (value + 2147483648.0) / 4294967295.0;
  value = value * 4294967296.0 - 2147483648.0;
  return (IData)(long long)(value >= 0 ? value : value - 1);
}
static IData ieee_random() { return ieee_random(random_seed); }

#define VL_RANDOM_SEEDED_II ieee_random
#define VL_RANDOM_I ieee_random
