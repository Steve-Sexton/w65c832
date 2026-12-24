// Runs the tests of the gilyon/snes-tests CPU ROM on the Verilated W65C832 core.
// run.py sends the input on stdin:
//   ROM as one line of hex
//   fail success first                  addresses in the ROM (hex), first = test 0
//   num start bra pimm n addr*n         one line per test to run (hex)
// Output, tab separated:
//   T num status why actual             one line per test (pass, rule, disputed,
//                                       fail, hang)
//   S fb changed longest unmapped       totals
//   E text                              the ROM did not reach test 0
//
// SNES model: RAM 7E0000-7FFFFF, 0000-1FFF of banks 00-3F/80-BF is its mirror,
// LoROM at 8000-FFFF. $4210 bit 7 (vblank) changes every 128 raw clocks. It is
// time based because the memory model sees each CPU read on 2 raw clocks. Other
// I/O registers read 0 and ignore writes.
//
// The ROM runs its own start code once, up to test 0. Then each test starts from
// that state (registers and RAM) with a new model, so a failed or hung test
// cannot change the next one. A test passes only if the core runs the last
// "bra" behind the compares of the test and arrives behind the "jml fail".
//
// XFE rule (README "To switch from W6502 emulation"): in 65816 mode opcode FB
// also exchanges V with E16, so with V = 0 the CPU would go to a 65832 mode. The
// harness sets V just before such an FB. If it changed V inside the test and the
// test fails, the test runs again with V added to the P value that the ROM
// compares. Only if all compares of the ROM pass then, the result is "rule".
// This is only for a test whose tested instruction is that FB: the last
// instruction before the ROM calls save_results. An FB in the setup of a test
// does not count, because the ROM loads P again after it.
//
// STACK rule (README "SP ... stays in 0x0100-0x01ff in W65C02 emulation"): the
// instructions that are new on the 65816 can push and pull outside page 1. A
// failed test runs again with a memory model that, only for the stack accesses
// of these instructions in emulation mode, sends an access that the core wrapped
// in page 1 to the address that a 65816 uses. Only if the test passes then, the
// result is "rule".
//
// "disputed": the two test sources disagree. In emulation mode with D low byte
// not 0 and the (dp,X) pointer at $xxFF, this core reads the pointer high byte
// from the next page, as SingleStepTests does. This ROM wants it from the start
// of the same page. A failed test runs again with only that read moved. Only if
// the test passes then, the result is "disputed".
#include "Vsnes_top.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <iostream>
#include <memory>
#include <set>
#include <sstream>
#include <string>
#include <vector>

double sc_time_stamp() { return 0; }

// ---------------------------------------------------------------- memory
static std::vector<uint8_t> rom, ram(0x20000, 0x55);
static uint32_t unmapped;
static long now;                          // raw clocks of the current run

// STACK rule. stack_dir: 1 = this raw clock is a push, -1 = a pull, of an
// instruction new on the 65816, in emulation mode, in a second run. stack_s is S
// at the start of the instruction.
static int stack_dir;
static uint32_t stack_s;
// The 65816 address of a push (dir 1) or pull (dir -1) that the core made at a.
static uint32_t unwrap(uint32_t a, int dir) {
  if (stack_dir != dir || (a >> 8) != 1) return a;
  if (dir > 0) { uint32_t k = (stack_s - a) & 0xff; return k < 4 ? (stack_s - k) & 0xffff : a; }
  uint32_t k = (a - stack_s) & 0xff;
  return k >= 1 && k <= 4 ? (stack_s + k) & 0xffff : a;
}
// "disputed" (see the top). dp_read: this raw clock reads a (dp,X) pointer byte
// in the case above, in a third run. dp_low is the address of the low byte.
static bool dp_read;
static int32_t dp_low;
static uint32_t same_page(uint32_t a) {
  if (!dp_read) return a;
  if (dp_low < 0) dp_low = a;                // the first pointer read: low byte
  return (dp_low & 0xff) == 0xff && a == ((dp_low + 1) & 0xffff) ? dp_low & 0xff00 : a;
}
// ORA AND EOR ADC STA LDA CMP SBC (dp,X)
static bool dpx_op(uint32_t op) { return (op & 0x1f) == 0x01; }
// PEA PEI PER PHB PHD PHK PLB PLD JSL RTL JSR (a,x)
static bool new_stack_op(uint32_t op) {
  static const uint8_t ops[] = {0xf4, 0xd4, 0x62, 0x8b, 0x0b, 0x4b, 0xab, 0x2b, 0x22, 0x6b, 0xfc};
  for (uint8_t o : ops) if (o == op) return true;
  return false;
}

// RAM or ROM byte at a 24-bit address, or null.
static uint8_t* mem(uint32_t a, bool& is_rom) {
  uint32_t bank = a >> 16, off = a & 0xffff;
  is_rom = false;
  if (bank == 0x7e || bank == 0x7f) return &ram[a - 0x7e0000];
  if (off >= 0x8000) { is_rom = true; return &rom[((bank & 0x7f) * 0x8000 + off - 0x8000) % rom.size()]; }
  if ((bank & 0x7f) < 0x40 && off < 0x2000) return &ram[off];
  return nullptr;
}
static bool is_io(uint32_t a) {
  uint32_t off = a & 0xffff;
  return (a >> 16 & 0x7f) < 0x40 && ((off >= 0x2100 && off < 0x2200) || (off >= 0x4200 && off < 0x4400));
}
static uint8_t peek(uint32_t a) { bool r; uint8_t* m = mem(a, r); return m ? *m : 0; }

extern "C" int sst_read(int address) {
  uint32_t a = same_page(unwrap(address & 0xffffff, -1)); bool r;
  if (uint8_t* m = mem(a, r)) return *m;
  if (!is_io(a)) unmapped++;
  else if ((a & 0xffff) == 0x4210) return now & 128 ? 0x80 : 0;
  return 0;
}
extern "C" void sst_write(int address, int data) {
  uint32_t a = unwrap(address & 0xffffff, 1); bool r;
  if (uint8_t* m = mem(a, r)) { if (!r) *m = (uint8_t)data; }
  else if (!is_io(a)) unmapped++;
}

// ---------------------------------------------------------------- run
static const int ST_FETCH1 = 3, ST_DECODE = 4, ST_INDIRECT3 = 8, ST_PUSH2 = 35, ST_POP1 = 37, ST_HALTED = 63;
// Raw clocks (2 per CPU state) for one test or for the start code. The longest
// test of the ROM needs about 7000 (line S, "longest").
static const long LIMIT = 20000, BOOT_LIMIT = 2000000;

struct Regs { uint32_t pc, s, p, e, a, x, y, dbr, d, pbr; };
struct Model {
  VerilatedContext ctx;
  std::unique_ptr<Vsnes_top> top;
  bool stack_rule = false, dp_rule = false;
  Model(const Regs& r) {
    now = 0;
    ctx.randReset(2); ctx.randSeed(1);
    top.reset(new Vsnes_top(&ctx));
    top->raw_clk = 0; top->load = 0; top->set_v = 0; top->eval();
    top->i_pc = r.pc; top->i_s = r.s; top->i_p = r.p; top->i_e = r.e;
    top->i_a = r.a; top->i_x = r.x; top->i_y = r.y;
    top->i_dbr = r.dbr; top->i_d = r.d; top->i_pbr = r.pbr;
    top->load = 1; top->eval(); top->load = 0; top->eval();
  }
  ~Model() { top->final(); }
  void clock() {
    int st = top->o_state;                  // the state that the memory sees
    if (st == ST_DECODE) { stack_s = top->o_s; dp_low = -1; }
    dp_read = dp_rule && st == ST_INDIRECT3 && (top->o_flags >> 8 & 3) == 3 && (top->o_d & 0xff) && dpx_op(top->o_ir);
    stack_dir = 0;
    if (stack_rule && (top->o_flags >> 8 & 3) == 3 && new_stack_op(top->o_ir))
      stack_dir = st == ST_PUSH2 ? 1 : st == ST_POP1 ? -1 : 0;
    now++; top->raw_clk = 1; top->eval(); top->raw_clk = 0; top->eval();
  }
  uint32_t here() { return (uint32_t)top->o_pbr << 16 | top->o_pc; }
};

// The first bytes of bankN_save_results: php, sep #$20, sta f:$0012.
static bool is_save_call(uint32_t at) {
  if (peek(at) != 0x20) return false;
  uint32_t to = (at & 0xff0000) | peek(at + 1) | peek(at + 2) << 8;
  static const uint8_t head[] = {0x08, 0xe2, 0x20, 0x8f, 0x12, 0x00};
  for (int i = 0; i < 6; i++) if (peek(to + i) != head[i]) return false;
  return true;
}

static uint32_t fb_native, fb_changed;
// Set V before an FB in 65816 mode (E16 = 1, E8 = 0). True if V was 0.
static bool xfe_guard(Model& m) {
  uint32_t fl = m.top->o_flags;
  if (m.top->o_ir != 0xfb || (fl >> 8 & 3) != 2) return false;
  fb_native++;
  if (fl & 0x40) return false;
  m.top->set_v = 1; m.top->eval(); m.top->set_v = 0; m.top->eval();
  fb_changed++;
  return true;
}

struct Test { uint32_t num, start, bra, pimm; std::vector<uint32_t> addrs; };
struct Out { std::string status, why; bool xfe = false; long clocks = 0; };

static Out run_test(Model& m, const Test& t, const std::set<uint32_t>& ends, uint32_t fail) {
  Out o; uint32_t at = 0, prev = 0, last = 0; int st0 = -1;
  bool changed = false;                     // the current instruction is a changed FB
  for (; o.clocks < LIMIT; o.clocks++) {
    m.clock();
    int st = m.top->o_state;
    if (st == st0) continue;
    st0 = st;
    if (st == ST_HALTED) { o.status = "hang"; o.why = "STP"; break; }
    if (st == ST_DECODE && xfe_guard(m)) changed = true;
    if (st != ST_FETCH1) continue;
    prev = at; at = m.here();                 // an opcode fetch
    if (changed && at >= t.start && at < t.bra && is_save_call(at)) o.xfe = true;
    changed = false;
    if (at == fail) { o.status = "fail"; o.why = "jml fail"; break; }
    if (at == t.bra + 6) {
      if (prev == t.bra) o.status = "pass"; else { o.status = "fail"; o.why = "compares skipped"; }
      break;
    }
    if (prev == t.bra) { o.status = "fail"; o.why = "bra went wrong"; break; }
    if (at != t.start && ends.count(at)) { o.status = "fail"; o.why = "left the test without its compares"; break; }
    last = at;
  }
  if (o.status.empty()) { o.status = "hang"; o.why = "clock limit"; }
  if (o.status != "pass") {
    char b[64]; snprintf(b, sizeof b, " (last fetch %06X)", last); o.why += b;
  }
  return o;
}

// What the ROM saved (zero page $12-$1E), the memory that the test checks, and
// the registers of the core at the end.
static std::string actual(Model& m, const Test& t) {
  auto w = [](uint32_t a) { return ram[a] | ram[a + 1] << 8; };
  char b[200];
  snprintf(b, sizeof b, "saved: A=%04X X=%04X Y=%04X P=%02X E=%d S=%04X D=%04X DBR=%02X", w(0x12), w(0x14), w(0x16),
           ram[0x18], ram[0x19], w(0x1a), w(0x1c), ram[0x1e]);
  std::string s = b;
  for (uint32_t a : t.addrs) { snprintf(b, sizeof b, " ($%06X)=%02X", a, peek(a)); s += b; }
  snprintf(b, sizeof b, " | core: PC=%06X S=%04X P=%02X E8=%d E16=%d A=%08X X=%08X Y=%08X", m.here(), m.top->o_s,
           m.top->o_flags & 0xff, m.top->o_flags >> 8 & 1, m.top->o_flags >> 9 & 1, m.top->o_a, m.top->o_x, m.top->o_y);
  return s + b;
}

int main() {
  std::string line, tok;
  std::getline(std::cin, line);
  for (size_t i = 0; i + 1 < line.size(); i += 2) rom.push_back((uint8_t)std::stoul(line.substr(i, 2), nullptr, 16));
  uint32_t fail, success, first;
  std::cin >> std::hex >> fail >> success >> first;
  std::vector<Test> tests; Test t; size_t n;
  while (std::cin >> t.num >> t.start >> t.bra >> t.pimm >> n) {
    t.addrs.resize(n);
    for (auto& a : t.addrs) std::cin >> a;
    tests.push_back(t);
  }
  if (rom.empty() || tests.empty()) { printf("E\tno input\n"); return 2; }
  std::set<uint32_t> ends{success};
  for (auto& x : tests) ends.insert(x.start);

  // Start code: from the reset vector to test 0.
  Regs r{}; r.pc = peek(0xfffc) | peek(0xfffd) << 8; r.s = 0x1ff; r.p = 0x34; r.e = 1;
  {
    Model m(r); long c = 0; int st0 = -1; bool ready = false;
    for (; c < BOOT_LIMIT && !ready; c++) {
      m.clock();
      int st = m.top->o_state;
      if (st == st0) continue;
      st0 = st;
      if (st == ST_HALTED) break;
      if (st == ST_DECODE) xfe_guard(m);
      ready = st == ST_FETCH1 && m.here() == first;
    }
    if (!ready) { printf("E\tthe start code did not reach the first test (pc %06X)\n", m.here()); return 2; }
    uint32_t fl = m.top->o_flags;
    r = Regs{0, m.top->o_s, fl & 0xff, fl >> 8 & 1, m.top->o_a & 0xffff, m.top->o_x & 0xffff,
             m.top->o_y & 0xffff, m.top->o_dbr, m.top->o_d, 0};
  }
  const std::vector<uint8_t> snapshot = ram;

  long longest = 0;
  for (auto& x : tests) {
    auto go = [&](std::string& act, bool stack_rule, bool dp_rule = false) {
      ram = snapshot;
      ram[0x10] = (x.num - 1) & 0xff; ram[0x11] = (x.num - 1) >> 8 & 0xff;   // test_num
      Regs s = r; s.pc = x.start & 0xffff; s.pbr = x.start >> 16;
      Model m(s);
      m.stack_rule = stack_rule;
      m.dp_rule = dp_rule;
      Out o = run_test(m, x, ends, fail);
      if (o.status != "pass") act = actual(m, x);
      if (o.clocks > longest) longest = o.clocks;
      return o;
    };
    std::string act, act2;
    Out o = go(act, false);
    uint32_t f = fb_native, c = fb_changed;  // count the first run only
    if (o.status == "fail" && o.xfe) {
      bool is_rom; uint8_t* p = mem(x.pimm, is_rom); uint8_t old = *p;
      if (!(old & 0x40)) {
        *p = old | 0x40;
        if (go(act2, false).status == "pass") { o.status = "rule"; o.why = "XFE: V is the only difference"; }
        *p = old;
      }
    }
    if (o.status == "fail" && go(act2, true).status == "pass") {
      o.status = "rule"; o.why = "STACK: a 65816 leaves page 1 here";
    }
    if (o.status == "fail" && go(act2, false, true).status == "pass") {
      o.status = "disputed"; o.why = "(dp,X) pointer at $xxFF: ROM and SingleStepTests disagree on the high byte";
    }
    fb_native = f; fb_changed = c;
    printf("T\t%x\t%s\t%s\t%s\n", x.num, o.status.c_str(), o.why.c_str(), act.c_str());
  }
  printf("S\t%u\t%u\t%ld\t%u\n", fb_native, fb_changed, longest, unmapped);
  return 0;
}
