// The CPU of src/ in Verilator, with 64 KB of flat memory, for check.py. It runs the program,
// asks for interrupts at given clocks, and compares the registers of a task before and after each
// time that the kernel had the CPU. It knows the program only from the addresses that it gets.
//
//   bench memory.txt plan.txt log.txt tasks tasks_end leave round_end rounds limit lcd
//
// plan.txt: one line for each interrupt, "what task clocks". It waits for an event of the task
// (0 its COP, 1 the kernel is at leave: it goes back to it, 2 it has the CPU again, 3 now, 5 it has
// the CPU for the first time after the end of a round, 6 its COP with the byte 3: its run is
// complete), then for the clocks, and then the request comes. what + 10 = NMI. "4 address 0": the request comes in
// the clock in which the CPU is before the instruction there. The request of the IRQ ends when
// the CPU takes it, as in rtl/buttons.v. The run ends "rounds" rounds after the end of the plan.
//
// log.txt: "E clock task kind pc" the kernel gets the CPU (kind 0 to 3 = byte after COP, 4 = IRQ,
// 5 = NMI), "X clock task pc" a task gets it, "U", "C", "D", "T" a byte to the serial port, to the
// color LCD (command, data) and to the text LCD,
// "L" a part of the color LED, "BAD text" an error.
#include "Vw65c832.h"
#include "Vw65c832___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

double sc_time_stamp() { return 0; }
static Vw65c832 *top;
static unsigned bits(int high, int low) {
  unsigned value = 0;
  for (int n = high; n >= low; n--) value = value << 1 | (top->dbg[n >> 5] >> (n & 31) & 1);
  return value;
}
#define MEMORY top->rootp->w65c832__DOT__memory_bus_0__DOT__memory

struct State {
  unsigned a, x, y, s, d, pc, pbr, dbr, flags;      // flags: E16 E8 N V M X D I Z C
  unsigned char page[128], stack[256];
  bool valid;
};
static const unsigned PAGE[3] = { 0x0000, 0x0300, 0x0400 }, STACK[3] = { 0x0200, 0x0400, 0x0500 };

static void take(State &v, int task) {
  v.a = top->dbg[0]; v.x = top->dbg[1]; v.y = top->dbg[2];
  v.s = bits(111, 96); v.d = bits(127, 112); v.pc = bits(143, 128);
  v.pbr = bits(151, 144); v.dbr = bits(159, 152); v.flags = bits(169, 160);
  for (int n = 0; n < 128; n++) v.page[n] = MEMORY[PAGE[task] + n];
  for (int n = 0; n < 256; n++) {
    unsigned address = STACK[task] - 1 - n;
    v.stack[n] = address > v.s && address <= STACK[task] - 1 ? MEMORY[address] : 0;
  }
  v.valid = true;
}

int main(int argc, char **argv) {
  if (argc < 11) return 2;
  top = new Vw65c832;
  FILE *file = fopen(argv[1], "r");
  unsigned address, value;
  for (int n = 0; n < 65536; n++) MEMORY[n] = n * 7 + 0x5a;
  while (fscanf(file, "%x %x", &address, &value) == 2) MEMORY[address] = value;
  for (int n = 0x8000; n < 0x8040; n++) MEMORY[n] = 0;
  fclose(file);
  struct Plan { int what, task; unsigned wait; } p;
  std::vector<Plan> plan;
  file = fopen(argv[2], "r");
  while (fscanf(file, "%d %d %u", &p.what, &p.task, &p.wait) == 3) plan.push_back(p);
  fclose(file);
  FILE *log = fopen(argv[3], "w");
  unsigned tasks[4];
  sscanf(argv[4], "%x,%x,%x", &tasks[0], &tasks[1], &tasks[2]);
  tasks[3] = strtoul(argv[5], 0, 16);
  unsigned leave = strtoul(argv[6], 0, 16), round_end = strtoul(argv[7], 0, 16);
  int rounds = atoi(argv[8]);
  unsigned long long limit = strtoull(argv[9], 0, 10), clock = 0;
  bool lcd = atoi(argv[10]);

  top->button_reset = 0; top->button_halt = 1; top->button_program_select = 1; top->button_0 = 1;
  top->sd_card_do = 1; top->spi_miso_0 = 1; top->spi_miso_1 = 1; top->uart_rx_0 = 1;
  top->irq = 0; top->nmi = 0; top->dbg_stop = 0; top->dbg_mem_write = 0;
  static State saved[3];
  bool kernel = true;
  int now = -1, bad = 0, nmi_left = 0;
  bool round_ended = false;
  size_t next = 0;
  bool armed = false, waits = false;                // the event came; a request waits for the CPU
  long long left = 0;
  int tx0 = 0, tx1 = 0, port = 0;
  while (clock < limit && (rounds > 0 || kernel) && bad < 5) {
    if (clock == 20) top->button_reset = 1;
    top->raw_clk = 0; top->eval();
    // The CPU is before the edge of this clock. Requests come from flip-flops: they change after it.
    int event = -1, event_task = -1, second = -1;     // second: 5 or 6, together with 2 or 0
    bool taken = false;
    if (clock > 20 && bits(223, 218) == 2 && bits(226, 226)) {
      unsigned pc = bits(143, 128);
      int task = pc >= tasks[0] && pc < tasks[3] ? pc < tasks[1] ? 0 : pc < tasks[2] ? 1 : 2 : -1;
      if (!waits && next < plan.size() && plan[next].what == 4 && plan[next].task == (int)pc) {
        top->irq = 1; top->eval();
        waits = true; next++;
      }
      bool nmi = bits(225, 225);
      taken = !nmi && top->irq && !bits(224, 224);
      if (task >= 0) {
        if (kernel) {
          fprintf(log, "X %llu %d %x\n", clock, task, pc);
          if (saved[task].valid) {
            State v;
            memset(&v, 0, sizeof v);
            take(v, task);
            State &w = saved[task];
            if (v.a != w.a || v.x != w.x || v.y != w.y || v.s != w.s || v.d != w.d || v.pc != w.pc || v.pbr != w.pbr ||
                v.dbr != w.dbr || v.flags != w.flags || memcmp(v.page, w.page, 128) || memcmp(v.stack, w.stack, 256)) {
              bad++;
              fprintf(log, "BAD task %d at clock %llu, before and after: A %08x %08x X %08x %08x Y %08x %08x S %04x %04x D %04x %04x "
                      "PC %04x %04x DBR %02x %02x E16 E8 P %03x %03x memory %s\n", task, clock, w.a, v.a, w.x, v.x, w.y, v.y, w.s, v.s,
                      w.d, v.d, w.pc, v.pc, w.dbr, v.dbr, w.flags, v.flags,
                      memcmp(v.page, w.page, 128) || memcmp(v.stack, w.stack, 256) ? "changed" : "same");
            }
          } else
            fprintf(log, "F %d %08x %08x %08x %04x %04x %02x %03x\n", task, top->dbg[0], top->dbg[1], top->dbg[2],
                    bits(111, 96), bits(127, 112), bits(159, 152), bits(169, 160));
          kernel = false;
          event = 2; event_task = task;
          if (round_ended) second = 5;
          round_ended = false;
          now = task;
        } else if (task != now) {
          bad++;
          fprintf(log, "BAD task %d jumps into task %d at clock %llu\n", now, task, clock);
        }
        bool cop = !nmi && !taken && MEMORY[pc] == 0x02;
        if (nmi || taken || cop) {
          memset(&saved[task], 0, sizeof(State));
          take(saved[task], task);
          if (cop) saved[task].pc += 2;
          fprintf(log, "E %llu %d %d %x\n", clock, task, nmi ? 5 : taken ? 4 : MEMORY[pc + 1], pc);
          kernel = true;
          if (cop) { event = 0; event_task = task; }
          if (cop && MEMORY[pc + 1] == 3) second = 6;
        }
      } else {
        if (!kernel) {
          bad++;
          fprintf(log, "BAD task %d jumps to %04x at clock %llu\n", now, pc, clock);
        }
        if (pc == leave) { event = 1; event_task = MEMORY[0x0230] >> 2; }
        if (pc == round_end) round_ended = true;
        if (pc == round_end && next == plan.size() && !waits) rounds--;
      }
    }
    if (clock > 20 && (bits(223, 218) >= 62)) { fprintf(log, "BAD the CPU stopped\n"); break; }
    if (bits(228, 228) && bits(227, 227) && bits(226, 226)) {
      unsigned to = bits(193, 170), data = bits(201, 194);
      if (to > 0xffff) { fprintf(log, "BAD write to %06x\n", to); break; }
      if (to == 0x800b) fprintf(log, "U %02x\n", data);
      if (to >= 0x8014 && to <= 0x8016) fprintf(log, "L %d %02x\n", to - 0x8014, data);
      if (to == 0x8001) tx0 = data;
      if (to == 0x800a) port = data;
      if (to == 0x800e) tx1 = data;
      if (lcd && to == 0x8003 && data & 2 && !(port & 4)) fprintf(log, "%c %02x\n", port & 2 ? 'D' : 'C', tx0);
      if (lcd && to == 0x8010 && data & 2 && !MEMORY[0x8011]) fprintf(log, "T %02x\n", tx1);
    }
    top->raw_clk = 1; top->eval();
    if (taken) { top->irq = 0; waits = false; }
    if (nmi_left && !--nmi_left) { top->nmi = 0; waits = false; }
    // The next interrupt of the plan.
    if (!waits && next < plan.size()) {
      if (!armed && (plan[next].what % 10 == 3 || (plan[next].task == event_task &&
                     (plan[next].what % 10 == event || plan[next].what % 10 == second)))) {
        armed = true;
        left = plan[next].wait;
      }
      if (armed && left-- == 0) {
        if (plan[next].what >= 10) { top->nmi = 1; nmi_left = 4; } else top->irq = 1;
        waits = true; armed = false; next++;
      }
    }
    clock++;
  }
  fprintf(log, "END %llu %d %d\n", clock, (int)next, rounds);
  fclose(log);
  return 0;
}
