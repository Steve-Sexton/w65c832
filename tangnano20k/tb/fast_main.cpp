// The PC and the screen for the monitor design in Verilator. sim_link.py starts it, with the
// clocks of a bit on the serial port as its argument.
// The commands on stdin are those of tb_monitor_pc.v, and:
//   6            wait for a complete frame, write it to frame.bin (3 bytes for each pixel:
//                blue, green, red) and print a line with its number of pixels
//   7            print the number of clocks since the start
#include "Vmonitor_top.h"
#include "Vmonitor_top__Dpi.h"
#include "Vmonitor_top___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <vector>

#define PIXEL_CLOCK top->rootp->monitor_top__DOT__video_clocks_0__DOT__pixel_clock
#define HCOUNT top->rootp->monitor_top__DOT__text_core_0__DOT__u_timing__DOT__hcount
static const int LIMIT = 4000000;
static int BIT;                                  // LINK_CLKS_PER_BIT of the design
static Vmonitor_top *top;
static unsigned long long clocks = 0, frames = 0;
static std::vector<int> frame, complete;
static std::deque<int> received;
// The picture needs most of the time, and most pictures are never read. So look = false jumps
// over the dots 8 to 1271 of each line: the pixel clock stands still for as long as they take,
// and then goes on at dot 1272, still inside the picture. The ends of the lines, the vertical
// blank and the page change come at the same clocks as without the jump.
static bool look = false;
static const int JUMP_FROM = 8, JUMP_TO = 1272;

double sc_time_stamp() { return 0; }          // Verilator wants it
void pixel(int color) { frame.push_back(color); }
void frame_end() { complete.swap(frame); frame.clear(); frames++; }

static void tick() {
  static int count = 0, bits = 0;               // of the byte that comes in
  static int phase = 0, skip = 0;               // skip: pixel clocks to jump over
  top->clk = 1; top->eval();
  // 64.8 MHz and 27 MHz: 12 pixel clocks in 5 clocks.
  for (phase += 12; phase >= 5; phase -= 5) {
    if (skip) { skip--; continue; }
    PIXEL_CLOCK = 1; top->eval();
    PIXEL_CLOCK = 0; top->clk = 0; top->eval();
    if (!look && HCOUNT == JUMP_FROM) { HCOUNT = JUMP_TO; skip = JUMP_TO - JUMP_FROM; }
  }
  if (top->clk) { top->clk = 0; top->eval(); }
  clocks++;
  if (count == 0) {
    if (!top->uart_tx) count = 1;
  } else {
    int bit = (count - BIT / 2) / BIT;          // 0 = start bit
    if (count >= BIT / 2 && (count - BIT / 2) % BIT == 0 && bit >= 1 && bit <= 8)
      bits = bits >> 1 | top->uart_tx << 7;
    if (++count == BIT * 9 + BIT / 2) { received.push_back(bits & 255); count = 0; }
  }
}

static void send(int byte) {
  for (int bits = byte << 1 | 0x200, i = 0; i < 10; i++, bits >>= 1) {
    top->uart_rx = bits & 1;
    for (int n = 0; n < BIT; n++) tick();
  }
}

int main(int argc, char **argv) {
  int command, number, value;
  BIT = atoi(argv[1]);
  top = new Vmonitor_top;
  top->uart_rx = 1; top->sd_dat0 = 1; top->s1 = 0; top->s2 = 0;
  for (int i = 0; i < 20; i++) tick();
  while (scanf("%d", &command) == 1 && command) {
    if (command < 6 && command != 4 && scanf("%d", &number) != 1) break;
    if (command == 1)
      while (number--) { if (scanf("%d", &value) != 1) return 1; send(value); }
    else if (command == 2) {
      size_t last = received.size();
      for (int wait = 0; received.size() < (size_t)number && wait < LIMIT; wait++) {
        tick();
        if (received.size() != last) { last = received.size(); wait = 0; }
      }
      if (received.size() < (size_t)number) number = received.size();
      printf("%d", number);
      for (; number > 0; number--) { printf(" %02x", received.front()); received.pop_front(); }
      printf("\n");
    } else if (command == 3)
      while (number--) tick();
    else if (command == 4)
      printf("%d\n", (int)received.size());
    else if (command == 5) {
      top->s1 = number & 1; top->s2 = number >> 1 & 1;
    } else if (command == 6) {
      look = true;                              // the second frame from here is complete
      for (unsigned long long end = frames + 2; frames < end; ) tick();
      look = false;
      FILE *file = fopen("frame.bin", "wb");
      for (int color : complete) fwrite(&color, 1, 3, file);
      fclose(file);
      printf("%d\n", (int)complete.size());
    } else if (command == 7)
      printf("%llu\n", clocks);
    fflush(stdout);
  }
  return 0;
}
