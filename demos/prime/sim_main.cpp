// The clock and the pins for sim_top.v, for check.py. It reads orders from stdin, one in each line:
//   ram A         keep a copy of the RAM up to A - 1. ram.txt has the first content
//   bit N         clocks for a bit of the serial port
//   at A          print "at A clock" each time the CPU reads the byte at A, the first of an instruction
//   dump A        the same, and also the copy of the RAM
//   pin T S V     at clock T, set the signal S (s1, s2, irq) to V
//   key T V       at clock T, the PC sends the byte V
//   end A N M     stop at read number N of A, when all bytes have left the serial port, or at clock M
// Other output: "tx clock value" for each byte (the clock of its start bit), "rgb clock value" for
// each new color of the LED, "end clock".
#include "Vsim_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <vector>

typedef unsigned long long u64;
double sc_time_stamp() { return 0; }

int main() {
  unsigned ram_size = 0, bit = 1;
  std::map<unsigned, bool> watched;             // address: with a dump
  std::multimap<u64, std::pair<std::string, int>> events;
  unsigned end_address = 0; u64 end_count = 0, max = 0;
  char line[200], name[20], signal[20];
  while (fgets(line, sizeof line, stdin)) {
    u64 a = 0, b = 0, c = 0;
    if (sscanf(line, "pin %llu %19s %llu", &a, signal, &b) == 3) { events.insert({ a, { signal, (int)b } }); continue; }
    if (sscanf(line, "%19s %llu %llu %llu", name, &a, &b, &c) < 2) return 2;
    std::string order = name;
    if (order == "ram") ram_size = a;
    else if (order == "bit") bit = a;
    else if (order == "at" || order == "dump") watched[a] = order == "dump";
    else if (order == "key") events.insert({ a, { "key", (int)b } });
    else if (order == "end") { end_address = a; end_count = b; max = c; }
    else return 2;
  }
  std::vector<unsigned char> ram;
  FILE *file = fopen("ram.txt", "r");
  for (unsigned value; file && fscanf(file, "%x", &value) == 1; ) ram.push_back(value);

  auto *top = new Vsim_top;
  top->reset = 1; top->rx = 1; top->irq_n = 1;
  u64 tx_start = 0, rx_start = 0, quiet = 0, n = 0;
  int tx_value = 0, key = -1;
  bool sending = false, stop = false;
  unsigned rgb = 0;
  for (; n < max; n++) {
    if (n == 8) top->reset = 0;
    for (auto e = events.begin(); e != events.end() && e->first <= n; e = events.erase(e)) {
      const std::string &s = e->second.first;
      int v = e->second.second;
      if (s == "s1") top->s1 = v; else if (s == "s2") top->s2 = v; else if (s == "irq") top->irq_n = !v;
      else { key = v; rx_start = n; }
    }
    if (key >= 0) {
      unsigned at = (n - rx_start) / bit;
      top->rx = at == 0 ? 0 : at <= 8 ? key >> (at - 1) & 1 : 1;
      if (at > 10) key = -1;
    }
    top->clk = 0; top->eval();
    if (top->read) {
      auto found = watched.find(top->address);
      if (found != watched.end()) {
        printf("at %u %llu", found->first, n);
        if (found->second) { putchar(' '); for (unsigned i = 0; i < ram_size; i++) printf("%02x", ram[i]); }
        putchar('\n');
      }
      if (top->address == end_address && end_count && --end_count == 0) stop = true;
    }
    if (top->write && top->write_address < ram.size()) ram[top->write_address] = top->data;
    top->clk = 1; top->eval();
    if (top->rgb != rgb) printf("rgb %llu %06x\n", n, rgb = top->rgb);
    if (sending) {
      quiet = 0;
      u64 t = n - tx_start;
      if (t % bit == bit / 2 && t / bit >= 1 && t / bit <= 8) tx_value |= top->tx << (t / bit - 1);
      if (t == 9 * bit + bit / 2) {
        printf("tx %llu %d\n", tx_start, top->tx ? tx_value : -1);      // -1: no stop bit
        sending = false;
      }
    } else if (!top->tx && n > 100) { sending = true; tx_start = n; tx_value = 0; quiet = 0; }
    else quiet++;
    if (stop && quiet > 3 * bit) break;
  }
  printf("end %llu\n", n);
  return 0;
}
