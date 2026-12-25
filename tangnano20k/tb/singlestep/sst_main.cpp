// Runs SingleStepTests 65816 JSON files on the Verilated W65C832 core.
//   sst [-n LIMIT] [-ex COUNT] file.json ...     (or  @listfile)
// One line of output per record, tab separated, read by run.py:
//   F file tests names pass except fail snorm target beyond  totals of one file
//                                                 (pass has no exceptions)
//   G file mask count                             failing group (mask = fields)
//   X file mask text                              example of a group
//   E file text                                   file could not be run
//
// Compare: PC S P A X Y DBR D PBR E, E16, all 32 bits of A/X/Y (bits 31:16
// start as 0 and must stay 0), every address of the final RAM list, no write
// outside that list, no enabled read outside the initial RAM list, and the list
// of valid writes (VDA = 1) in the cycles: address, value and order.
#include "Vsst_top.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <memory>
#include <string>
#include <vector>

double sc_time_stamp() { return 0; }

// ---------------------------------------------------------------- memory
// Sparse memory: hash table, cleared by a generation number.
struct Slot { uint32_t gen, addr; uint8_t val, init, written; };
static const uint32_t HBITS = 15, HSIZE = 1u << HBITS;
static Slot table_[HSIZE];
static uint32_t gen_ = 0, used_ = 0;
static std::vector<std::pair<uint32_t, uint8_t>> order_;  // all writes, as they come
static std::vector<uint32_t> writes_;   // addresses written by the core
static std::vector<uint32_t> stray_;    // enabled reads outside the initial RAM list
static uint32_t bus_ops_;

static Slot& slot(uint32_t a) {
  uint32_t h = (a * 2654435761u) >> (32 - HBITS);
  while (table_[h].gen == gen_ && table_[h].addr != a) h = (h + 1) & (HSIZE - 1);
  Slot& s = table_[h];
  if (s.gen != gen_) {
    if (++used_ > HSIZE / 2) { fprintf(stderr, "memory model full\n"); exit(3); }
    // Memory that the vector does not list reads as an address hash.
    s.gen = gen_; s.addr = a; s.val = (uint8_t)((a * 2654435761u) >> 11);
    s.init = 0; s.written = 0;
  }
  return s;
}
static void mem_clear() { gen_++; used_ = 0; order_.clear(); writes_.clear(); stray_.clear(); bus_ops_ = 0; }

extern "C" int sst_read(int address) {
  Slot& s = slot((uint32_t)address & 0xffffff);
  bus_ops_++;
  if (!s.init && !s.written) stray_.push_back(s.addr);
  return s.val;
}
extern "C" void sst_write(int address, int data) {
  Slot& s = slot((uint32_t)address & 0xffffff);
  bus_ops_++;
  s.val = (uint8_t)data;
  // The model sees each write of the CPU on 2 raw clocks.
  std::pair<uint32_t, uint8_t> w(s.addr, s.val);
  if (order_.empty() || order_.back() != w) order_.push_back(w);
  if (!s.written) { s.written = 1; writes_.push_back(s.addr); }
}

// ---------------------------------------------------------------- vectors
struct State {
  uint32_t pc, s, p, a, x, y, dbr, d, pbr, e;
  std::vector<std::pair<uint32_t, uint8_t>> ram;
  std::vector<std::pair<uint32_t, uint8_t>> bus;    // final only: the valid writes
};
struct Parser {
  const char* p; const char* end; std::string err;
  bool fail(const char* m) { if (err.empty()) err = std::string(m) + " at '" + std::string(p, p + 30 < end ? p + 30 : end) + "'"; return false; }
  void ws() { while (p < end && (*p == ' ' || *p == '\n' || *p == '\r' || *p == '\t')) p++; }
  bool ch(char c) { ws(); if (p >= end || *p != c) { char m[] = "expected ' '"; m[10] = c; return fail(m); } p++; return true; }
  bool peek(char c) { ws(); return p < end && *p == c; }
  bool num(uint32_t& v) {
    ws(); if (p >= end || *p < '0' || *p > '9') return fail("expected number");
    v = 0; while (p < end && *p >= '0' && *p <= '9') v = v * 10 + (*p++ - '0');
    return true;
  }
  bool str(std::string& s) {
    if (!ch('"')) return false;
    const char* q = p; while (p < end && *p != '"') p++;
    s.assign(q, p); return ch('"');
  }
  bool state(State& s) {
    unsigned seen = 0; std::string k; s.ram.clear();
    if (!ch('{')) return false;
    do {
      if (!str(k) || !ch(':')) return false;
      if (k == "ram") {
        seen |= 1024;
        if (!ch('[')) return false;
        if (!peek(']')) do {
          uint32_t a, v;
          if (!ch('[') || !num(a) || !ch(',') || !num(v) || !ch(']')) return false;
          if (a > 0xffffff || v > 255) return fail("ram entry out of range");
          s.ram.emplace_back(a, (uint8_t)v);
        } while (peek(',') && ch(','));
        if (!ch(']')) return false;
      } else {
        static const char* names[] = {"pc","s","p","a","x","y","dbr","d","pbr","e"};
        uint32_t* f[] = {&s.pc,&s.s,&s.p,&s.a,&s.x,&s.y,&s.dbr,&s.d,&s.pbr,&s.e};
        int i = 0; while (i < 10 && k != names[i]) i++;
        if (i == 10) return fail("unknown key");
        if (!num(*f[i])) return false;
        seen |= 1u << i;
      }
    } while (peek(',') && ch(','));
    if (!ch('}')) return false;
    return seen == 2047 ? true : fail("missing key");
  }
  bool num_or_null(uint32_t& v) {
    ws(); v = 0;
    if (end - p >= 4 && !memcmp(p, "null", 4)) { p += 4; return true; }
    return num(v);
  }
  // [[address, value, pins], ..]. Pins: d = VDA, w at place 3 = write.
  bool cycles(State& s) {
    s.bus.clear();
    if (!ch('[')) return false;
    if (!peek(']')) do {
      uint32_t a, v; std::string pins;
      if (!ch('[') || !num_or_null(a) || !ch(',') || !num_or_null(v) || !ch(',') || !str(pins) || !ch(']')) return false;
      if (pins.size() != 8) return fail("pins");
      if (pins[0] == 'd' && pins[3] == 'w') s.bus.emplace_back(a, (uint8_t)v);
    } while (peek(',') && ch(','));
    return ch(']');
  }
  // One test object.
  bool test(std::string& name, State& i, State& f) {
    std::string k;
    if (!ch('{') || !str(k) || k != "name" || !ch(':') || !str(name) || !ch(',')) return fail("name");
    if (!str(k) || k != "initial" || !ch(':') || !state(i) || !ch(',')) return fail("initial");
    if (!str(k) || k != "final" || !ch(':') || !state(f) || !ch(',')) return fail("final");
    if (!str(k) || k != "cycles" || !ch(':') || !cycles(f)) return fail("cycles");
    return ch('}');
  }
};

// ---------------------------------------------------------------- run
enum { F_HANG = 1, F_PC = 2, F_PBR = 4, F_S = 8, F_P = 16, F_A = 32, F_X = 64, F_Y = 128,
       F_DBR = 256, F_D = 512, F_E = 1024, F_E16 = 2048, F_HI = 4096, F_RAM = 8192,
       F_XWR = 16384, F_XRD = 32768, F_ORDER = 65536 };
static const char* mask_names[] = {"HANG","PC","PBR","S","P","A","X","Y","DBR","D","E","E16",
                                   "HI16","RAM","EXTRA_WRITE","STRAY_READ","WRITE_ORDER"};
static std::string mask_str(uint32_t m, uint32_t pdiff) {
  std::string s;
  for (int i = 0; i < 17; i++) if (m >> i & 1) {
    if (!s.empty()) s += ' ';
    s += mask_names[i];
    if (i == 4) { s += ':'; for (int b = 7; b >= 0; b--) if (pdiff >> b & 1) s += "NVMXDIZC"[7 - b]; }
  }
  return s;
}
static std::string ram_str(const std::vector<std::pair<uint32_t, uint8_t>>& r) {
  std::string s; char b[24]; size_t n = 0;
  for (auto& e : r) { if (n++ == 12) { s += " ..."; break; } snprintf(b, sizeof b, " %06X=%02X", e.first, e.second); s += b; }
  return s;
}
static std::string state_str(const State& s) {
  char b[160];
  snprintf(b, sizeof b, "PC=%02X:%04X S=%04X P=%02X A=%04X X=%04X Y=%04X DBR=%02X D=%04X E=%u",
           s.pbr, s.pc, s.s, s.p, s.a, s.x, s.y, s.dbr, s.d, s.e);
  return b;
}

static const int ST_FETCH0 = 2, ST_FETCH1 = 3, ST_DECODE = 4, ST_HALTED = 63;

struct Result {
  uint32_t mask = 0, pdiff = 0; bool target_read = false, beyond = false;
  std::vector<std::pair<uint32_t, uint8_t>> writes; std::string got;
};

// STA (15 modes), STX, STY, STZ.
static bool is_store(uint8_t op) {
  return ((op & 0xe0) == 0x80 && (op & 0x1f) != 0x00 && (op & 0x1f) != 0x02 && (op & 0x0f) != 0x08 &&
          op != 0x89 && (op & 0x0f) != 0x0a && (op & 0x0f) != 0x0b && op != 0x90) || op == 0x64 || op == 0x74;
}

// Run one instruction and compare with fi. E16 must stay 1.
static Result exec(Vsst_top* top, const State& in, const State& fi) {
  Result r;
  // A 65816 in emulation mode cannot hold S outside page 1. Most .e vectors
  // list the value before the chip forces S high to 01.
  uint32_t s0 = in.s;
  if (in.e && (in.s >> 8) != 1) s0 = 0x100 | (in.s & 0xff);

  mem_clear();
  for (auto& w : in.ram) { Slot& s = slot(w.first); s.val = w.second; s.init = 1; }
  top->i_pc = in.pc; top->i_s = s0; top->i_p = in.p; top->i_e = in.e;
  top->i_a = in.a; top->i_x = in.x; top->i_y = in.y;
  top->i_dbr = in.dbr; top->i_d = in.d; top->i_pbr = in.pbr;
  top->load = 1; top->eval(); top->load = 0; top->eval();

  uint8_t op = slot((in.pbr << 16) | in.pc).val;
  if (op == 0x42) {
    // The vectors give no value (null) for the second byte of WDM: a 65816 does
    // not use it. Here 42 FB is XFE, so give a byte that is not FB.
    Slot& s = slot((in.pbr << 16) | ((in.pc + 1) & 0xffff)); s.val = 0xea; s.init = 1;
  }
  bool stops = op == 0xdb || op == 0xcb;     // STP, WAI
  // Limits in raw clocks (1 or 2 per CPU state).
  long max = 600;
  if (op == 0x44 || op == 0x54) max += 16L * (in.a + 1);
  if (stops) max = 300;
  bool left = false, back = false, done = false; long t = 0;
  uint32_t ops_after_fetch = 0;
  for (; t < max; t++) {
    top->raw_clk = 1; top->eval(); top->raw_clk = 0; top->eval();
    int st = top->o_state;
    if (st != ST_FETCH0) left = true;
    else if (left) back = true;
    // One more state: STATE_FETCH_OP_0 of the next instruction clears the
    // high bytes of X and Y when X = 1 (comment in w65c832.v).
    if (back && st == ST_FETCH1) { done = true; break; }
    if (t == 20) ops_after_fetch = bus_ops_;
  }

  uint32_t m = 0;
  if (stops) {
    // STP must be parked in STATE_HALTED, WAI in STATE_DECODE, without
    // bus traffic after the opcode fetch.
    bool parked = !done && !back && top->o_ir == op && bus_ops_ == ops_after_fetch &&
                  (op == 0xdb ? top->o_state == ST_HALTED : top->o_state == ST_DECODE);
    if (!parked) m |= F_HANG;
  } else if (!done) m |= F_HANG;

  uint32_t fl = top->o_flags, pdiff = (fl ^ fi.p) & 0xff;
  if (top->o_pc != fi.pc) m |= F_PC;
  if (top->o_pbr != fi.pbr) m |= F_PBR;
  if (top->o_s != fi.s) m |= F_S;
  if (pdiff) m |= F_P;
  if ((top->o_a & 0xffff) != fi.a) m |= F_A;
  if ((top->o_x & 0xffff) != fi.x) m |= F_X;
  if ((top->o_y & 0xffff) != fi.y) m |= F_Y;
  if (top->o_dbr != fi.dbr) m |= F_DBR;
  if (top->o_d != fi.d) m |= F_D;
  if ((fl >> 8 & 1) != fi.e) m |= F_E;
  if (!(fl >> 9 & 1)) m |= F_E16;
  if ((top->o_a | top->o_x | top->o_y) >> 16) m |= F_HI;
  if (order_ != fi.bus) m |= F_ORDER;
  // Mark the final list with init = 2, then look for writes outside it.
  for (auto& w : fi.ram) { Slot& s = slot(w.first); if (s.val != w.second || (!s.init && !s.written)) m |= F_RAM; s.init = 2; }
  for (uint32_t a : writes_) { Slot& s = slot(a); r.writes.emplace_back(a, s.val); if (s.init != 2) m |= F_XWR; }
  // A store of this core reads its target before it writes it (all store modes
  // go through STATE_FETCH_IMMEDIATE_0), M bytes wide also for STX and STY. That is
  // counted apart (columns target and beyond of the F line): the final state is
  // the same. Any other stray read is a failure.
  for (uint32_t a : stray_) {
    uint32_t next = (a & 0xff0000) | ((a - 1) & 0xffff);
    if (is_store(op) && slot(a).written) r.target_read = true;
    else if (is_store(op) && (slot((a - 1) & 0xffffff).written || slot(next).written)) r.beyond = true;
    else m |= F_XRD;
  }
  r.mask = m; r.pdiff = pdiff;
  if (m) {
    State o; o.pc = top->o_pc; o.pbr = top->o_pbr; o.s = top->o_s; o.p = fl & 0xff;
    o.a = top->o_a & 0xffff; o.x = top->o_x & 0xffff; o.y = top->o_y & 0xffff;
    o.dbr = top->o_dbr; o.d = top->o_d; o.e = fl >> 8 & 1;
    char b[96]; snprintf(b, sizeof b, " E16=%u state=%d A31:16=%04X writes", fl >> 9 & 1, (int)top->o_state, top->o_a >> 16);
    r.got = state_str(o) + b + ram_str(r.writes);
    for (uint32_t a : stray_) if (slot(a).init != 2) { snprintf(b, sizeof b, " stray read %06X", a); r.got += b; break; }
  }
  return r;
}

// The only exception: (dp,X) in 6502 emulation, DL not 0, pointer low byte at
// $xxFF. The vectors read the pointer high byte from the next page. Two test
// suites for real chips (Acid800, gilyon/snes-tests) want it from the page of the
// low byte, and this core does that (docs/research/12-judge2.md, check 2). This moves that byte to the address that the core must read. All
// registers, the memory and the list of addresses must then be equal.
static bool same_page(State& in, State& fi, std::string& err) {
  uint8_t op = 0, dp = 0; uint32_t bank = in.pbr << 16;
  for (auto& r : in.ram) {
    if (r.first == (bank | in.pc)) op = r.second;
    if (r.first == (bank | ((in.pc + 1) & 0xffff))) dp = r.second;
  }
  uint32_t low = (in.d + dp + (in.x & 0xff)) & 0xffff;
  if (!in.e || (op & 0x1f) != 0x01 || !(in.d & 0xff) || (low & 0xff) != 0xff) return false;
  uint32_t from = (low + 1) & 0xffff, to = low & 0xff00;
  for (State* st : {&in, &fi}) {
    int n = 0;
    for (auto& r : st->ram) {
      if (r.first == to) err = "(dp,X) exception: two values for one address";
      if (r.first == from) { r.first = to; n++; }
    }
    if (n != 1) err = "(dp,X) exception: pointer high byte not in the vector";
  }
  return true;
}

static bool run_file(const char* path, long limit, int nex) {
  const char* base = path;
  for (const char* q = path; *q; q++) if (*q == '/' || *q == '\\') base = q + 1;
  FILE* fp = fopen(path, "rb");
  if (!fp) { printf("E\t%s\tcannot open\n", base); return false; }
  std::string buf; { fseek(fp, 0, SEEK_END); long n = ftell(fp); fseek(fp, 0, SEEK_SET);
    buf.resize(n); size_t got = fread(&buf[0], 1, n, fp); fclose(fp);
    if ((long)got != n) { printf("E\t%s\tshort read\n", base); return false; } }
  // Independent count of tests, to prove that none is skipped.
  long names = 0;
  for (size_t i = 0; (i = buf.find("\"name\"", i)) != std::string::npos; i += 6) names++;

  // New model per file: the result does not depend on the order of the files.
  std::unique_ptr<VerilatedContext> ctx(new VerilatedContext);
  ctx->randReset(2); ctx->randSeed(1);
  std::unique_ptr<Vsst_top> top(new Vsst_top(ctx.get()));
  top->raw_clk = 0; top->load = 0; top->eval();

  Parser ps{buf.data(), buf.data() + buf.size(), ""};
  long tests = 0, pass = 0, except = 0, failed = 0, snorm = 0, target = 0, beyond = 0;
  struct Group { long n = 0; std::vector<std::string> ex; };
  std::map<std::string, Group> groups;
  State in, fi; std::string name;
  bool ok = ps.ch('[');
  while (ok && (limit <= 0 || tests < limit)) {
    if (tests && ps.peek(']')) { ps.p++; break; }
    if (tests && !ps.ch(',')) { ok = false; break; }
    if (!ps.test(name, in, fi)) { ok = false; break; }
    tests++;
    if (in.e && (in.s >> 8) != 1) snorm++;
    bool moved = same_page(in, fi, ps.err);
    if (!ps.err.empty()) { ok = false; break; }
    Result r = exec(top.get(), in, fi);
    if (r.target_read) target++;
    if (r.beyond) beyond++;
    if (!r.mask) { (moved ? except : pass)++; continue; }
    std::string key = (moved ? "(dp,X) exception: " : "") + mask_str(r.mask, r.pdiff);
    failed++;
    Group& g = groups[key];
    g.n++;
    if ((int)g.ex.size() < nex)
      g.ex.push_back("test '" + name + "'\\n  initial  " + state_str(in) + " RAM" + ram_str(in.ram) +
        "\\n  expected " + state_str(fi) + " RAM" + ram_str(fi.ram) + "\\n  got      " + r.got);
  }
  if (ok && limit <= 0) { ps.ws(); if (ps.p != ps.end) ok = ps.fail("text after the last test"); }
  if (!ok) printf("E\t%s\tparse error after %ld tests: %s\n", base, tests, ps.err.c_str());
  printf("F\t%s\t%ld\t%ld\t%ld\t%ld\t%ld\t%ld\t%ld\t%ld\n", base, tests, names, pass, except, failed, snorm, target, beyond);
  for (auto& g : groups) {
    printf("G\t%s\t%s\t%ld\n", base, g.first.c_str(), g.second.n);
    for (auto& x : g.second.ex) printf("X\t%s\t%s\t%s\n", base, g.first.c_str(), x.c_str());
  }
  fflush(stdout);
  top->final();
  return ok;
}

int main(int argc, char** argv) {
  long limit = 0; int nex = 1; bool ok = true; std::vector<std::string> files;
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "-n")) limit = atol(argv[++i]);
    else if (!strcmp(argv[i], "-ex")) nex = atoi(argv[++i]);
    else files.push_back(argv[i]);
  }
  for (auto& f : files) ok &= run_file(f.c_str(), limit, nex);
  return ok ? 0 : 2;
}
