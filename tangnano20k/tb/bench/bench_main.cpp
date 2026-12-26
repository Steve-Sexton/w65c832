// One program of run.py: the clock, an SD card, the UART and SPI pins, and the counters.
// Arguments: name=value. Output: lines "name value ...".
//   select=1    program select pin: 1 starts from ROM, 0 from the SD card
//   first=A     the count starts at the first bus read from A, or
//   mark=1      at the write of 1 to 0x803f
//   end=A,V     it ends at the write of V to A
//   max=N       clocks before the program has failed
//   bit=N       clocks for a bit of the UART
//   wait=N      bytes that the card sends between the answer and the data token
//   skip=A,B    instructions from A to B - 1 are a wait loop: it counts them alone
//   strict=1    a card that needs its CRC read and 8 pulses with chip select high after each
//               command (SD specification part 1, 7.3.3.2 and 4.4). Without them it is silent
//   trace=1     with the profile: clocks for each instruction address, loads for other caches
// The SD card on the pins works like tb/sd_card_model.v. sd.bin is its content.
#include "Vbench_top.h"
#include "verilated.h"
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>
#include <unordered_map>
#include <vector>

typedef unsigned long long u64;
double sc_time_stamp() { return 0; }

struct Card {
  std::vector<unsigned char> image;
  std::deque<int> answer;                 // DATA marks the bytes of a sector
  enum { DATA = 256 };
  int wait = 2, bits = 0, shift = 255, out = 255, have = 0, idle = 2;
  unsigned char command[6];
  int clk = 0, cs = 1, miso = 1;
  bool strict = false, deaf = false;
  int pulses = 0;                         // with chip select high
  u64 too_early = 0;                      // commands without 8 pulses before them
  u64 reads = 0;

  void byte(int value) {
    if (have == 0 && value >> 6 != 1) return;
    command[have++] = value;
    if (have < 6) return;
    have = 0;
    answer.push_back(255);
    int code = command[0] & 63;
    if (code == 0) answer.push_back(command[5] == 0x95 ? 1 : 9);
    else if (code == 1) { answer.push_back(idle ? 1 : 0); if (idle) idle--; }
    else if (code == 17) {
      size_t at = (size_t)command[1] << 24 | command[2] << 16 | command[3] << 8 | command[4];
      answer.push_back(0);
      for (int n = 0; n < wait; n++) answer.push_back(255);
      answer.push_back(254);
      for (int n = 0; n < 512; n++) answer.push_back(DATA | (at + n < image.size() ? image[at + n] : 255));
      answer.push_back(0x12); answer.push_back(0x34);
      reads++;
    } else answer.push_back(4);
  }
  // The pins after a clock.
  void pins(int new_clk, int mosi, int new_cs) {
    if (new_cs) {
      if (!cs) { bits = have = pulses = 0; answer.clear(); out = 255; miso = 1; }
      if (new_clk && !clk) pulses++;
    } else if (cs) {
      if (pulses < 8) { too_early++; deaf = strict; } else deaf = false;
    } else if (deaf) {
    } else if (new_clk && !clk) {
      shift = (shift << 1 | mosi) & 255;
      if (++bits == 8) { bits = 0; byte(shift); }
    } else if (!new_clk && clk) {
      if (bits == 0) {
        out = answer.empty() ? 255 : answer.front();
        if (!answer.empty()) answer.pop_front();
      }
      miso = out >> (7 - bits) & 1;
    }
    clk = new_clk; cs = new_cs;
  }
  // 0: the card starts, 1: a read command and the wait for its data, 2: data
  int phase() const { return !reads && idle ? 0 : out & DATA ? 2 : 1; }
};

// Sector loads that a reader with n sectors would need for the same reads.
struct Cache {
  int n; bool lru; std::vector<int> pages; u64 loads = 0;
  void read(int page) {
    auto at = std::find(pages.begin(), pages.end(), page);
    if (at != pages.end()) {
      if (lru) { pages.erase(at); pages.push_back(page); }
      return;
    }
    loads++;
    if ((int)pages.size() == n) pages.erase(pages.begin());
    pages.push_back(page);
  }
};

int main(int argc, char **argv) {
  std::unordered_map<std::string, u64> arg;
  int end_address = 0, end_value = 0, skip_from = 0, skip_to = 0;
  for (int i = 1; i < argc; i++) {
    char *value = strchr(argv[i], '=');
    if (!value) return 2;
    *value++ = 0;
    if (!strcmp(argv[i], "end")) {
      char *comma;
      end_address = strtol(value, &comma, 0);
      end_value = strtol(comma + 1, 0, 0);
    } else if (!strcmp(argv[i], "skip")) {
      char *comma;
      skip_from = strtol(value, &comma, 0);
      skip_to = strtol(comma + 1, 0, 0);
    } else arg[argv[i]] = strtoull(value, 0, 0);
  }
  bool trace = arg["trace"];
  Card card;
  card.strict = arg["strict"];
  card.wait = arg.count("wait") ? arg["wait"] : 2;
  if (FILE *file = fopen("sd.bin", "rb")) {
    unsigned char block[4096];
    for (size_t n; (n = fread(block, 1, sizeof block, file)) > 0; ) card.image.insert(card.image.end(), block, block + n);
    fclose(file);
  }
  auto *top = new Vbench_top;
  top->sd_do = 1; top->button_reset = 0; top->program_select = arg.count("select") ? arg["select"] : 1;

  enum { RAM, ROM, IO, SD };
  bool on = false, ended = false, fetch = false;
  u64 clocks = 0, instructions = 0, waiting = 0, used = 0, halt = 0, reads[4] = {}, writes[4] = {}, halts[4] = {}, before = 0;
  u64 started = 0, max = arg["max"], n = 0, spent[3] = {};
  std::vector<int> out, uart, spi;
  std::unordered_map<int, std::pair<u64, u64>> at;
  std::pair<u64, u64> *here = nullptr, first;   // first: the clocks until its address is known
  std::vector<Cache> caches;
  for (int lru = 0; lru < 2; lru++) for (int size : { 1, 2, 3, 4, 8, 16 }) caches.push_back({ size, lru == 1 });
  int bit = arg["bit"], uart_count = 0, uart_bits = 0, spi_clk = 0, spi_bits = 0, spi_count = 0;

  for (; n < max && !ended; n++) {
    if (n == 8) top->button_reset = 1;
    top->sd_do = card.miso;
    top->raw_clk = 0; top->eval();
    // What the CPU and the bus do in this clock.
    int address = top->p_address, to = address < 0x4000 ? RAM : address < 0x8000 ? ROM : address < 0xc000 ? IO : SD;
    bool enable = top->p_enable, step = top->p_step, write = top->p_write;
    if (!on && enable && ((arg.count("first") && !write && address == (int)arg["first"]) ||
                          (step && write && address == 0x803f && top->p_data == 1))) {
      on = true; started = n; before = card.reads; fetch = !write;
      if (!write) { instructions++; here = &first; }   // its first clock was before the read
      else { goto clock; }
    }
    if (on) {
      clocks++;
      if (top->p_first) { instructions++; fetch = true; here = &first; }
      if (here) here->first++;
      if (enable) {
        used++;
        if (top->p_halt) { halt++; halts[write]++; spent[card.phase()]++; if (here) here->second++; }
        if (step) {
          (write ? writes : reads)[to]++;
          if (trace) {
            if (fetch) { here = &at[address]; here->first += first.first; here->second += first.second; first = {}; }
            if (to == SD && !write) for (Cache &c : caches) c.read(address >> 9);
          }
          if (fetch && address >= skip_from && address < skip_to) waiting++;
          fetch = false;
          if (write && address == 0x803e) out.push_back(top->p_data);
          if (write && address == end_address && top->p_data == end_value) ended = true;
        }
      }
    }
clock:
    top->raw_clk = 1; top->eval();
    card.pins(top->sd_clk, top->sd_di, top->sd_cs);
    if (top->spi_clk && !spi_clk) {
      spi_bits = (spi_bits << 1 | top->spi_mosi) & 255;
      if (++spi_count == 8) { spi_count = 0; if (on) spi.push_back(spi_bits); }
    }
    spi_clk = top->spi_clk;
    if (uart_count == 0) uart_count = !top->uart_tx && n > 100;
    else {
      int number = (uart_count - bit / 2) / bit;
      if (uart_count >= bit / 2 && (uart_count - bit / 2) % bit == 0 && number >= 1 && number <= 8)
        uart_bits = uart_bits >> 1 | top->uart_tx << 7;
      if (++uart_count == bit * 9 + bit / 2) { uart.push_back(uart_bits & 255); uart_count = 0; }
    }
  }
  // The bytes that are still on the way out. They do not count.
  for (u64 k = 0; ended && k < (u64)bit * 11 * (arg["drain"] + 1) && bit; k++) {
    top->raw_clk = 0; top->eval(); top->raw_clk = 1; top->eval();
    if (uart_count == 0) uart_count = !top->uart_tx;
    else {
      int number = (uart_count - bit / 2) / bit;
      if (uart_count >= bit / 2 && (uart_count - bit / 2) % bit == 0 && number >= 1 && number <= 8)
        uart_bits = uart_bits >> 1 | top->uart_tx << 7;
      if (++uart_count == bit * 9 + bit / 2) { uart.push_back(uart_bits & 255); uart_count = 0; }
    }
  }
  printf("ended %d\nstarted %llu\nclocks %llu\ninstructions %llu\nbus %llu\nhalt %llu\nhalt_read %llu\nhalt_write %llu\nloads %llu\n",
         ended, started, clocks, instructions, used, halt, halts[0], halts[1], card.reads - before);
  printf("reads %llu %llu %llu %llu\nwrites %llu %llu %llu %llu\n", reads[0], reads[1], reads[2], reads[3],
         writes[0], writes[1], writes[2], writes[3]);
  printf("waiting %llu\ntoo_early %llu\n", waiting, card.too_early);
  printf("phase %llu %llu %llu\n", spent[0], spent[1], spent[2]);
  for (auto part : { std::make_pair("out", &out), std::make_pair("uart", &uart), std::make_pair("spi", &spi) }) {
    printf("%s ", part.first);
    for (int value : *part.second) printf("%02x", value);
    printf("\n");
  }
  if (trace) {
    for (Cache &c : caches) printf("cache %s %d %llu\n", c.lru ? "lru" : "fifo", c.n, c.loads);
    for (auto &p : at) printf("at %06x %llu %llu\n", p.first, p.second.first, p.second.second);
  }
  return 0;
}
