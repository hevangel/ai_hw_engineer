// AMD-645 checks, included by tb_main.cpp.

static void sb_w(Bench &b, int fn, int reg, int v) {
    b.sb_cfg(fn, reg & 0xfc, true, 1 << (reg & 3), uint32_t(v) << 8 * (reg & 3));
}
static int sb_r(Bench &b, int fn, int reg) {
    return b.sb_cfg(fn, reg & 0xfc, false, 0xf, 0) >> 8 * (reg & 3) & 0xff;
}
static void iow(Bench &b, int port, int v) { b.sb_io(port, true, v); }
static int ior(Bench &b, int port) { return b.sb_io(port, false, 0); }
static void sb_enable(Bench &b) {          // PM at 5000h, USB E000h, IDE F000h
    sb_w(b, 3, 0x21, 0x50); sb_w(b, 3, 0x04, 0x01);
    sb_w(b, 2, 0x20, 0x00); sb_w(b, 2, 0x21, 0xe0); sb_w(b, 2, 0x04, 0x01);
    sb_w(b, 1, 0x20, 0x00); sb_w(b, 1, 0x21, 0xf0); sb_w(b, 1, 0x04, 0x05);
}

static void test_sb_config(Bench &b) {
    // Non-zero defaults from 21095B tables 6-10 to 6-21.
    const std::map<int, int> f[4] = {
        {{0x00, 0x06}, {0x01, 0x11}, {0x02, 0x86}, {0x03, 0x05}, {0x04, 0x0f}, {0x07, 0x02},
         {0x0a, 0x01}, {0x0b, 0x06}, {0x0e, 0x80}, {0x48, 0x01}, {0x4a, 0x04}, {0x4f, 0x03},
         {0x50, 0x24}, {0x59, 0x04}, {0x5a, 0x05}},
        {{0x00, 0x06}, {0x01, 0x11}, {0x02, 0x71}, {0x03, 0x05}, {0x04, 0x80}, {0x06, 0x80},
         {0x07, 0x02}, {0x09, 0x8a}, {0x0a, 0x01}, {0x0b, 0x01}, {0x0d, 0x20}, {0x10, 0xf1},
         {0x11, 0x01}, {0x14, 0xf5}, {0x15, 0x03}, {0x18, 0x71}, {0x19, 0x01}, {0x1c, 0x75},
         {0x1d, 0x03}, {0x20, 0x01}, {0x21, 0xcc}, {0x3c, 0x0e}, {0x40, 0x04}, {0x41, 0x02},
         {0x42, 0x09}, {0x43, 0x3a}, {0x44, 0x68}, {0x46, 0xc0}, {0x48, 0xa8}, {0x49, 0xa8},
         {0x4a, 0xa8}, {0x4b, 0xa8}, {0x4c, 0xff}, {0x4e, 0xff}, {0x4f, 0xff}, {0x50, 3},
         {0x51, 3}, {0x52, 3}, {0x53, 3}, {0x58, 0xa8}, {0x59, 0xa8}, {0x5a, 0xa8},
         {0x5b, 0xa8}, {0x5c, 0xa8}, {0x5d, 0xa8}, {0x5e, 0xa8}, {0x5f, 0xa8}, {0x61, 2},
         {0x69, 2}},
        {{0x00, 0x06}, {0x01, 0x11}, {0x02, 0x38}, {0x03, 0x30}, {0x07, 0x02}, {0x0a, 0x03},
         {0x0b, 0x0c}, {0x0d, 0x16}, {0x20, 0x01}, {0x21, 0x03}, {0x3d, 0x04}, {0x44, 0xc2},
         {0x47, 0x0c}, {0x60, 0x10}, {0xc1, 0x20}},
        {{0x00, 0x06}, {0x01, 0x11}, {0x02, 0x40}, {0x03, 0x30}, {0x06, 0x80}, {0x07, 0x02},
         {0x0d, 0x16}, {0x20, 0x01}, {0x40, 0xc0}}};
    for (int fn = 0; fn < 4; fn++)
        for (int o = 0; o < 256; o++) {
            const int want = f[fn].count(o) ? f[fn].at(o) : 0;
            const int got = sb_r(b, fn, o);
            CHECK(got == want, "AMD-645 %d:%02x reads %02x, want %02x", fn, o, got, want);
        }
    CHECK(b.sb_cfg(4, 0, false, 0xf, 0) == 0xffffffffu, "function 4 absent");
    // 48h bits 1 and 2 hide the IDE and USB functions.
    sb_w(b, 0, 0x48, 0x07);
    CHECK(sb_r(b, 1, 0) == 0xff && sb_r(b, 2, 0) == 0xff && sb_r(b, 3, 0) == 0x06, "disable");
    sb_w(b, 0, 0x48, 0x01);
    // Function 3 class code read values (61h-63h, write only).
    sb_w(b, 3, 0x61, 0x11); sb_w(b, 3, 0x62, 0x22); sb_w(b, 3, 0x63, 0x33);
    CHECK(sb_r(b, 3, 0x09) == 0x11 && sb_r(b, 3, 0x0a) == 0x22 && sb_r(b, 3, 0x0b) == 0x33
          && sb_r(b, 3, 0x61) == 0, "programmable class code");
}

static void test_sb_legacy(Bench &b) {
    bool claim = false;
    b.sb_io(0x300, false, 0, &claim);
    CHECK(!claim, "unused port claimed");
    // 8254: counter 2, mode 0, loaded low/high, read back after latch.
    iow(b, 0x43, 0xb0); iow(b, 0x42, 0x34); iow(b, 0x42, 0x12);
    iow(b, 0x61, 0x01);
    for (int i = 0; i < 40; i++) { b.d.pit_clk = !b.d.pit_clk; for (int k = 0; k < 4; k++) b.tick(); }
    iow(b, 0x43, 0x80);
    const int lo = ior(b, 0x42), hi = ior(b, 0x42);
    const int count = hi << 8 | lo;
    CHECK(count < 0x1234 && count > 0x1234 - 24, "timer 2 count %04x", count);
    CHECK((ior(b, 0x61) & 0x0f) == 0x01, "port 61h");
    // MC146818 RTC RAM through 70h/71h; bit 7 of 70h masks NMI.
    for (int i = 0x0e; i < 0x40; i++) { iow(b, 0x70, i); iow(b, 0x71, i ^ 0x5a); }
    int bad = 0;
    for (int i = 0x0e; i < 0x40; i++) { iow(b, 0x70, i); bad += ior(b, 0x71) != (i ^ 0x5a); }
    CHECK(bad == 0, "%d CMOS bytes wrong", bad);
    iow(b, 0x70, 0x8f); CHECK(b.d.nmi_mask, "NMI mask");
    // DMA page registers and controller address registers.
    for (int p = 0; p < 16; p++) iow(b, 0x80 + p, 0xc0 + p);
    for (int p = 0; p < 16; p++) CHECK(ior(b, 0x80 + p) == 0xc0 + p, "page register %x", p);
    iow(b, 0x0c, 0); iow(b, 0x02, 0x78); iow(b, 0x02, 0x56);
    iow(b, 0x0c, 0);
    const int a0 = ior(b, 0x02), a1 = ior(b, 0x02);
    CHECK(a0 == 0x78 && a1 == 0x56, "8237 channel 1 address %02x%02x", a1, a0);
    // Port 92h: A20 and fast reset (enabled by 41h bit 5).
    iow(b, 0x92, 0x02); CHECK(b.d.a20gate, "A20 gate");
    int pulses = 0;
    auto reset_write = [&]() {
        b.d.io_addr = 0x92; b.d.io_we = 1; b.d.io_wdata = 3; b.d.io_req = 1;
        for (int i = 0; i < 6; i++) { b.tick(); pulses += b.d.cpu_init; if (b.d.io_ack) b.d.io_req = 0; }
    };
    reset_write(); CHECK(pulses == 0, "fast reset without enable");
    iow(b, 0x92, 0x02); sb_w(b, 0, 0x41, 0x20);
    reset_write(); CHECK(pulses == 1, "fast reset pulses %d", pulses);
    // ELCR only with 47h bit 5; IRQ 0-2, 8, 13 stay edge.
    b.sb_io(0x4d0, false, 0, &claim); CHECK(!claim, "ELCR disabled");
    sb_w(b, 0, 0x47, 0x20);
    iow(b, 0x4d0, 0xff); iow(b, 0x4d1, 0xff);
    CHECK(ior(b, 0x4d0) == 0xf8 && ior(b, 0x4d1) == 0xde, "ELCR");
    // Keyboard controller and IDE task files are external.
    b.d.io_addr = 0x64; b.d.io_req = 1; b.d.eval(); CHECK(b.d.kbc_cs, "KBC select"); b.d.io_req = 0;
    b.d.io_addr = 0x1f7; b.d.io_req = 1; b.d.eval(); CHECK(b.d.ide_cs == 0, "IDE disabled");
    b.d.io_req = 0;
    sb_w(b, 1, 0x04, 0x01); sb_w(b, 1, 0x40, 0x07);
    b.d.io_req = 1; b.d.eval(); CHECK(b.d.ide_cs == 1, "primary select");
    b.d.io_addr = 0x376; b.d.eval(); CHECK(b.d.ide_cs == 2, "secondary select");
    b.d.io_req = 0;
}

static void pic_init(Bench &b) {
    const int seq[][2] = {{0x20, 0x11}, {0x21, 0x08}, {0x21, 0x04}, {0x21, 0x01}, {0x21, 0x00},
                          {0xa0, 0x11}, {0xa1, 0x70}, {0xa1, 0x02}, {0xa1, 0x01}, {0xa1, 0x00}};
    for (auto &s : seq) iow(b, s[0], s[1]);
}
// Two INTA# pulses; the vector is driven during the second.
static int inta(Bench &b) {
    int v = 0xff;
    for (int p = 0; p < 2; p++) {
        b.d.inta_n = 0;
        for (int i = 0; i < 3; i++) b.tick();
        v = b.d.int_vector;
        b.d.inta_n = 1;
        for (int i = 0; i < 3; i++) b.tick();
    }
    return v;
}
static void eoi(Bench &b) { iow(b, 0xa0, 0x20); iow(b, 0x20, 0x20); }

static void test_sb_irq(Bench &b) {
    pic_init(b);
    for (int i = 0; i < 10; i++) b.tick();
    if (b.d.intr) { inta(b); eoi(b); }
    // PIRQA#-D# to IRQ 9, 10, 11, 12 (55h-57h), MIRQ0 to IRQ 5.
    sb_w(b, 0, 0x55, 0xc5); sb_w(b, 0, 0x56, 0x9a); sb_w(b, 0, 0x57, 0xb0);
    for (int line = 0; line < 5; line++) {
        if (line < 4) b.d.pirq_n = 0xf & ~(1 << line); else b.d.mirq = 1;
        for (int i = 0; i < 6; i++) b.tick();
        CHECK(b.d.intr, "no interrupt for line %d", line);
        const int irq = line < 4 ? 9 + line : 5;
        const int want = irq < 8 ? 0x08 + irq : 0x70 + irq - 8;
        const int got = inta(b);
        CHECK(got == want, "line %d vector %02x, want %02x", line, got, want);
        b.d.pirq_n = 0xf; b.d.mirq = 0;
        for (int i = 0; i < 6; i++) b.tick();
        eoi(b);
        CHECK(!b.d.intr, "interrupt stuck after line %d", line);
    }
    // ELCR level mode: a request still asserted after EOI interrupts again;
    // an edge-mode line does not.
    sb_w(b, 0, 0x47, 0x20);
    for (int level = 0; level < 2; level++) {
        iow(b, 0x4d1, level ? 0x02 : 0x00);         // IRQ 9
        b.d.pirq_n = 0xe;
        for (int i = 0; i < 6; i++) b.tick();
        CHECK(inta(b) == 0x71, "IRQ 9 vector");
        eoi(b);
        for (int i = 0; i < 8; i++) b.tick();
        CHECK(bool(b.d.intr) == bool(level), "IRQ 9 %s retrigger", level ? "level" : "edge");
        b.d.pirq_n = 0xf;
        for (int i = 0; i < 8; i++) b.tick();
        CHECK(!b.d.intr, "request withdrawn");
    }
    sb_w(b, 0, 0x47, 0x00);
    // ISA lines and the IDE channels on 14 and 15.
    for (int c = 0; c < 2; c++) {
        b.d.ide_irq = 1 << c;
        for (int i = 0; i < 6; i++) b.tick();
        CHECK(inta(b) == 0x76 + c, "IDE channel %d interrupt", c);
        b.d.ide_irq = 0; for (int i = 0; i < 6; i++) b.tick(); eoi(b);
    }
}

static void test_sb_dma(Bench &b) {
    // Channel 2: single-mode write to memory at 0x123456.
    iow(b, 0x0d, 0); iow(b, 0xd6, 0xc0); iow(b, 0xd4, 0x00);   // cascade on ch 4
    iow(b, 0x0c, 0); iow(b, 0x04, 0x56); iow(b, 0x04, 0x34);
    iow(b, 0x05, 0x01); iow(b, 0x05, 0x00); iow(b, 0x81, 0x12);
    iow(b, 0x0b, 0x46); iow(b, 0x0a, 0x02);
    b.d.dreq = 1 << 2;
    std::vector<uint32_t> addrs;
    bool was = false;
    for (int i = 0; i < 80; i++) {
        b.tick();
        b.d.dma_hlda = b.d.dma_hrq;
        b.d.eval();
        const bool w = !b.d.dma_memw_n;
        if (w && !was) addrs.push_back(b.d.dma_addr);
        was = w;
        if (addrs.size() == 2) b.d.dreq = 0;
    }
    CHECK(addrs.size() == 2 && addrs[0] == 0x123456 && addrs[1] == 0x123457,
          "8-bit DMA: %zu transfers, first %06x", addrs.size(), addrs.empty() ? 0 : addrs[0]);
    // Channel 5: word address, page bit 0 dropped.
    iow(b, 0xd8, 0); iow(b, 0xc4, 0x00); iow(b, 0xc4, 0x10); iow(b, 0xc6, 0); iow(b, 0xc6, 0);
    iow(b, 0x8b, 0x35); iow(b, 0xd6, 0x45); iow(b, 0xd4, 0x01);
    b.d.dreq = 1 << 5;
    uint32_t first = 0;
    for (int i = 0; i < 80 && !first; i++) {
        b.tick(); b.d.dma_hlda = b.d.dma_hrq; b.d.eval();
        if (!b.d.dma_memw_n) first = b.d.dma_addr;
    }
    CHECK(first == 0x342000, "16-bit DMA address %06x", first);
    b.d.dreq = 0;
}

// Drive one bus-master channel against a memory image and a drive FIFO.
static void test_sb_ide(Bench &b) {
    sb_enable(b);
    for (int ch = 0; ch < 2; ch++) {
        const int io = 0xf000 + 8 * ch;
        for (int to_mem = 0; to_mem < 2; to_mem++) {
            std::map<uint32_t, uint32_t> mem;
            // Two regions: 6 bytes at 0x1002, then 12 bytes at 0x2000 (end).
            mem[0x100] = 0x1002; mem[0x104] = 6;
            mem[0x108] = 0x2000; mem[0x10c] = 0x8000000cu;
            std::vector<uint16_t> drive, expect;
            for (int i = 0; i < 9; i++) expect.push_back(0x1100 * (i + 1) + ch);
            const uint32_t at[9] = {0x1002, 0x1004, 0x1006, 0x2000, 0x2002, 0x2004,
                                    0x2006, 0x2008, 0x200a};
            if (!to_mem)
                for (int i = 0; i < 9; i++)
                    mem[at[i] & ~3u] |= uint32_t(expect[i]) << 8 * (at[i] & 2);
            iow(b, io + 4, 0x00); iow(b, io + 5, 0x01); iow(b, io + 6, 0); iow(b, io + 7, 0);
            iow(b, io + 2, 0x66);                        // clear, both capable
            iow(b, io + 0, to_mem ? 0x09 : 0x01);
            CHECK(ior(b, io + 2) == 0x61, "active %02x", ior(b, io + 2));
            size_t n = 0;
            for (int i = 0; i < 600; i++) {
                const int req = b.d.ide_mem_req >> ch & 1;
                const uint32_t a = b.d.ide_mem_addr >> 32 * ch;
                b.d.ide_mem_rdata = mem[a];
                b.d.ide_mem_ack = req << ch;
                b.d.ide_dmarq = (n < 9) << ch;
                b.d.ide_dd_i = uint32_t(n < 9 ? expect[n] : 0) << 16 * ch;
                b.d.eval();
                const bool dior = b.d.ide_dior >> ch & 1, diow = b.d.ide_diow >> ch & 1;
                const uint16_t out = b.d.ide_dd_o >> 16 * ch;
                if (req && (b.d.ide_mem_we >> ch & 1)) {
                    const int be = b.d.ide_mem_be >> 4 * ch & 0xf;
                    const uint32_t wd = b.d.ide_mem_wdata >> 32 * ch;
                    for (int k = 0; k < 4; k++)
                        if (be >> k & 1) mem[a] = (mem[a] & ~(0xffu << 8 * k)) | (wd & (0xffu << 8 * k));
                }
                b.tick();
                if (dior || diow) { if (diow) drive.push_back(out); n++; }
                b.d.ide_mem_ack = 0;
                if (n == 9 && !(b.d.ide_mem_req >> ch & 1) && i > 100) break;
            }
            for (int i = 0; i < 4; i++) b.tick();
            if (to_mem) {
                int bad = 0;
                for (int i = 0; i < 9; i++)
                    bad += uint16_t(mem[at[i] & ~3u] >> 8 * (at[i] & 2)) != expect[i];
                CHECK(n == 9 && bad == 0, "ch %d read: %zu words, %d wrong", ch, n, bad);
                CHECK((mem[0x1000] & 0xffff) == 0, "write outside the region");
            } else
                CHECK(drive == expect, "ch %d write: %zu words", ch, drive.size());
            CHECK(ior(b, io + 2) == 0x60, "status after transfer %02x", ior(b, io + 2));
            b.d.ide_irq = 1 << ch; b.tick(); b.tick();
            CHECK(ior(b, io + 2) == 0x64, "interrupt bit");
            b.d.ide_irq = 0;
            iow(b, io + 2, 0x64); iow(b, io + 0, 0);
            CHECK(ior(b, io + 2) == 0x60, "interrupt cleared");
        }
    }
    // UDMA CRC: seed 4ABAh, x^16 + x^12 + x^5 + 1, MSB first.
    b.d.crc_init = 1; b.tick(); b.d.crc_init = 0;
    uint16_t c = 0x4aba;
    CHECK(b.d.crc == c, "CRC seed");
    b.d.crc_en = 1;
    for (int i = 0; i < 64; i++) {
        const uint16_t w = i * 0x1234 + 7;
        b.d.crc_data = w; b.tick();
        for (int k = 15; k >= 0; k--)
            c = (c << 1) ^ (((c >> 15) ^ (w >> k)) & 1 ? 0x1021 : 0);
    }
    b.d.crc_en = 0;
    CHECK(b.d.crc == c, "CRC %04x, want %04x", b.d.crc, c);
}

static void test_sb_usb_pm(Bench &b) {
    sb_enable(b);
    // USB: frame counter runs at 12,000 bit times, ports report connection.
    CHECK(ior(b, 0xe00c) == 0x40 && ior(b, 0xe010) == 0x80, "UHCI defaults");
    b.d.usb_connected = 1; b.tick(); b.tick();
    CHECK(ior(b, 0xe010) == 0x83 && ior(b, 0xe012) == 0x80, "connect %02x", ior(b, 0xe010));
    iow(b, 0xe010, 0x02); CHECK(ior(b, 0xe010) == 0x81, "change bit cleared");
    b.d.usb_tick = 1;
    iow(b, 0xe000, 0x01);
    int sofs = 0, first = -1, second = -1;
    for (int i = 0; i < 36100; i++) {
        b.tick();
        if (b.d.usb_sof) { if (first < 0) first = i; else if (second < 0) second = i; sofs++; }
    }
    CHECK(sofs == 3 && second - first == 12000, "frames %d, period %d", sofs, second - first);
    CHECK(ior(b, 0xe006) == 3, "frame number");
    iow(b, 0xe000, 0x02);
    CHECK(ior(b, 0xe006) == 0 && ior(b, 0xe002) == 0x20, "host controller reset");

    // ACPI: the 24-bit PM timer counts 3.579545 MHz ticks.
    b.d.pm_tick = 1;
    auto tmr = [&]() { uint32_t v = 0; for (int i = 0; i < 3; i++) v |= ior(b, 0x5008 + i) << 8 * i; return v; };
    const uint32_t t0 = ior(b, 0x5008);
    for (int i = 0; i < 100; i++) b.tick();
    const uint32_t t1 = ior(b, 0x5008);
    CHECK(((t1 - t0) & 0xff) == 104, "PM timer advanced %u", (t1 - t0) & 0xff);
    // Bit 23 toggling sets TMR_STS; SCI needs TMR_EN and SCI_EN.
    iow(b, 0x5000, 0xff); iow(b, 0x5001, 0xff);
    for (int i = 0; i < (1 << 23) + 10; i++) b.raw_tick();
    b.d.pm_tick = 0;
    CHECK(ior(b, 0x5000) & 1, "timer status");
    CHECK(tmr() < (1u << 24) && ior(b, 0x500b) == 0, "24-bit timer");
    CHECK(!b.d.sci && !b.d.smi, "events masked");
    iow(b, 0x5002, 0x01); CHECK(!b.d.sci, "SCI_EN clear");
    iow(b, 0x5004, 0x01); CHECK(b.d.sci, "SCI");
    iow(b, 0x5000, 0x01); CHECK(!b.d.sci, "status cleared");
    // Power button and RTC bits; SMI instead of SCI when SCI_EN is clear.
    iow(b, 0x5004, 0x00); iow(b, 0x5003, 0x01); iow(b, 0x502c, 0x01);
    b.d.pwrbtn_n = 0; b.tick(); b.tick(); b.d.pwrbtn_n = 1;
    CHECK((ior(b, 0x5001) & 1) && b.d.smi && !b.d.sci, "power button SMI");
    iow(b, 0x5001, 0x01); CHECK(!b.d.smi, "cleared");
    // General-purpose events and the software SMI port.
    b.d.gp_event = 0x200; b.tick(); b.d.gp_event = 0; b.tick();
    CHECK(ior(b, 0x5021) == 0x02, "USB resume event");
    iow(b, 0x5023, 0x02); iow(b, 0x5004, 0x01); CHECK(b.d.sci, "GP SCI");
    iow(b, 0x5021, 0x02); CHECK(!b.d.sci, "GP cleared");
    iow(b, 0x502a, 0x40); iow(b, 0x502f, 0xa5);
    CHECK(b.d.smi && ior(b, 0x502f) == 0xa5 && (ior(b, 0x5028) & 0x40), "software SMI");
    // SLP_EN is write only and pulses the sleep request with SLP_TYP.
    b.d.io_addr = 0x5005; b.d.io_we = 1; b.d.io_wdata = 0x34; b.d.io_req = 1;
    int slept = 0, type = -1;
    for (int i = 0; i < 8; i++) {
        b.tick();
        if (b.d.sleep_req) { slept++; type = b.d.sleep_type; }
        if (b.d.io_ack) b.d.io_req = 0;
    }
    CHECK(slept == 1 && type == 5 && ior(b, 0x5005) == 0x14, "sleep %d type %d", slept, type);
}
