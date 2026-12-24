// Keyboard controller checks. The scan code translation is compared separately
// against the table in 86Box's source (oracle/diff.py).

static bool kbc_byte(Sys &b, int v, bool mouse = false) {
    for (int i = 0; i < 40; i++) {
        (mouse ? b.d.mouse_data : b.d.kbd_data) = v;
        (mouse ? b.d.mouse_valid : b.d.kbd_valid) = 1;
        b.d.eval();
        const bool taken = mouse ? b.d.mouse_ready : b.d.kbd_ready;
        b.tick();
        if (taken) { b.d.mouse_valid = 0; b.d.kbd_valid = 0; return true; }
    }
    b.d.mouse_valid = 0; b.d.kbd_valid = 0;
    return false;
}
static int kbc_cmd(Sys &b, int c) { b.iow(0x64, c); return b.ior(0x60); }
// Write a port while watching a one-clock output: returns the pulse count.
template <class F>
static int out_watch(Sys &b, int port, int v, F seen) {
    int pulses = 0;
    b.d.host_io = 1; b.d.host_we = 1; b.d.host_addr = port >> 3;
    b.d.host_be = 1 << (port & 7);
    b.d.host_wdata = uint64_t(v) << 8 * (port & 7);
    b.d.host_req = 1;
    for (int i = 0; i < 200; i++) {
        b.tick();
        pulses += seen();
        if (b.d.host_ack) b.d.host_req = 0;
    }
    return pulses;
}

static void test_keyboard(Sys &b) {
    b.d.keylock_n = 1;
    CHECK(kbc_cmd(b, 0xaa) == 0x55, "self test");
    CHECK(kbc_cmd(b, 0xab) == 0x00 && kbc_cmd(b, 0xa9) == 0x00, "interface tests");
    CHECK(b.ior(0x64) == 0x1c, "status %02x", b.ior(0x64));
    b.iow(0x64, 0x60); b.iow(0x60, 0x47);              // translate, both IRQs
    CHECK(kbc_cmd(b, 0x20) == 0x47, "control byte");
    // PIC: keyboard on IRQ1 (vector 09h), mouse on IRQ12 (vector 74h).
    const int seq[][2] = {{0x20, 0x11}, {0x21, 0x08}, {0x21, 0x04}, {0x21, 0x01}, {0x21, 0xf9},
                          {0xa0, 0x11}, {0xa1, 0x70}, {0xa1, 0x02}, {0xa1, 0x01}, {0xa1, 0xef}};
    for (auto &s : seq) b.iow(s[0], s[1]);
    auto settle = [&]() { for (int i = 0; i < 6; i++) b.tick(); };
    auto inta = [&]() {
        int v = 0;
        for (int p = 0; p < 2; p++) {
            b.d.inta_n = 0; settle();
            v = b.d.int_vector;
            b.d.inta_n = 1; settle();
        }
        b.iow(0xa0, 0x20); b.iow(0x20, 0x20);
        return v;
    };
    CHECK(kbc_byte(b, 0x1c), "key byte refused");       // 'A' make
    settle();
    CHECK(b.d.intr, "no IRQ1");
    CHECK((b.ior(0x64) & 0x21) == 0x01, "keyboard output full");
    CHECK(!kbc_byte(b, 0x32), "second byte accepted while the buffer is full");
    CHECK(inta() == 0x09, "IRQ1 vector");
    CHECK(b.ior(0x60) == 0x1e, "set 1 make code");
    kbc_byte(b, 0xf0); kbc_byte(b, 0x1c); settle();
    if (b.d.intr) inta();
    CHECK(b.ior(0x60) == 0x9e, "set 1 break code");
    kbc_byte(b, 0xe0); settle();
    if (b.d.intr) inta();
    CHECK(b.ior(0x60) == 0xe0, "prefix passes");
    CHECK(kbc_byte(b, 0x08, true), "mouse byte");
    settle();
    CHECK((b.ior(0x64) & 0x21) == 0x21 && b.d.intr, "mouse output full");
    CHECK(inta() == 0x74, "IRQ12 vector");
    CHECK(b.ior(0x60) == 0x08, "mouse data");
    // Commands to the devices, disable, loopback.
    int got = -1;
    out_watch(b, 0x60, 0xed, [&] { if (b.d.kbd_tx_valid) got = b.d.kbd_tx; return 0; });
    CHECK(got == 0xed, "keyboard command %d", got);
    got = -1;
    b.iow(0x64, 0xd4);
    out_watch(b, 0x60, 0xf4, [&] { if (b.d.mouse_tx_valid) got = b.d.mouse_tx; return 0; });
    CHECK(got == 0xf4, "mouse command %d", got);
    b.iow(0x64, 0xad);
    CHECK(!kbc_byte(b, 0x1c), "disabled keyboard accepted a byte");
    b.iow(0x64, 0xae);
    b.iow(0x64, 0xd2); b.iow(0x60, 0x77);
    CHECK(b.ior(0x60) == 0x77, "D2 loopback");
    // A20 and reset through the output port.
    b.iow(0x64, 0xd1); b.iow(0x60, 0xdf);
    CHECK(b.d.a20gate, "A20 on");
    CHECK((kbc_cmd(b, 0xd0) & 0x03) == 0x03, "output port");
    b.iow(0x64, 0xd1); b.iow(0x60, 0xdd);
    CHECK(!b.d.a20gate, "A20 off");
    const int pulses = out_watch(b, 0x64, 0xfe, [&] { return int(b.d.cpu_init); });
    CHECK(pulses == 1, "FEh reset pulses %d", pulses);
}

// Every make code, translated; printed for comparison with 86Box's table.
static void dump_translation(Sys &b) {
    b.d.keylock_n = 1;
    b.iow(0x64, 0x60); b.iow(0x60, 0x40);
    for (int c = 0; c < 128; c++) {
        kbc_byte(b, c);
        std::printf("%02x ", b.ior(0x60));
    }
    std::printf("\n");
}

static void task_file_udma(Sys &b, int drive, int mode) {
    b.iow(0x1f6, 0xa0 | drive << 4);
    b.iow(0x1f1, 0x03); b.iow(0x1f2, mode); b.iow(0x1f7, 0xef);
}

static void test_udma(Sys &b) {
    setup(b);
    l2_on(b);
    b.pci_write(7, 1, 0x20, 0xf000, 2);
    b.pci_write(7, 1, 0x04, 0x05);
    b.pci_write(7, 1, 0x40, 0x02);                      // primary channel on
    UdmaDrive u;
    b.udma = &u;
    int n = 0;
    auto run = [&](bool to_mem, int rate, int cyc, int pause, uint32_t buf) {
        u = UdmaDrive();
        u.to_mem = to_mem; u.rate = rate; u.pause_at = pause; u.total = 100;
        for (int i = 0; i < 100; i++) u.give.push_back(0x8000 + 257 * i + n);
        n++;
        // two regions so a PRD boundary falls inside the burst
        b.mem32w(0x1000, buf); b.mem32w(0x1004, 60);
        b.mem32w(0x1008, buf + 0x102); b.mem32w(0x100c, 0x80000000u | 140);
        auto half = [&](int i) { return i < 30 ? buf + 2 * i : buf + 0x102 + 2 * (i - 30); };
        if (!to_mem)
            for (int i = 0; i < 100; i++) {
                const uint32_t a = half(i);
                b.cpu(false, true, a & ~7u, 3 << (a & 6), uint64_t(u.give[i]) << 8 * (a & 6));
            }
        (void)cyc;
        start_dma(b, 0x1000, to_mem);
        finish_dma(b);
        int bad = 0;
        if (to_mem)
            for (int i = 0; i < 100; i++) {
                const uint32_t a = half(i);
                bad += uint16_t(b.cpu(false, false, a & ~7u, 0xff, 0) >> 8 * (a & 6)) != u.give[i];
            }
        else {
            bad = u.got.size() != 100;
            for (int i = 0; i < 100 && !bad; i++) bad += u.got[i] != u.give[i];
        }
        CHECK(bad == 0, "UDMA %s rate %d pause %d: %d wrong (%zu words)",
              to_mem ? "in" : "out", rate, pause, bad, u.got.size());
        CHECK(u.crc_errors == 0 && u.bursts == (pause < 0 ? 1 : 2),
              "crc errors %d, bursts %d", u.crc_errors, u.bursts);
    };
    // Enabled by SET FEATURES (method bit 7 = 0, the default).
    task_file_udma(b, 0, 0x42);
    for (int to_mem = 1; to_mem >= 0; to_mem--)
        for (int rate : {1, 2, 5})
            for (int pause : {-1, 37})
                run(to_mem, rate, 3, pause, 0x20000 + 0x1000 * n);
    // Enabled by 53h bits 7 and 6, at each cycle time.
    task_file_udma(b, 0, 0x22);                          // multiword again
    for (int cyc = 0; cyc < 4; cyc++) {
        b.pci_write(7, 1, 0x53, 0xc0 | cyc);
        run(false, 2, cyc, -1, 0x40000 + 0x1000 * cyc);
    }
    b.udma = nullptr;
    // With UDMA off the multiword handshake is used again.
    b.pci_write(7, 1, 0x53, 0x03);
    Drive &v = b.drive[0];
    v = Drive(); v.give = {1, 2, 3, 4}; v.want = 4;
    prd(b, 0x1000, 0x50000, 8);
    start_dma(b, 0x1000, true);
    finish_dma(b);
    CHECK(b.mem32(0x50000) == 0x00020001 && b.mem32(0x50004) == 0x00040003, "multiword fallback");
}
