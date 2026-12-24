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
