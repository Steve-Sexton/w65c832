// Runs the same random programs on two CPUs and compares what a program can see.
//   compare <seed> <first case> <cases> [most differences] [-v]
// run.py starts it and reads its output:
//   D text       a difference (more lines follow, each starts with a space)
//   O op mode n  instructions that ran (old CPU)
//   S name n     other counts
//
// One case: the start registers, a program, handlers and a plan of interrupts, all made from
// the seed and the case number. Each CPU runs it alone, with its own memory. Then the two lists
// that they leave are compared: the registers at the start of each instruction, and the accesses
// with an effect. The clocks are not compared.
#include "Vold.h"
#include "Vold___024root.h"
#include "Vnew.h"
#include "Vnew___024root.h"
#include "verilated.h"
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>
typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32; typedef uint64_t u64;

double sc_time_stamp() { return 0; }
static bool verbose = false;
static u64 mix(u64 x) { x ^= x >> 30; x *= 0xBF58476D1CE4E5B9ull; x ^= x >> 27; x *= 0x94D049BB133111EBull; return x ^ (x >> 31); }
struct Random {
  u64 s;
  u32 operator()() { s += 0x9E3779B97F4A7C15ull; return (u32)(mix(s) >> 16); }
  u32 operator()(u32 n) { return (*this)() % n; }
  bool one_in(u32 n) { return (*this)(n) == 0; }
  template <size_t N> u32 pick(const u32 (&list)[N]) { return list[(*this)(N)]; }
};
static std::map<std::string, u64> stat;
static u64 ran[256][13], ran_xfe[13];

// ------------------------------------------------------------------------- a case
enum { IRQ = 1, NMI = 2 };
// The interrupt line goes up in instruction `at` (0 = the first; -1 = before the first): right
// after its start, or with writes > 0 at the first read after that many writes since its start.
struct Event { int at, writes, lines, length; };
struct Case {
  u64 seed; long n;
  u32 a, x, y; u16 pc, s, d, flags; u8 dbr, pbr;
  int length;               // instructions
  unsigned effects;         // or this many accesses with an effect
  bool reset, select, reset_nmi;
  int wake;                 // what wakes a CPU that sleeps
  std::vector<Event> events;
  std::vector<std::pair<u32, u8>> memory;   // all other bytes come from a hash of the address
};
static bool is_io(u32 a) { return a >= 0x8000 && a < 0xc000; }

static int length_of(int op, int m, int x) {    // m, x: bytes of A and X
  switch (op) {
    case 0x20: case 0x62: case 0x82: case 0xf4: return 3;
    case 0x40: case 0x60: return 1;
    case 0x22: case 0x5c: return 4;
    case 0xa0: case 0xc0: case 0xe0: case 0xa2: return 1 + x;
    case 0x44: case 0x54: return x == 4 ? 1 : 3;
  }
  switch (op & 0x1f) {
    case 0x08: case 0x0a: case 0x0b: case 0x18: case 0x1a: case 0x1b: return 1;
    case 0x09: return 1 + m;
    case 0x0c: case 0x0d: case 0x0e: case 0x19: case 0x1c: case 0x1d: case 0x1e: return 3;
    case 0x0f: case 0x1f: return 4;
  }
  return 2;
}
static int size_m(int f) { return (f & 0x300) == 0x300 || (f & 0x20) ? 1 : (f & 0x300) == 0x100 ? 4 : 2; }
static int size_x(int f) { return (f & 0x300) == 0x300 || (f & 0x10) ? 1 : (f & 0x200) ? 2 : 4; }
static int mode_of(int f) { return (f & 0x300) == 0x300 ? 12 : (f >> 8 & 3) * 4 + (f >> 4 & 3); }
static const int mode_flags[13] = {0x000, 0x010, 0x020, 0x030, 0x100, 0x110, 0x120, 0x130, 0x200, 0x210, 0x220, 0x230, 0x330};
static const u32 edges[] = {0, 1, 2, 3, 0x7f, 0x80, 0xfe, 0xff, 0x100, 0x1ff, 0x7fff, 0x8000, 0x800c, 0x8001, 0xff00, 0xfffd,
                            0xfffe, 0xffff, 0x10000, 0x7fffffff, 0x80000000, 0xffff0000, 0xfffffffe, 0xffffffff};
static const u32 bytes[] = {0, 1, 2, 0x7f, 0x80, 0x99, 0xfb, 0xfe, 0xff};
static const u32 io_registers[] = {0x00, 0x08, 0x0b, 0x0c, 0x0c, 0x0c, 0x0d, 0x20, 0x3f};

// A program of about `size` bytes at c.pbr:pc. first: its first opcode, or -1.
static void program(Case& c, Random& r, u16 pc, int size, int first) {
  u16 start = pc;
  int f = c.flags;
  auto put = [&](u32 v) { c.memory.emplace_back((u32)c.pbr << 16 | pc++, (u8)v); };
  while ((u16)(pc - start) < size) {
    int op = first >= 0 ? first : r(256);
    if (first < 0 && op == 0xdb && !r.one_in(4)) op = 0xea;      // STP ends the case: not too many
    first = -1;
    int m = size_m(f), x = size_x(f), n = length_of(op, m, x);
    put(op);
    u32 v = r();
    for (int i = 0; i < 32; i += 8) if (r(2)) v = (v & ~(0xffu << i)) | r.pick(bytes) << i;
    int low = op & 0x1f;
    if (op == 0x42) v = r(2) ? 0xfb : v;
    else if (low == 0x10 || op == 0x80) { if (r(4)) v = r(12); }
    else if (op == 0x82) { if (r(4)) v = r(24); }
    else if (op == 0x20 || op == 0x4c || op == 0x22 || op == 0x5c) { if (r(4)) v = (u32)c.pbr << 16 | (u16)(start + r(size)); }
    else if (n >= 3 && low != 9 && op != 0xf4 && op != 0x62) {   // an address
      if (r.one_in(3)) v = 0x8000 | r.pick(io_registers) | (r.one_in(8) ? 0x40 : 0);
      else if (r.one_in(4)) v = (v & 0xff0000) | (0xfffc + r(4));
    }
    if (op == 0xc2) f &= ~(v & 0x30); else if (op == 0xe2) f |= v & 0x30;
    if ((f & 0x300) == 0x300) f |= 0x30;
    for (int i = 1; i < n; i++, v >>= 8) put(v);
  }
}

static Case make_case(u64 seed, long n) {
  Case c; Random r{mix(seed * 1000003 + (u64)n)};
  auto value = [&] { return r(3) ? r() : r.pick(edges) + (r.one_in(4) ? r(4) - 2 : 0); };
  c.seed = r() | (u64)r() << 32; c.n = n;
  bool single = n % 2 == 0;               // each opcode in each mode in turn, then a few more instructions
  c.reset = n % 4096 == 4095;
  int first = single ? n / 2 % 256 : -1;
  int mode = single ? n / 512 % 13 : r(13);
  if (c.reset) mode = 12;
  bool move = first == 0x44 || first == 0x54;
  c.flags = mode_flags[mode] | (r() & 0xcb) | (r(4) ? 0 : 4);
  c.a = value(); c.x = value(); c.y = value();
  if (move ? r(4) : r.one_in(4)) c.a = (r(2) ? c.a & 0xffff0000 : 0) | r(6);
  if (size_x(c.flags) == 1) { c.x &= 0xff; c.y &= 0xff; }
  if (size_x(c.flags) == 2) { c.x &= 0xffff; c.y &= 0xffff; }
  c.s = value(); c.d = value();
  if (r(2)) c.d &= 0xff00;
  if (r.one_in(6)) c.d = 0x8000 - r(0x60);          // the direct page reaches the I/O registers
  if (r.one_in(12)) c.s = 0x8000 | r(0x40);         // and the stack
  if (mode == 12) c.s = 0x100 | (c.s & 0xff);
  c.dbr = r(2) ? 0 : r.one_in(3) ? 0xff : r();
  c.pbr = r(2) ? 0 : r.one_in(4) ? 0xff : r();
  c.pc = r.one_in(6) ? 0xffc0 + r(0x40) : r();
  c.select = r(2);
  c.reset_nmi = r(2);
  if (c.reset) {
    c.flags = 0x334; c.a = c.x = c.y = 0; c.s = 0x1ff; c.d = 0; c.dbr = c.pbr = 0;
    c.pc = c.select ? 0x4000 : 0xc000;
  }
  if (is_io((u32)c.pbr << 16 | c.pc)) c.pc ^= 0x8000;
  c.length = single ? 1 + r(3) : 4 + r(40);
  c.effects = 24 + r(60);
  c.wake = r(2) ? IRQ : NMI;

  // The vectors 0xffd4 to 0xffff go to 3 handlers in bank 0.
  u16 handler[3];
  for (int i = 0; i < 3; i++) {
    static const u32 simple[] = {0xe8, 0xca, 0xc8, 0x88, 0x1a, 0x3a, 0xea, 0x18, 0x38, 0x58, 0x58, 0x78, 0xb8, 0xf8, 0xd8, 0x48,
                                 0x68, 0xda, 0xfa, 0x08, 0x28, 0xeb, 0x8b, 0xab, 0x0b, 0x2b, 0x4b, 0x9b, 0xbb, 0x3b, 0x7b, 0xcb};
    u16 at = handler[i] = 0x5000 + i * 0x800 + r(0x700);
    auto put = [&](u32 v) { c.memory.emplace_back(at++, (u8)v); };
    for (int k = r(5); k > 0; k--) {
      u32 kind = r(12);
      if (kind == 0) { put(0xad); put(0x0c); put(0x80); }        // lda 0x800c
      else if (kind == 1) { put(0x8d); put(0x0b); put(0x80); }   // sta 0x800b
      else if (kind == 2) { put(r(2) ? 0xe2 : 0xc2); put(r()); } // sep, rep
      else put(r.pick(simple));
    }
    put(0x40);
  }
  for (u32 v = 0xffd4; v < 0xffff; v += 2)
    if (r(16)) { u16 h = handler[r(3)]; c.memory.emplace_back(v, (u8)h); c.memory.emplace_back(v + 1, h >> 8); }
  program(c, r, c.pc, single ? 8 : 24 + r(60), first);

  int events = single ? r(5) < 2 : r(4);
  if (events && r(5)) c.flags &= ~4;
  if (c.reset) c.flags |= 4;
  for (int i = 0; i < events; i++) {
    Event e;
    e.at = single ? 0 : r(c.length);
    e.writes = r(3) ? 0 : 1 + r(move ? 6 : 4);
    e.lines = r.one_in(6) ? IRQ | NMI : r(2) ? IRQ : NMI;
    e.length = 1 + r(6);
    if (r.one_in(12) && !c.reset) { e.at = -1; e.writes = 0; e.lines = IRQ; }
    c.events.push_back(e);
  }
  return c;
}

// ------------------------------------------------------------------------- what a run leaves
struct Sample {             // the registers at the start of an instruction, or while the CPU sleeps
  u32 a, x, y; u16 pc, s, d, flags; u8 dbr, pbr, op; char kind; u32 effects;
  bool operator==(const Sample& o) const {
    return a == o.a && x == o.x && y == o.y && pc == o.pc && s == o.s && d == o.d && flags == o.flags && dbr == o.dbr &&
           pbr == o.pbr && op == o.op && kind == o.kind;
  }
};
struct Effect {             // W a write, R a read of the I/O area
  char kind; u32 address; u8 value;
  bool operator==(const Effect& o) const { return kind == o.kind && address == o.address && value == o.value; }
};
struct Trace { std::vector<Sample> samples; std::vector<Effect> effects; std::string end, bus_error; };

// ------------------------------------------------------------------------- one CPU with its memory
template <class Model, class Root> struct Machine {
  Model m;
  explicit Machine(const char* name) : m(name) {}
  std::vector<std::string> stills;    // the whole CPU after a few programs, see warm_up
  // Memory: a table for the bytes that differ from the hash.
  struct Slot { u32 run, address; u8 value; };
  std::vector<Slot> table = std::vector<Slot>(1 << 12);
  u32 run = 0;
  const Case* c = nullptr;
  u32 io_reads = 0;

  Slot& slot(u32 a) {
    u32 h = (a * 2654435761u) >> 20;
    while (table[h].run == run && table[h].address != a) h = (h + 1) & 4095;
    return table[h];
  }
  u8 get(u32 a) {
    Slot& s = slot(a);
    if (s.run == run) return s.value;
    u64 x = mix(c->seed ^ a);
    return (x >> 40 & 3) ? (u8)x : (u8)bytes[(x >> 8) % 9];
  }
  void put(u32 a, u8 v) { Slot& s = slot(a); s.run = run; s.address = a; s.value = v; }

  // ---- the bus. A read can give data at three times:
  //   fast part   (only for a CPU with the early ports) in the first clock of the access, from early_address
  //   slow part   in the second clock
  //   SD card     bus_halt is 0 in the first clock, then 1 for some clocks. The data comes when it goes to 0
  // In each other clock the CPU gets a wrong byte. A write counts one time, in its first clock. In a fast
  // part, early_write puts it in the memory.
  Random bus; int fast_plan, card_plan;    // 0 none, 1 all, 2 mixed
  bool moved = true;                       // the last edge moved the CPU
  bool was_write = false, checked = false; // early_write before the last edge
  u32 was_address = 0; u8 was_data = 0;
  u8 value = 0; int wait = 0;
  Trace* t = nullptr;

  bool is_fast(u32 a) {
    if (!m.early || is_io(a) || fast_plan == 0) return false;
    return fast_plan == 1 || (mix(c->seed + (a >> 8)) & 1);
  }
  void bus_error(const char* text, u32 a, u32 b) {
    char line[200];
    if (!t->bus_error.empty()) return;
    snprintf(line, sizeof line, "%s: %06x, %06x, before instruction %d", text, a, b, (int)t->samples.size());
    t->bus_error = line;
  }
  bool first_clock() { return m.enable && moved; }

  // One raw_clk. inputs() sets the interrupt lines after the edge.
  template <class F> void clock(F inputs) {
    bool step = m.o_step && !m.halt;
    bool early_write = m.early && m.early_write;
    u32 early_address = m.early_address; u8 early_data = m.early_data_in;
    if (early_write && is_fast(early_address)) put(early_address, early_data);
    m.raw_clk = 1; m.eval();
    moved = step;
    if (m.early && checked) {
      if (m.address != early_address) bus_error("early_address is not the next address (early, address)", early_address, m.address);
      if (early_write && !(m.enable && m.write && moved && m.data_in == early_data))
        bus_error("early_write without a write (address, data)", early_address, early_data);
      if (!early_write && m.enable && m.write && moved) bus_error("a write without early_write (address, data)", m.address, m.data_in);
    }
    m.fast = m.halt = 0;
    u8 data = (u8)(bus() | 1);
    if (is_fast(m.address)) {
      m.fast = 1;
      if (m.enable && !m.write) { value = get(early_address); data = value; stat_fast++; }
    } else if (first_clock()) {
      wait = !is_io(m.address) && (card_plan == 1 || (card_plan == 2 && bus.one_in(3))) ? 1 + bus(bus.one_in(8) ? 20 : 3) : 0;
      if (wait) stat_card++;
      if (m.write) { if (!is_io(m.address)) put(m.address, m.data_in); }
      else {
        value = is_io(m.address) ? (u8)mix(c->seed ^ ((u64)++io_reads << 32) ^ m.address) : get(m.address);
        data = value ^ (u8)(1 + bus(255));
      }
    } else if (m.enable) {
      if (wait) { wait--; m.halt = 1; if (!m.write) data = value ^ (u8)(1 + bus(255)); }
      else if (!m.write) data = value;
    }
    m.data_out = data;
    inputs();
    m.raw_clk = 0; m.eval();
  }
  void clock() { clock([] {}); }
  u64 stat_fast = 0, stat_card = 0, clocks = 0;

  void restore(const std::string& still) { memcpy((void*)m.rootp, still.data(), sizeof(Root)); }

  void press_reset() {
    m.reset = 1; m.irq = 0;
    for (int i = 0; i < 4; i++) { m.nmi = c->reset_nmi && i == 1; clock(); }
    m.reset = m.nmi = 0;
    clock();
  }

  Sample sample(char kind) {
    Sample s;
    s.a = m.o_a; s.x = m.o_x; s.y = m.o_y; s.s = m.o_s; s.d = m.o_d; s.flags = m.o_flags; s.dbr = m.o_dbr; s.pbr = m.o_pbr;
    s.pc = kind == 'I' ? m.o_pc : 0;      // no program can see PC of a CPU that sleeps
    s.op = kind == 'I' ? get((u32)s.pbr << 16 | s.pc) : 0;
    s.kind = kind; s.effects = t->effects.size();
    return s;
  }

  // count: also count what ran (for the old CPU)
  Trace go(const Case& one, int which, bool count) {
    Trace trace; t = &trace; c = &one; run++; io_reads = 0; clocks = 0;
    if (!stills.empty()) restore(stills[c->n % stills.size()]);
    for (auto& b : c->memory) put(b.first, b.second);
    bus.s = c->seed * 3 + which;
    fast_plan = bus(3); card_plan = bus(4) & 3; if (card_plan == 3) card_plan = 0;
    checked = false; wait = 0; moved = true;
    m.irq = m.nmi = m.reset = m.halt = 0; m.select = c->select;
    if (c->reset) press_reset();
    else {
      m.i_pc = c->pc; m.i_pbr = c->pbr; m.i_a = c->a; m.i_x = c->x; m.i_y = c->y; m.i_s = c->s; m.i_d = c->d;
      m.i_dbr = c->dbr; m.i_flags = c->flags;
      m.load = 1; m.eval(); m.load = 0; m.eval();
      checked = true;
    }

    int instruction = -1, writes = 0, irq_left = 0, nmi_left = 0, quiet = 0, asleep = 0;
    bool read_seen = false, wrote = false;   // a read since the last write; the last access was a write
    // The lines of `fire` go up at the end of the clock. IRQ stays for `length` starts of an instruction,
    // NMI for one clock or for 2 starts.
    int fire = 0;
    auto raise = [&](int lines, int length) {
      fire |= lines;
      if (lines & IRQ) irq_left = length;
      if (lines & NMI) nmi_left = length > 3 ? 2 : 0;
    };
    for (auto& e : c->events) if (e.at < 0) { raise(e.lines, e.length); m.irq = 1; }
    m.eval();
    int limit = c->reset ? 12000 + 100 : 0;
    for (clocks = 0; ; clocks++) {
      if (clocks > 40000) { trace.end = "no end after 40000 clocks"; break; }
      // An access that starts in this clock.
      fire = 0;
      if (first_clock()) {
        quiet = 0;
        u32 a = m.address;
        if (m.write) {
          trace.effects.push_back({'W', a, m.data_in});
          writes++; read_seen = false; wrote = true;
          if (count && is_io(a)) stat["I/O writes"]++;
        } else {
          if (is_io(a)) { trace.effects.push_back({'R', a, value}); if (count) stat["I/O reads"]++; }
          if (!read_seen && writes)
            for (auto& e : c->events) if (e.at == instruction && e.writes == writes) raise(e.lines, e.length);
          if (count && wrote) count_entry(a, trace);
          read_seen = true; wrote = false;
        }
        if (trace.effects.size() >= c->effects) { trace.end = "effects"; break; }
      }
      bool irq_ends = false, nmi_ends = false;
      if (m.o_start && !m.halt) {
        checked = true; limit = 0; quiet = asleep = 0;
        if (count && !trace.samples.empty()) count_instruction(trace.samples.back());
        trace.samples.push_back(sample('I'));
        const Sample& s = trace.samples.back();
        instruction++; writes = 0; read_seen = false;
        if (instruction == c->length) { trace.end = "length"; break; }
        if (s.pbr == 0 && s.pc >= 0x7ff0 && s.pc < 0xc000) { trace.end = "program in the I/O area"; break; }
        // Slow memory: the read of an opcode is one clock before the start. Fast memory: the same clock.
        // So a line that the read lets go up already counts this start.
        if (irq_left && --irq_left == 0) { irq_ends = true; fire &= ~IRQ; }
        if (nmi_left && --nmi_left == 0) { nmi_ends = true; fire &= ~NMI; }
        for (auto& e : c->events) if (e.at == instruction && !e.writes) raise(e.lines, e.length);
      }
      if (m.halt || limit) { if (limit) limit--; }
      else if (++quiet > 64) {
        // No access for a long time: WAI or STP, or a CPU that hangs.
        quiet = 0;
        trace.samples.push_back(sample('Q'));
        if (++asleep == 3) {
          trace.end = "stopped";
          if (count) { stat["CPU stopped (STP)"]++; for (size_t i = trace.samples.size(); i--;) if (trace.samples[i].kind == 'I') { count_instruction(trace.samples[i]); break; } }
          break;
        }
        if (count && asleep == 1) stat["CPU slept (WAI or STP)"]++;
        raise(asleep == 1 ? c->wake : IRQ | NMI, 2);
      }
      bool pulse = m.nmi && !nmi_left;      // a short one ends after one clock
      clock([&] {
        if (irq_ends) m.irq = 0;
        if (nmi_ends || pulse) m.nmi = 0;
        if (fire & IRQ) m.irq = 1;
        if (fire & NMI) m.nmi = 1;
      });
    }
    m.irq = m.nmi = 0;
    if (count) { stat["samples of the registers"] += trace.samples.size(); stat["writes and I/O reads"] += trace.effects.size(); if (c->reset) stat["resets"]++; }
    return trace;
  }

  void count_instruction(const Sample& s) {
    if (s.kind != 'I') return;
    ran[s.op][mode_of(s.flags)]++;
    if (s.op == 0x42 && get((u32)s.pbr << 16 | (u16)(s.pc + 1)) == 0xfb) ran_xfe[mode_of(s.flags)]++;
  }
  // The first read after a write: the low byte of a vector? Then this is an interrupt.
  void count_entry(u32 a, const Trace& trace) {
    static const struct { u32 a; const char* name; } vectors[] = {
      {0xfffe, "IRQ 6502"}, {0xffee, "IRQ 65816"}, {0xffde, "IRQ 65832"}, {0xfffa, "NMI 6502"}, {0xffea, "NMI 65816"}, {0xffda, "NMI 65832"}};
    size_t n = trace.effects.size();
    const Sample* s = nullptr;
    for (size_t i = trace.samples.size(); i-- && !s;) if (trace.samples[i].kind == 'I') s = &trace.samples[i];
    if (n < 3 || (a == 0xfffe && s && s->op == 0)) return;
    for (auto& v : vectors) if (v.a == a) {
      stat[v.name]++;
      u16 back = trace.effects[n - 2].value | trace.effects[n - 3].value << 8;
      if (s && (s->op == 0x44 || s->op == 0x54) && back == s->pc && n - s->effects > 3) stat["block moves cut by an interrupt"]++;
    }
  }

  // Registers that no instruction has set yet can hide a fault. So each case starts from one of 8 CPUs
  // that ran other programs before. They are always the same, so a case alone gives the same result.
  void warm_up() {
    m.raw_clk = m.load = 0;
    static Case none = make_case(1, 1);
    c = &none; Trace trace; t = &trace; run++; fast_plan = card_plan = 0;
    m.halt = m.fast = m.irq = m.nmi = 0; m.eval();
    press_reset();
    std::vector<std::string> made;
    for (int i = 0; i < 8; i++) { go(make_case(77, 1 + 2 * i), i, false); made.emplace_back((const char*)m.rootp, sizeof(Root)); }
    stills = made; stat_fast = stat_card = 0;
  }
};

// ------------------------------------------------------------------------- compare
static std::string text(const Sample& s) {
  char b[200];
  if (s.kind == 'Q') snprintf(b, sizeof b, "sleeps    A=%08x X=%08x Y=%08x S=%04x D=%04x DBR=%02x PBR=%02x flags=%03x", s.a, s.x, s.y, s.s, s.d, s.dbr, s.pbr, s.flags);
  else snprintf(b, sizeof b, "%02x:%04x %02x A=%08x X=%08x Y=%08x S=%04x D=%04x DBR=%02x flags=%03x", s.pbr, s.pc, s.op, s.a, s.x, s.y, s.s, s.d, s.dbr, s.flags);
  return b;
}
static std::string text(const Effect& e) {
  char b[60];
  snprintf(b, sizeof b, "%s %06x = %02x", e.kind == 'W' ? "write" : "I/O read", e.address, e.value);
  return b;
}
template <class T> static size_t first_difference(const std::vector<T>& a, const std::vector<T>& b) {
  size_t i = 0;
  while (i < a.size() && i < b.size() && a[i] == b[i]) i++;
  return i;
}
static std::string names(const Sample& a, const Sample& b) {
  std::string n;
  auto add = [&](bool differs, const char* name) { if (differs) n += (n.empty() ? "" : " ") + std::string(name); };
  add(a.kind != b.kind, "sleep"); add(a.pc != b.pc, "PC"); add(a.pbr != b.pbr, "PBR"); add(a.a != b.a, "A"); add(a.x != b.x, "X"); add(a.y != b.y, "Y");
  add(a.s != b.s, "S"); add(a.d != b.d, "D"); add(a.dbr != b.dbr, "DBR");
  for (int i = 9; i >= 0; i--) if ((a.flags ^ b.flags) >> i & 1) add(true, (const char*[]){"C", "Z", "I", "D", "X-flag", "M-flag", "V", "N", "E8", "E16"}[i]);
  add(n.empty(), "opcode");
  return n;
}
static bool compare(const Case& c, const Trace& o, const Trace& n, unsigned long long seed) {
  size_t s = first_difference(o.samples, n.samples), e = first_difference(o.effects, n.effects);
  bool samples = s < o.samples.size() || s < n.samples.size(), effects = e < o.effects.size() || e < n.effects.size();
  bool same = !samples && !effects && o.end == n.end && n.bus_error.empty();
  if (same && !verbose) return true;
  // Which of the two came first in the old CPU?
  if (samples && effects) { if (s < o.samples.size() && o.samples[s].effects <= e) effects = false; else samples = false; }
  const char* none = "nothing";
  if (same) printf("D case %ld is the same\n", c.n);
  else if (samples) {
    bool both = s < o.samples.size() && s < n.samples.size();
    printf("D case %ld seed %llu: %s\n", c.n, seed, both ? ("registers differ: " + names(o.samples[s], n.samples[s])).c_str() : "one CPU has no more instructions");
    printf("  at instruction %d\n  old  %s\n  new  %s\n", (int)s, s < o.samples.size() ? text(o.samples[s]).c_str() : none, s < n.samples.size() ? text(n.samples[s]).c_str() : none);
  } else if (effects) {
    printf("D case %ld seed %llu: access %d with an effect differs\n", c.n, seed, (int)e);
    printf("  old  %s\n  new  %s\n", e < o.effects.size() ? text(o.effects[e]).c_str() : none, e < n.effects.size() ? text(n.effects[e]).c_str() : none);
  } else printf("D case %ld seed %llu: %s\n", c.n, seed, o.end != n.end ? "the end differs" : "wrong use of the early ports");
  if (!n.bus_error.empty()) printf("  bus of the new CPU: %s\n", n.bus_error.c_str());
  printf("  end  old: %s, new: %s\n", o.end.c_str(), n.end.c_str());
  for (auto& v : c.events) printf("  %s%s in instruction %d%s%s, for %d\n", v.lines & IRQ ? "IRQ " : "", v.lines & NMI ? "NMI " : "", v.at, v.writes ? ", after writes: " : "", v.writes ? std::to_string(v.writes).c_str() : "", v.length);
  if (c.reset) printf("  starts with a reset\n");
  size_t from = verbose || !samples || s < 3 ? 0 : s - 3, to = verbose || !samples ? o.samples.size() : s;
  if (!verbose && !samples) {   // the instructions up to the access
    for (to = 0; to < o.samples.size() && o.samples[to].effects <= e; to++) {}
    from = to < 3 ? 0 : to - 3;
  }
  for (size_t i = from; i < to && i < o.samples.size(); i++) printf("  old %3d  %s\n", (int)i, text(o.samples[i]).c_str());
  if (verbose) {
    for (size_t i = 0; i < n.samples.size(); i++) printf("  new %3d  %s\n", (int)i, text(n.samples[i]).c_str());
    for (size_t i = 0; i < o.effects.size() || i < n.effects.size(); i++)
      printf("  access %3d  old %-22s new %s\n", (int)i, i < o.effects.size() ? text(o.effects[i]).c_str() : none, i < n.effects.size() ? text(n.effects[i]).c_str() : none);
  }
  return same;
}

int main(int argc, char** argv) {
  if (argc < 4) return 2;
  unsigned long long seed = strtoull(argv[1], nullptr, 0);
  long first = atol(argv[2]), cases = atol(argv[3]);
  int most = argc > 4 ? atoi(argv[4]) : 5, differences = 0;
  for (int i = 5; i < argc; i++) if (!strcmp(argv[i], "-v")) verbose = true;
  signal(SIGABRT, [](int) { _Exit(3); });              // no window of Windows that waits for a click
  Verilated::randReset(2); Verilated::randSeed(1);      // registers without a power-up value start at random
  static Machine<Vold, Vold___024root> old_cpu("old");
  static Machine<Vnew, Vnew___024root> new_cpu("new");
  old_cpu.warm_up(); new_cpu.warm_up();
  long n = first;
  for (; n < first + cases && differences < most; n++) {
    Case c = make_case(seed, n);
    Trace o = old_cpu.go(c, 0, true);
    stat["clocks of the old CPU"] += old_cpu.clocks;
    Trace w = new_cpu.go(c, 1, false);
    stat["clocks of the new CPU"] += new_cpu.clocks;
    if (!compare(c, o, w, seed)) differences++;
  }
  stat["cases"] = n - first;
  stat["differences"] = differences;
  stat["accesses with SD waits, old CPU"] = old_cpu.stat_card;
  stat["accesses with SD waits, new CPU"] = new_cpu.stat_card;
  stat["reads through the early ports, new CPU"] = new_cpu.stat_fast;
  for (int op = 0; op < 256; op++) for (int m = 0; m < 13; m++) printf("O %d %d %llu\n", op, m, (unsigned long long)ran[op][m]);
  for (int m = 0; m < 13; m++) printf("O 256 %d %llu\n", m, (unsigned long long)ran_xfe[m]);
  for (auto& s : stat) printf("S %s\t%llu\n", s.first.c_str(), (unsigned long long)s.second);
  return differences ? 1 : 0;
}
