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

// ---- UHCI: structures built as a host driver would (UHCI 1.1) --------
static constexpr uint32_t T_ = 1, Q_ = 2, VF = 4;
static void td(Sys &b, uint32_t at, uint32_t link, int pid, int dev, int ep, int tog,
               int len, uint32_t buf, uint32_t flags = 3u << 27) {
    b.mem32w(at, link);
    b.mem32w(at + 4, flags | 1u << 23);
    b.mem32w(at + 8, uint32_t((len - 1) & 0x7ff) << 21 | tog << 19 | ep << 15 | dev << 8 | pid);
    b.mem32w(at + 12, buf);
}

static void test_usb(Sys &b) {
    setup(b);
    b.pci_write(7, 2, 0x20, 0xe000, 2);
    b.pci_write(7, 2, 0x04, 0x05);            // I/O space and bus master
    b.pci_write(7, 2, 0x3c, 11);              // interrupt line
    UsbDev u;
    b.usb = &u;
    b.d.usb_connected = 1; b.tick(); b.tick();
    const uint32_t FL = 0x8000, QH = 0x9000, TD = 0x9100, BUF = 0xa000;
    for (int i = 0; i < 1024; i++) b.mem32w(FL + 4 * i, T_);
    auto frame_entry = [&](uint32_t v) { for (int i = 0; i < 1024; i++) b.mem32w(FL + 4 * i, v); };
    b.iow(0xe008, FL >> 8 & 0xf0); b.iow(0xe009, FL >> 8 & 0xf0);
    b.iow(0xe009, FL >> 8); b.iow(0xe00a, FL >> 16); b.iow(0xe00b, FL >> 24);
    b.iow(0xe004, 0x0f);                      // all interrupt enables
    auto port = [&](int v) { b.iow(0xe010, v & 0xff); b.iow(0xe011, v >> 8); };
    auto run_frame = [&]() {                  // one frame's worth of schedule
        b.iow(0xe000, 0x01);
        for (int i = 0; i < 6000; i++) b.tick();
        b.iow(0xe000, 0x00);
        for (int i = 0; i < 200; i++) b.tick();
    };
    auto sts = [&]() { return b.ior(0xe002); };
    auto ctl = [&](uint32_t at) { return b.mem32(at + 4); };
    auto clear = [&]() { b.iow(0xe002, 0x1f); u = UsbDev(); };
    CHECK(sts() == 0x20, "halted %02x", sts());

    // Disabled port: nothing reaches the device, the TD times out.
    td(b, TD, T_, 0x69, 1, 0, 0, 8, BUF, 1u << 27);
    frame_entry(TD);
    run_frame();
    CHECK(u.log.empty() && ctl(TD) >> 16 == 0x0044, "no port: %08x", ctl(TD));
    CHECK(sts() == 0x22, "error status %02x", sts());
    port(0x0004);                             // enable port 1
    clear();

    // Control read: SETUP 8, IN 8 + 8, OUT status, depth first in one queue.
    b.mem32w(BUF, 0x01000680); b.mem32w(BUF + 4, 0x00120000);
    td(b, TD + 0x00, (TD + 0x20) | VF, 0x2d, 5, 0, 0, 8, BUF);
    td(b, TD + 0x20, (TD + 0x40) | VF, 0x69, 5, 0, 1, 8, BUF + 0x101);
    td(b, TD + 0x40, T_, 0xe1, 5, 0, 1, 0, 0, 3u << 27 | 1u << 24);
    b.mem32w(QH, T_); b.mem32w(QH + 4, TD);
    frame_entry(QH | Q_);
    for (int i = 0; i < 8; i++) u.in_data.push_back(0x40 + i);
    for (int i = 0; i < 4; i++) b.mem32w(BUF + 0x100 + 4 * i, 0xeeeeeeee);
    run_frame();
    CHECK(u.got == std::vector<uint8_t>({0x80, 6, 0, 1, 0, 0, 0x12, 0}), "setup bytes (%zu)", u.got.size());
    CHECK(u.log == std::vector<int>({0x2d050000, 0x69050001, int(0xe1050001)}), "order (%zu)", u.log.size());
    CHECK(b.mem32(BUF + 0x100) == 0x424140ee && b.mem32(BUF + 0x104) == 0x46454443
          && b.mem32(BUF + 0x108) == 0xeeeeee47, "unaligned IN %08x %08x %08x",
          b.mem32(BUF + 0x100), b.mem32(BUF + 0x104), b.mem32(BUF + 0x108));
    CHECK((ctl(TD) & 0x00ff07ff) == 7 && (ctl(TD + 0x20) & 0x00ff07ff) == 7
          && (ctl(TD + 0x40) & 0x00ff07ff) == 0x7ff, "lengths %08x %08x %08x",
          ctl(TD), ctl(TD + 0x20), ctl(TD + 0x40));
    CHECK(b.mem32(QH + 4) == T_, "queue emptied %08x", b.mem32(QH + 4));
    CHECK(sts() == 0x21, "interrupt on complete %02x", sts());
    clear();

    // Short packet with detect set: queue not advanced.
    td(b, TD, (TD + 0x20) | VF, 0x69, 5, 1, 0, 64, BUF, 1u << 29 | 3u << 27);
    td(b, TD + 0x20, T_, 0x69, 5, 1, 1, 64, BUF + 0x40);
    b.mem32w(QH + 4, TD);
    u.in_data = {1, 2, 3};
    run_frame();
    CHECK((ctl(TD) & 0x008007ff) == 2 && b.mem32(QH + 4) == TD && u.log.size() == 1,
          "short %08x element %08x", ctl(TD), b.mem32(QH + 4));
    CHECK(sts() == 0x21, "short packet status %02x", sts());
    clear();

    // NAK leaves the TD active; it completes on a later frame.
    td(b, TD, T_, 0x69, 5, 1, 0, 8, BUF);
    b.mem32w(QH + 4, TD);
    u.in_data = {9, 8}; u.naks = 1000000;
    b.iow(0xe000, 0x01);
    for (int i = 0; i < 1500; i++) b.tick();
    CHECK((ctl(TD) & 0x00880000) == 0x00880000 && b.mem32(QH + 4) == TD, "NAK %08x", ctl(TD));
    u.naks = 0;
    b.d.usb_tick = 1;                         // next start of frame retries
    for (int i = 0; i < 30000; i++) b.tick();
    b.d.usb_tick = 0;
    b.iow(0xe000, 0x00);
    for (int i = 0; i < 200; i++) b.tick();
    CHECK((ctl(TD) & 0x008007ff) == 1 && b.mem32(QH + 4) == T_, "retried %08x", ctl(TD));
    CHECK(b.ior(0xe006) >= 2, "frame number %02x", b.ior(0xe006));
    b.iow(0xe006, 0);
    clear();

    // STALL and babble stall the TD and raise the error interrupt.
    for (int kind = 0; kind < 2; kind++) {
        td(b, TD, T_, 0x69, 5, 1, 0, 4, BUF);
        b.mem32w(QH + 4, TD);
        if (kind == 0) u.respond = 2; else u.in_data = {1, 2, 3, 4, 5, 6};
        b.mem32w(BUF + 4, 0x55555555);
        run_frame();
        CHECK((ctl(TD) & 0x00ff0000) == (kind ? 0x00500000u : 0x00400000u), "kind %d %08x", kind, ctl(TD));
        CHECK((sts() & 0x02) && b.mem32(QH + 4) == TD && b.mem32(BUF + 4) == 0x55555555,
              "kind %d status", kind);
        clear();
    }

    // No handshake: the error counter runs out over three attempts.
    td(b, TD, T_, 0xe1, 5, 2, 0, 3, BUF);
    frame_entry(TD);
    u.respond = 3;
    for (int i = 0; i < 3; i++) {
        run_frame();
        CHECK((ctl(TD) >> 27 & 3) == unsigned(2 - i), "attempt %d counter %08x", i, ctl(TD));
    }
    CHECK((ctl(TD) & 0x00c40000) == 0x00440000 && u.log.size() == 3, "timed out %08x", ctl(TD));
    clear();

    // Isochronous TD chain in front of a queue; IRQ on line 11.
    td(b, TD, QH | Q_, 0xe1, 3, 1, 0, 5, BUF + 2, 1u << 25 | 1u << 24);
    td(b, TD + 0x40, T_, 0x2d, 7, 0, 0, 8, BUF);
    b.mem32w(QH + 4, TD + 0x40);
    frame_entry(TD);
    b.mem32w(BUF, 0x44332211); b.mem32w(BUF + 4, 0x88776655);
    run_frame();
    CHECK(u.got.size() == 13 && u.got[0] == 0x33 && u.got[4] == 0x77, "iso then queue (%zu)", u.got.size());
    b.iow(0xa1, 0);                           // unmask the slave
    b.iow(0xa0, 0x0a);
    CHECK(b.ior(0xa0) & 0x08, "IRQ11 request %02x", b.ior(0xa0));
    b.iow(0xe002, 0x01);
    CHECK(!(b.ior(0xa0) & 0x08), "IRQ11 cleared");

    // A bad PID stops the controller.
    td(b, TD, T_, 0xa5, 1, 0, 0, 1, BUF);
    frame_entry(TD);
    run_frame();
    CHECK((sts() & 0x10) && b.ior(0xe000) == 0, "process error %02x", sts());
    b.iow(0xe000, 0x02);
    CHECK(sts() == 0x20 && b.ior(0xe008) == 0, "host controller reset");
    b.usb = nullptr;
}
