#include "Vamd_am9513.h"
#include "verilated.h"
#if VM_COVERAGE
#include "verilated_cov.h"
#endif

#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <string>

#ifndef AM9513_REV_A
#define AM9513_REV_A 0
#endif

namespace {
unsigned checks = 0;
void eq(const std::string &label, unsigned value, unsigned expected) {
    ++checks;
    if (value != expected) {
        std::cerr << label << ": expected 0x" << std::hex << expected
                  << ", got 0x" << value << '\n';
        std::exit(EXIT_FAILURE);
    }
}

class Bench {
public:
    Vamd_am9513 dut;
    bool wide = false;
    unsigned aux = 0xff00;

    void tick() {
        dut.clk = 0;
        dut.eval();
        dut.clk = 1;
        dut.eval();
    }

    void reset() {
        wide = false;
        aux = 0xff00;
        dut.cs_n = dut.rd_n = dut.wr_n = 1;
        dut.c_d = 0;
        dut.f1 = dut.src = dut.gate = 0;
        dut.db_i = aux;
        dut.rst_n = 0;
        tick();
        tick();
        dut.rst_n = 1;
        tick();
    }

    void write(bool control, unsigned value, unsigned clocks = 1) {
        dut.c_d = control;
        dut.cs_n = dut.wr_n = 0;
        dut.db_i = wide ? value : aux | (value & 0xff);
        for (unsigned i = 0; i < clocks; ++i) {
            tick();
            eq("write does not drive data lanes", dut.db_oe, 0);
        }
        dut.cs_n = dut.wr_n = 1;
        dut.db_i = aux;
        tick();
    }

    void cmd(unsigned value, unsigned clocks = 1) {
        write(true, 0xff00 | value, clocks);
        if (value == 0xef)
            wide = true;
        if (value == 0xff || value == 0xe7)
            wide = false;
    }

    unsigned read(bool control, unsigned clocks = 1) {
        dut.cs_n = dut.rd_n = 0;
        dut.c_d = control;
        unsigned value = 0;
        for (unsigned i = 0; i < clocks; ++i) {
            tick();
            eq("read byte enables", dut.db_oe, wide ? 3 : 1);
            if (i && !control)
                eq("held data read stable", dut.db_o, value);
            value = dut.db_o;
        }
        dut.rd_n = dut.cs_n = 1;
        tick();
        eq("released read tri-states lanes", dut.db_oe, 0);
        return value;
    }

    void word(unsigned value) {
        write(false, value);
        if (!wide)
            write(false, value >> 8);
    }

    unsigned word() {
        const unsigned lo = read(false);
        return wide ? lo : lo | (read(false) << 8);
    }

    void reg(unsigned pointer, unsigned value) {
        cmd(pointer);
        word(value);
    }

    unsigned reg(unsigned pointer) {
        cmd(pointer);
        return word();
    }

    unsigned saved(unsigned counter = 1) {
        cmd(0xa0 | (1u << (counter - 1)));
        return reg(0x10 | counter);
    }

    void setup(unsigned mode, unsigned load, unsigned counter = 1) {
        reg(counter, mode);
        reg(0x08 | counter, load);
        cmd(0x60 | (1u << (counter - 1)));
    }

    void gate(unsigned bits) {
        dut.gate = bits;
        tick();
    }

    void source(unsigned bits = 1, bool rising = true) {
        dut.src = rising ? 0 : bits;
        tick();
        dut.src = rising ? bits : 0;
        tick();
    }

    void osc(unsigned count = 1) {
        for (unsigned i = 0; i < count; ++i) {
            dut.f1 = 0;
            tick();
            dut.f1 = 1;
            tick();
        }
    }
};

void host(Bench &b) {
    b.reset();
    eq("power reset mode", b.reg(0x01), 0x0b00);
    eq("power reset master mode", b.reg(0x17), 0);
    b.cmd(0x09);
    b.write(false, 0x34, 5);
    eq("after first data byte status", b.read(true), 0);
    b.write(false, 0x12);
    b.word(0x5678);
    b.word(0x0b08);
    eq("byte sequencing", b.reg(0x09), 0x1234);
    eq("element cycle Hold", b.reg(0x11), 0x5678);
    eq("element cycle next counter", b.reg(0x02), 0x0b08);
    b.cmd(0x1d);
    b.word(0x1111);
    b.word(0x2222);
    eq("hold cycle wraps from counter 5", b.reg(0x11), 0x2222);
    eq("hold cycle aliases element Hold", b.reg(0x15), 0x1111);

    b.cmd(0x07);
    b.word(0x1357);
    b.word(0x2468);
    b.word(0x0080);
    b.word(0x1122);
    eq("control cycle wraps to Alarm 1", b.reg(0x07), 0x1122);
    eq("Alarm 2 pointer", b.reg(0x0f), 0x2468);
    eq("master register pointer", b.reg(0x17), 0x0080);
    b.cmd(0x1f);
    eq("status via data port", b.read(false), 1);
    eq("status high-byte position", b.read(false), 0);
    eq("status remains selected", b.read(false), 1);

    b.cmd(0xe8);
    b.cmd(0x0a);
    b.word(0xbeef);
    b.word(0xabcd);
    b.cmd(0x0a);
    eq("read low lane, repeated RD samples", b.read(false, 4), 0xcd);
    eq("read high byte with MM14 set", b.read(false), 0xab);
    eq("MM14 holds address and wraps byte phase", b.word(), 0xabcd);
    b.cmd(0xef);
    eq("MM13 and MM14 set", b.reg(0x17), 0x6080);
    b.reg(0x09, 0xbeef);
    b.cmd(0x09);
    b.cmd(0x00);
    b.cmd(0x06);
    b.cmd(0xf0);
    eq("reserved pointer and command preserve selection", b.read(false), 0xbeef);
    b.dut.cs_n = 1;
    b.dut.wr_n = 0;
    b.dut.c_d = 1;
    b.dut.db_i = 0xffff;
    b.tick();
    b.dut.wr_n = 1;
    b.tick();
    eq("unselected write ignored", b.reg(0x17), 0x6080);
    b.cmd(0xe0);
    b.cmd(0xee);
    eq("FOUT gate set and pointer control clear", b.reg(0x17), 0x3080);
    b.cmd(0xe6);
    b.cmd(0xe7);
    eq("8-bit bus restored", b.reg(0x17), 0x0080);
}

void commands(Bench &b) {
    b.reset();
    b.cmd(0xef);
    b.reg(0x09, 0x0100);
    b.cmd(0x41);
    eq("load without arm", b.saved(), 0x0100);
    b.osc(3);
    eq("unarmed counter does not count", b.saved(), 0x0100);
    b.cmd(0x21);
    b.osc(16);
    eq("reset Mode counts down", b.saved(), 0x00f0);
    b.cmd(0x81);
    b.osc();
    eq("disarm and save", b.reg(0x11), 0x00f0);
    b.cmd(0xf1, 5);
    eq("one STEP per strobe", b.saved(), 0x00ef);
    b.cmd(0x61);
    b.osc();
    b.cmd(0xc1);
    b.osc();
    eq("load and arm, then disarm without save", b.reg(0x11), 0x00ef);
    eq("disarm freezes counter", b.saved(), 0x00ff);
    b.reg(1, 0x0b02);
    b.cmd(0xe9);
    eq("SET toggle drives OUT1", b.dut.out, 1);
    eq("status OUT1 in bit 1", b.read(true), 3);
    b.cmd(0xe1);
    eq("CLEAR toggle drives OUT1 low", b.dut.out, 0);
    eq("toggle commands preserve Hold", b.reg(0x11), 0x00ff);
    b.reg(7, 0x4321);
    b.cmd(1);
    b.cmd(0xff);
    b.word(0x0b08);
    eq("FF keeps pointer address", b.reg(1), 0x0b08);
    eq("FF resets other modes", b.reg(2), 0x0b00);
    eq("FF clears Load", b.reg(9), 0);
    eq("FF clears Hold", b.reg(0x11), 0);
    eq("FF preserves counter", b.saved(), 0x00ff);
    eq("FF preserves alarm", b.reg(7), 0x4321);
    b.reset();
    eq("rst_n clears previously programmed Load", b.reg(9), 0);
    eq("rst_n restores programmed Mode", b.reg(1), 0x0b00);

    b.reset();
    b.reg(0x09, 4);
    b.reg(0x0a, 8);
    b.cmd(0x63);
    b.osc();
    b.cmd(0x83);
    b.osc();
    eq("masked command counter 1", b.reg(0x11), 3);
    eq("masked command counter 2", b.reg(0x12), 7);
    eq("masked command leaves counter 3 alone", b.saved(3), 0);
}

void basic_timing(Bench &b) {
    b.reset();
    b.setup(0x0b21, 4);
    unsigned pulses = 0;
    for (unsigned i = 1; i <= 400; ++i) {
        b.osc();
        const unsigned out = b.dut.out & 1;
        pulses += out;
        eq("TC on divide-by-4 boundary", out, i % 4 == 0);
    }
    eq("TC pulse count", pulses, 100);
    b.cmd(0xc1);
    eq("DISARM does not truncate TC", b.dut.out, 1);
    b.osc();
    eq("next source edge clears TC", b.dut.out, 0);
    b.osc(7);
    eq("one trailing count then disarm", b.saved(), 3);

    b.reset();
    b.setup(0x0102, 2);
    b.source();
    b.source();
    eq("toggle waits for trailing TC edge", b.dut.out, 0);
    b.source();
    eq("toggle on trailing TC edge", b.dut.out, 1);
    b.source();
    eq("one shot stops after its trailing edge", b.saved(), 1);
    b.reset();
    b.setup(0x0105, 2);
    eq("active-low output idle high", b.dut.out, 1);
    b.source();
    b.source();
    eq("active-low TC", b.dut.out, 0);

    b.reset();
    b.setup(0x8b01, 0x0100);
    b.osc(20);
    eq("level gate low blocks count", b.saved(), 0x0100);
    b.gate(1);
    b.osc();
    eq("level gate high permits count", b.saved(), 0x00ff);
    b.aux &= ~0x100u;
    b.dut.db_i = b.aux;
    b.osc(2);
    eq("auxiliary gate suppresses level gate in 8-bit mode", b.saved(), 0x00ff);
    b.cmd(0xef);
    b.osc();
    eq("upper lane is no longer an auxiliary gate in 16-bit mode", b.saved(), 0x00fe);

    b.reset();
    b.setup(0x1208, 0x0100);
    b.source(2, false);
    eq("selected falling SRC2 clocks upward", b.saved(), 0x0101);
    b.source(1, false);
    eq("other source ignored", b.saved(), 0x0101);
    b.reset();
    b.setup(0x0118, 0x0999);
    b.source();
    eq("packed BCD carry", b.saved(), 0x1000);
    b.reg(1, 0x0114);
    b.source();
    eq("packed BCD borrow", b.saved(), 0x0999);
    eq("high impedance OUT1", b.dut.out_oe & 1, 0);

    b.reset();
    b.setup(0x0100, 3);
    b.reg(7, 3);
    b.reg(0x17, 4);
    eq("output low when disabled", b.dut.out, 0);
    eq("compare override in status before pin buffer", b.read(true) & 2, 0);
    b.reg(1, 0x0101);
    eq("positive comparator match", b.dut.out, 1);
    b.reg(1, 0x0105);
    eq("negative comparator match", b.dut.out, 0);
    b.source();
    eq("negative comparator mismatch", b.dut.out, 1);
}

void gate_modes(Bench &b) {
    // C, F, I, L, O, R and X take a rising GATE1 trigger.
    for (unsigned control : {0x00, 0x20, 0x40, 0x60, 0x80, 0xa0, 0xe0}) {
        b.reset();
        b.reg(0x11, 3);
        b.setup(0xc101 | control, 2);
        b.source();
        eq("edge mode waits before trigger", b.saved(), 2);
        b.gate(1);
        const bool retriggers = control == 0x80 || control == 0xa0;
        if (retriggers)
            b.source();  // first qualified edge reloads
        b.source();
        eq("edge mode counts after trigger", b.saved(),
           (control == 0xe0 && !AM9513_REV_A) ? 2 : 1);
    }

    // C/F ends after one TC, I/L after two. F/L can be triggered again.
    for (unsigned control : {0x00, 0x20, 0x40, 0x60}) {
        b.reset();
        b.reg(0x11, 3);
        b.setup(0xc101 | control, 2);
        b.gate(1);
        b.source();
        b.source();
        eq("first edge-mode TC", b.dut.out, 1);
        eq("first edge-mode reload", b.saved(), (control & 0x40) ? 3 : 2);
        b.source();
        if (control & 0x40) {
            b.source();
            b.source();
            eq("second edge-mode TC", b.dut.out, 1);
            eq("second edge-mode reload uses Load", b.saved(), 2);
            b.source();
        }
        b.source();
        eq("edge-mode trailing count, then wait", b.saved(), 1);
        b.gate(0);
        b.gate(1);
        b.source();
        eq("only repetitive edge modes restart without software ARM",
           b.dut.out, (control & 0x20) != 0);
    }

    // Modes G/H/J/K alternate without an edge trigger. S/V choose by gate.
    for (unsigned mode : {0x0141, 0x8141, 0x0161, 0x8161, 0x01c1, 0x01e1}) {
        b.reset();
        b.reg(0x11, 3);
        b.setup(mode, 2);
        b.gate(1);
        b.source();
        b.source();
        eq("alternate or gate-selected Hold on first TC", b.dut.out, 1);
        eq("Hold reload value", b.saved(), 3);
        if (mode & 0x80)
            b.gate(0);
        b.source();
        b.source();
        b.source();
        eq("second TC", b.dut.out, 1);
        eq("Load reload value", b.saved(), 2);
        if ((mode & 0x8000) != 0)
            b.gate(1);
        b.source();
        b.source();
        eq("only repeat mode produces third TC", b.dut.out, (mode & 0x20) != 0);
    }

    // N/Q: save immediately, then reload on the next qualified source edge.
    for (unsigned mode : {0x8181, 0x81a1}) {
        b.reset();
        b.reg(0x11, 0xaaaa);
        b.setup(mode, 4);
        b.gate(1);
        b.source();
        b.source();
        b.cmd(0x11);  // prefetch 4 saved by the first gate
        b.gate(0);
        b.gate(1);
        eq("retrigger leaves previous prefetch stable", b.word(), 4);
        eq("new pointer fetches hardware-saved count", b.reg(0x11), 3);
        b.source();
        eq("retrigger loads instead of decrementing", b.saved(), 4);
        b.source();
        eq("count resumes after hardware retrigger", b.saved(), 3);
    }

    b.reset();
    b.setup(0x81a1, 4);
    b.gate(1); // leave a retrigger reload pending
    b.dut.src = 1;
    b.cmd(0xf1); // STEP coincides with the first qualified source edge
    eq("STEP takes precedence over a sampled gate reload", b.saved(), 3);
    b.source();
    eq("hardware retrigger still loads on the following source edge", b.saved(), 4);

    b.reset();
    b.reg(0x11, 0xaaaa);
    b.setup(0xc1e1, 4);
    b.gate(1);
    b.source();
    b.gate(0);
    b.gate(1);
    eq("Mode X hardware save is revision-specific", b.reg(0x11),
       AM9513_REV_A ? 3 : 0xaaaa);
    b.source();
    eq("Mode X does not reload at a later gate edge", b.saved(), AM9513_REV_A ? 2 : 4);
}

void clocking(Bench &b) {
    for (unsigned divider : {0, 1, 4}) {
        b.reset();
        if (divider)
            b.reg(0x17, divider << 8);
        unsigned rising = 0;
        bool previous = b.dut.fout;
        for (unsigned i = 0; i < 960; ++i) {
            for (unsigned level : {0, 1}) {
                b.dut.f1 = level;
                b.tick();
                rising += b.dut.fout && !previous;
                previous = b.dut.fout;
            }
        }
        eq("F1 FOUT cycles in 960 oscillator periods", rising, 960 / (divider ? divider : 16));
    }
    for (unsigned divider = 0; divider < 16; ++divider) {
        b.reset();
        b.reg(0x17, (divider << 8) | 0x10); // SRC1, rising-edge divider
        unsigned rising = 0;
        bool previous = b.dut.fout;
        const unsigned cycles = divider ? divider * 64 : 960;
        for (unsigned i = 0; i < cycles; ++i) {
            for (unsigned level : {0, 1}) {
                b.dut.src = level;
                b.tick();
                rising += b.dut.fout && !previous;
                previous = b.dut.fout;
            }
        }
        eq("FOUT ratio " + std::to_string(divider), rising, cycles / (divider ? divider : 16));
        b.cmd(0xee);
        b.source();
        eq("FOUT is forced low", b.dut.fout, 0);
    }
    for (unsigned radix : {0, 0x8000}) {
        b.reset();
        b.reg(0x17, radix | 0x01c0); // divide-by-1 from F2
        unsigned rising = 0;
        bool previous = false;
        for (unsigned i = 0; i < 160; ++i) {
            b.osc();
            rising += b.dut.fout && !previous;
            previous = b.dut.fout;
        }
        eq("frequency scaler F2", rising, radix ? 16 : 10);
    }

    b.reset();
    b.setup(0x0008, 0x0000, 2); // TCN-1 routes TC1 to counter 2
    b.setup(0x0121, 4);
    for (unsigned i = 0; i < 8; ++i)
        b.source();
    b.tick();
    eq("TC1 cascades to counter 2", b.saved(2), 2);

    for (unsigned tod : {1, 2, 3}) {
        b.reset();
        b.reg(0x17, tod);
        b.setup(0x0038, 0, 2); // count minutes upward on TC1
        const unsigned limit = tod == 1 ? 4 : (tod == 2 ? 5 : 9);
        b.setup(0x0139, 0x5990 + limit);
        b.reg(9, 0);
        b.source();
        eq("TOD fast digit and seconds roll over", b.saved(), 0);
        eq("TOD cascades one minute into Counter 2", b.saved(2), 1);
        b.cmd(0xdf);
        b.setup(0x0138, 0x2359, 2);
        b.reg(0x0a, 0);
        b.source();
        eq("TOD hours wrap at 24:00", b.saved(2), 0);
        b.cmd(0xc2);
        b.setup(0x0131, 0);
        b.source();
        eq("TOD down-count wraps to the last fractional tick", b.saved(), 0x5990 + limit);
    }
}
}  // namespace

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Bench b;
    host(b);
    commands(b);
    basic_timing(b);
    gate_modes(b);
    clocking(b);
    b.dut.final();
#if VM_COVERAGE
    VerilatedCov::write("coverage.dat");
#endif
    std::cout << (AM9513_REV_A ? "Am9513A" : "Am9513")
              << ": " << checks << " pin-level checks passed\n";
}
