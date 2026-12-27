// Independent MCM/70 reference emulator (board level) used as a differential
// oracle against the SystemVerilog reconstruction.
//
// It combines the Python 8008 instruction-set model's architecture
// (oracle/iss8008.py, written from the Intel MCS-8 manual) with the MCM/70
// board model documented in spec/spec.md: memory map and ROM banking,
// Self-Scan display memory, keyboard matrix, cassette drives, printer port
// and the START/power model. It shares no code with the RTL.
//
// Usage: mcm70_ref --rom6k FILE --rombank FILE --steps N [--key CODE]
// Prints one line per retired instruction:
//   pc A flags bank sp ring0..7 dev tape0 tape1
// and at the end the memory digest and the I/O port histogram.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <string>
#include <vector>
#include <map>
#include <deque>

static const int RING = 8;
static const uint16_t MASK = 0x3FFF;

struct Drive {
    std::vector<uint16_t> cells;
    uint8_t speed = 0;
    uint8_t status = 0x05;
    int head = 11;
    int move_clock = 0;
    bool loaded = false;
};

struct Machine {
    uint8_t rom6k[6144];
    std::vector<uint8_t> rombank;
    uint8_t ram[8192];
    uint8_t bank = 0;
    uint8_t a = 0;
    uint8_t regs[6] = {0, 0, 0, 0, 0, 0};   // B C D E H L
    uint16_t ring[RING] = {0};
    int sp = 0;
    int carry = 0, zero = 0, sign = 0, parity = 0;
    bool halted = false;
    bool machine_on = false;
    bool power = true;
    uint8_t device = 0;
    Drive tape[2];
    std::deque<uint8_t> key_queue;
    uint8_t pending_key = 0;
    int pending_repeats = 0;
    int printer_abc = 0;
    uint8_t printer_low = 0;
    std::map<int, int> io_hist;

    uint16_t pc() const { return ring[sp]; }
    void set_pc(uint16_t v) { ring[sp] = v & MASK; }
    uint8_t r(int i) const { return i == 0 ? a : regs[i - 1]; }
    void wr(int i, uint8_t v) { if (i == 0) a = v; else regs[i - 1] = v; }
    uint16_t hl() const { return ((regs[4] & 0x3F) << 8) | regs[5]; }

    uint8_t mem_read(uint16_t addr) const {
        if (addr < 0x1800) return rom6k[addr];
        if (addr < 0x2000) return rombank[(bank << 11) | (addr & 0x7FF)];
        return ram[addr & 0x1FFF];
    }
    void mem_write(uint16_t addr, uint8_t v) {
        if (addr >= 0x2000) ram[addr & 0x1FFF] = v;
    }
    uint8_t fetch() { uint8_t b = mem_read(pc()); set_pc(pc() + 1); return b; }

    static void szp(uint8_t v, int &z, int &s, int &p) {
        z = v == 0; s = (v >> 7) & 1; p = 1;
        for (int i = 0; i < 8; i++) p ^= (v >> i) & 1;
    }
    void set_flags(int result, bool update_carry, int carry_value) {
        int z, s, p; szp((uint8_t)result, z, s, p);
        zero = z; sign = s; parity = p;
        if (update_carry) carry = carry_value;
    }
    bool cond(int cc) const {
        switch (cc) {
        case 0: return !carry; case 1: return !zero;
        case 2: return !sign;  case 3: return !parity;
        case 4: return carry;  case 5: return zero;
        case 6: return sign;   default: return parity;
        }
    }

    // ---- MCM/70 I/O -------------------------------------------------
    uint8_t keyboard_row(uint8_t col) {
        if (!pending_key && !key_queue.empty()) {
            pending_key = key_queue.front(); key_queue.pop_front();
            pending_repeats = 100;
        }
        if (!pending_key) return 0;
        if (pending_repeats == 1) pending_key = 0; else pending_repeats--;
        uint8_t kcol = 0, krow = 0;
        key_map(pending_key, kcol, krow);
        return (col & kcol) ? krow : 0;
    }

    static void key_map(uint8_t code, uint8_t &col, uint8_t &row) {
        struct Entry { uint8_t code, col, row; };
        static const Entry table[] = {
            {2,0x08,0x60},{3,0xFF,0x40},{8,0x01,0x02},{10,0x02,0x01},{13,0x02,0x01},
            {32,0x08,0x20},{33,0x40,0xA0},{34,0x04,0x81},{35,0x01,0xA0},{36,0x80,0x90},
            {37,0x01,0x90},{38,0x01,0x88},{39,0x04,0x01},{40,0x01,0x84},{41,0x80,0x82},
            {42,0x80,0x84},{43,0x80,0x81},{44,0x08,0x02},{45,0x01,0x01},{46,0x10,0x01},
            {47,0x08,0x01},{48,0x80,0x02},{49,0x40,0x20},{50,0x20,0x20},{51,0x01,0x20},
            {52,0x80,0x10},{53,0x01,0x10},{54,0x80,0x08},{55,0x01,0x08},{56,0x80,0x04},
            {57,0x01,0x04},{58,0x20,0x81},{59,0x20,0x01},{60,0x08,0x82},{61,0x80,0x01},
            {62,0x10,0x81},{63,0x08,0x81},{64,0x20,0xA0},{65,0x04,0xA0},{66,0x10,0x84},
            {67,0x10,0x88},{68,0x04,0x90},{69,0x40,0x90},{70,0x20,0x88},{71,0x04,0x88},
            {72,0x20,0x84},{73,0x02,0x84},{74,0x04,0x84},{75,0x20,0x82},{76,0x04,0x82},
            {77,0x10,0x82},{78,0x08,0x84},{79,0x40,0x82},{80,0x02,0x82},{81,0x10,0xA0},
            {82,0x02,0x90},{83,0x20,0x90},{84,0x40,0x88},{85,0x40,0x84},{86,0x08,0x88},
            {87,0x02,0xA0},{88,0x08,0x90},{89,0x02,0x88},{90,0x10,0x90},{91,0x40,0x01},
            {94,0x80,0x88},{95,0x01,0x81},{97,0x04,0x20},{98,0x10,0x04},{99,0x10,0x08},
            {100,0x04,0x10},{101,0x40,0x10},{102,0x20,0x08},{103,0x04,0x08},{104,0x20,0x04},
            {105,0x02,0x04},{106,0x04,0x04},{107,0x20,0x02},{108,0x04,0x02},{109,0x10,0x02},
            {110,0x08,0x04},{111,0x40,0x02},{112,0x02,0x02},{113,0x10,0x20},{114,0x02,0x10},
            {115,0x20,0x10},{116,0x40,0x08},{117,0x40,0x04},{118,0x08,0x08},{119,0x02,0x20},
            {120,0x08,0x10},{121,0x02,0x08},{122,0x10,0x10},{123,0x40,0x81},{127,0x01,0x42},
        };
        col = row = 0;
        for (const auto &e : table) if (e.code == code) { col = e.col; row = e.row; return; }
    }

    void tape_move(int t, int step) {
        Drive &d = tape[t];
        int h = d.head + step;
        if (h < 11) h = 11;
        if (h >= (int)d.cells.size()) h = (int)d.cells.size() - 1;
        d.head = h;
    }

    void tape_tick() {
        for (int t = 0; t < 2; t++) {
            Drive &d = tape[t];
            if (device != (t == 0 ? 0xC8 : 0xC9)) continue;
            if ((d.speed & 7) == 0) continue;
            if (++d.move_clock < 82) continue;
            d.move_clock = 0;
            int step = 0;
            if ((d.speed & 7) == 3) step = (d.speed & 8) ? 4 : 1;
            if ((d.speed & 7) == 5) step = (d.speed & 8) ? -4 : -1;
            if (d.head >= 11 && d.head < (int)d.cells.size()) {
                if (d.cells[d.head - 11] == 0x100) d.status |= 0x01;
                else d.status = (d.status & 0xFE) | 0xC0;
            }
            tape_move(t, step);
        }
    }

    uint8_t io_in(int port) {
        io_hist[port | 0x100]++;
        switch (port) {
        case 0: return keyboard_row(a);
        case 1:
            if (a == 0) return machine_on ? 0 : 2;
            if (a == 2) { machine_on = false; halted = false; }
            return a;
        case 2:
            if (device == 0x01) { int v = printer_abc ? 66 : 241; printer_abc = 0; return v; }
            if (device == 0xC8) return tape[0].status;
            if (device == 0xC9) return tape[1].status;
            return 0;
        case 3: {
            uint8_t v = 0;
            if (device == 0xC8) { v = tape[0].cells[tape[0].head - 11] & 0xFF; tape[0].status &= 0x7F; }
            if (device == 0xC9) { v = tape[1].cells[tape[1].head - 11] & 0xFF; tape[1].status &= 0x7F; }
            return v;
        }
        default: return 0;
        }
    }

    void io_out(int port) {
        io_hist[port]++;
        switch (port) {
        case 8: bank = (a >> 4) & 0xF; break;   // does not change A
        case 9:
            if (device == 0x01) printer_abc = 1;
            device = a;
            break;
        case 10:
            if (device == 0xC8 || device == 0xC9) {
                Drive &d = tape[device == 0xC8 ? 0 : 1];
                d.speed = a & 0x1F;
                if (a & 1) d.status = (d.status & 0x87) | 0x40;
            }
            if (device == 0x01) { /* printer command committed */ }
            break;
        case 11:
            if (device == 0xC8 || device == 0xC9) {
                Drive &d = tape[device == 0xC8 ? 0 : 1];
                if (d.speed & 0x10) {
                    if (d.head < (int)d.cells.size()) d.cells[d.head] = a;
                    int step = 0;
                    if ((d.speed & 7) == 3) step = (d.speed & 8) ? 4 : 1;
                    if ((d.speed & 7) == 5) step = (d.speed & 8) ? -4 : -1;
                    tape_move(device == 0xC8 ? 0 : 1, step);
                }
            }
            if (device == 0x01) printer_low = a;
            break;
        default: break;
        }
    }

    // ---- one instruction -------------------------------------------
    uint8_t op = 0;
    void step() {
        if (!machine_on || halted) return;
        op = fetch();
        if (op == 0x00 || op == 0x01 || (op & 0xFE) == 0x00 && false) { halted = true; return; }
        switch (op >> 6) {
        case 0: group0(); break;
        case 1: group1(); break;
        case 2: group2(); break;
        default: group3(); break;
        }
        tape_tick();
    }

    void group0() {
        int kind = op & 7, reg = (op >> 3) & 7;
        switch (kind) {
        case 0: { uint8_t v = r(reg) + 1; wr(reg, v); set_flags(v, false, 0); break; }
        case 1: { uint8_t v = r(reg) - 1; wr(reg, v); set_flags(v, false, 0); break; }
        case 2:
            switch (reg) {
            case 0: carry = (a >> 7) & 1; a = (a << 1) | carry; break;
            case 1: carry = a & 1; a = (a >> 1) | (carry << 7); break;
            case 2: { int old = carry; carry = (a >> 7) & 1; a = (a << 1) | old; break; }
            case 3: { int old = carry; carry = a & 1; a = (a >> 1) | (old << 7); break; }
            default: break;
            }
            break;
        case 3: {   // RTc / RFc: 00 FFF 011, bit 5 = true/false
            int flags4[4] = {carry, zero, sign, parity};
            if ((op & 0x20) ? flags4[reg & 3] : !flags4[reg & 3]) sp = (sp - 1) & 7;
            break;
        }
        case 4: alu(reg, fetch()); break;
        case 5: sp = (sp + 1) & 7; ring[sp] = op & 0x38; break;
        case 6: {
            uint8_t imm = fetch();
            if (reg == 7) mem_write(hl(), imm); else wr(reg, imm);
            break;
        }
        default: sp = (sp - 1) & 7; break;   // RET
        }
    }

    void group1() {
        int kind = op & 7;
        if (kind == 0 || kind == 2) {
            uint16_t lo = fetch(), hi = fetch();
            int cc = (op >> 3) & 7;
            if (cond(cc)) {
                if (kind == 2) sp = (sp + 1) & 7;
                ring[sp] = ((hi << 8) | lo) & MASK;
            }
        } else if (kind == 4) {
            uint16_t lo = fetch(), hi = fetch();
            ring[sp] = ((hi << 8) | lo) & MASK;
        } else if (kind == 6) {
            uint16_t lo = fetch(), hi = fetch();
            sp = (sp + 1) & 7;
            ring[sp] = ((hi << 8) | lo) & MASK;
        } else {
            int port = (op >> 1) & 0x1F;      // INP 0-7 and OUT 8-31
            if ((op & 0x30) == 0) a = io_in(port); else io_out(port);
        }
    }

    void group2() {
        int kind = (op >> 3) & 7, reg = op & 7;
        alu(kind, reg == 7 ? mem_read(hl()) : r(reg));
    }

    void alu(int kind, uint8_t v) {
        int result;
        switch (kind) {
        case 0: result = a + v; set_flags(result, true, result > 0xFF); a = result & 0xFF; break;
        case 1: result = a + v + carry; set_flags(result, true, result > 0xFF); a = result & 0xFF; break;
        case 2: result = a - v; set_flags(result, true, result < 0); a = result & 0xFF; break;
        case 3: result = a - v - carry; set_flags(result, true, result < 0); a = result & 0xFF; break;
        case 4: a &= v; set_flags(a, true, 0); break;
        case 5: a ^= v; set_flags(a, true, 0); break;
        case 6: a |= v; set_flags(a, true, 0); break;
        default: result = a - v; set_flags(result, true, a < v); break;
        }
    }

    void group3() {
        int dest = (op >> 3) & 7, src = op & 7;
        if (dest == 7 && src == 7) { halted = true; return; }
        uint8_t v = src == 7 ? mem_read(hl()) : r(src);
        if (dest == 7) mem_write(hl(), v); else wr(dest, v);
    }
};

static bool load_hex(const char *path, uint8_t *dst, size_t count) {
    FILE *f = fopen(path, "r");
    if (!f) return false;
    for (size_t i = 0; i < count; i++) {
        unsigned v;
        if (fscanf(f, "%x", &v) != 1) { fclose(f); return false; }
        dst[i] = (uint8_t)v;
    }
    fclose(f);
    return true;
}

int main(int argc, char **argv) {
    const char *rom6k = nullptr, *rombank = nullptr;
    long steps = 1000;
    int key = -1;
    long key_at = -1;
    std::vector<std::pair<long,int> > keys;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--rom6k")) rom6k = argv[++i];
        else if (!strcmp(argv[i], "--rombank")) rombank = argv[++i];
        else if (!strcmp(argv[i], "--steps")) steps = atol(argv[++i]);
        else if (!strcmp(argv[i], "--key")) key = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--key-at")) key_at = atol(argv[++i]);
        else if (!strcmp(argv[i], "--keys")) {
            // --keys "CODE@STEP,CODE@STEP,..."
            char *val = (char *)argv[++i];
            while (*val) {
                char *comma = strchr(val, ',');
                if (comma) *comma = 0;
                char *at = strchr(val, '@');
                if (at) {
                    *at = 0;
                    long step = atol(at + 1);
                    int code = atoi(val);
                    keys.push_back(std::make_pair(step, code));
                }
                if (!comma) break;
                val = comma + 1;
            }
        }
    }
    if (key >= 0 && key_at >= 0) keys.push_back(std::make_pair(key_at, key));
    Machine m;
    memset(m.rom6k, 0, sizeof m.rom6k);
    memset(m.ram, 0, sizeof m.ram);
    m.rombank.assign(0x8000, 0);
    if (!rom6k || !load_hex(rom6k, m.rom6k, sizeof m.rom6k)) { fprintf(stderr, "bad --rom6k\n"); return 2; }
    if (!rombank || !load_hex(rombank, m.rombank.data(), m.rombank.size())) { fprintf(stderr, "bad --rombank\n"); return 2; }
    for (auto &d : m.tape) d.cells.assign(16384, 0x100);

    m.power = true;
    m.machine_on = true;          // START pressed
    // The 8008 starts at PC 0 and executes the 8008 reset/interrupt sequence
    // before reaching the firmware entry point; the RTL's first trace lines
    // (0100, 17EA, ...) follow the same path, so no PC preload is used.
    for (long n = 0; n < steps; n++) {
        for (size_t ki = 0; ki < keys.size(); ki++)
            if (n == keys[ki].first) m.key_queue.push_back((uint8_t)keys[ki].second);
        m.step();
        printf("op=%02X %04X %02X %d%d%d%d %d", m.op, m.pc(), m.a, m.carry, m.zero, m.sign, m.parity,
               m.bank);
        for (int k = 0; k < 6; k++) printf(" %02X", m.regs[k]);
        printf("\n");
    }
    unsigned digest = 0;
    for (int i = 0; i < 8192; i++) digest = digest * 31u + m.ram[i];
    fprintf(stderr, "ram digest %08X\n", digest);
    return 0;
}
