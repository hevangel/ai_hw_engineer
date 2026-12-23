// Native pin-level MS-DOS 1.25 DEBUG.COM harness (zero RTL backdoors).
// INT 10h/20h/21h stubs execute PUSHA; PUSH DS; PUSH ES; OUT <port>, AL;
// POP ES; POP DS; POPA; IRET so the host services DOS calls purely by reading
// and mutating the saved interrupt frame in external RAM.
#pragma once

template<class B>
static void run_dos_debug(B &b, const char *path) {
    auto binary = B::file(path);
    if (binary.size() != 5999)
        throw std::runtime_error("unexpected original DEBUG.COM length: " + std::to_string(binary.size()));

    b.qsmd = false;
    b.stall = nullptr;
    b.has_override = false;
    b.io_write_hook = nullptr;
    b.cycle_hook = nullptr;
    b.mem.assign(1 << 20, 0);
    b.io.assign(1 << 16, 0);
    b.reset();

    // Reset vector at FFFF:0000 jumps to the COM loader at 0000:0600.
    const uint8_t jump[] = {0xea, 0x00, 0x06, 0x00, 0x00};
    for (unsigned i = 0; i < 5; ++i) b.set(0xffff0 + i, jump[i]);

    // COM loader: DS=ES=SS=1000h, SP=FFFEh, push return 0000h, far return to 1000:0100.
    const uint8_t loader[] = {
        0xb8, 0x00, 0x10, 0x8e, 0xd8, 0x8e, 0xc0, 0x8e, 0xd0,
        0xbc, 0xfe, 0xff, 0x50, 0xb8, 0x00, 0x01, 0x50, 0xcb
    };
    for (unsigned i = 0; i < sizeof(loader); ++i) b.set(0x600 + i, loader[i]);

    // Load unchanged DEBUG.COM at 1000:0100 and initialize its PSP at 1000:0000.
    b.load(0x10100, binary);
    b.set(0x10000, 0xcd); b.set(0x10001, 0x20); b.put16(0x10002, 0x9000);
    b.set(0x10005, 0x9a); b.put16(0x10006, 0xfff0); b.put16(0x10008, 0xf000);
    b.put16(0x1002c, 0x0800);
    b.set(0x10080, 0); b.set(0x10081, 13);
    for (unsigned base : {0x1005cu, 0x1006cu})
        for (unsigned i = 1; i <= 11; ++i) b.set(base + i, ' ');

    // Install INT 10h, INT 20h, INT 21h stubs.
    auto install_stub = [&](uint32_t addr, uint8_t port) {
        const uint8_t stub[] = {
            0x60,       // PUSHA
            0x1e,       // PUSH DS
            0x06,       // PUSH ES
            0xe6, port, // OUT port, AL
            0x07,       // POP ES
            0x1f,       // POP DS
            0x61,       // POPA
            0xcf        // IRET
        };
        for (unsigned i = 0; i < sizeof(stub); ++i) b.set(addr + i, stub[i]);
    };
    b.put16(0x20 * 4, 0xf000); b.put16(0x20 * 4 + 2, 0);
    b.put16(0x21 * 4, 0xf010); b.put16(0x21 * 4 + 2, 0);
    b.put16(0x10 * 4, 0xf020); b.put16(0x10 * 4 + 2, 0);
    // INT 20h terminates immediately.
    b.set(0xf000, 0xe6); b.set(0xf001, 0x20); b.set(0xf002, 0xf4);
    install_stub(0xf010, 0x21);
    install_stub(0xf020, 0x10);

    const std::string commands = "r\re 100 b8 34 12 40 90\ru 100 104\rt\rt\rt\rr\rq\r";
    std::string output;
    size_t cursor = 0;
    unsigned services = 0;
    bool exited = false;
    bool trace = std::getenv("I80186_DOS_TRACE") != nullptr;

    b.io_write_hook = [&](B &brd, uint16_t port, uint16_t /*data*/, unsigned /*bytes*/) {
        if (port == 0x20) {
            ++services;
            exited = true;
            return;
        }
        if (port != 0x10 && port != 0x21) return;
        ++services;
        auto r = brd.read();
        uint16_t ss = r[10], sp = r[4];
        auto f_get = [&](uint16_t off) { return brd.get16(physical(ss, uint16_t(sp + off))); };
        auto f_put = [&](uint16_t off, uint16_t v) { brd.put16(physical(ss, uint16_t(sp + off)), v); };
        uint16_t es = f_get(0), ds = f_get(2), di = f_get(4), bx = f_get(12), dx = f_get(14),
                 cx = f_get(16), ax = f_get(18), fl = f_get(24);
        if (port == 0x10) {
            if ((ax >> 8) != 15)
                throw std::runtime_error("unsupported BIOS video INT 10h AH=" + std::to_string(ax >> 8));
            f_put(18, 0x5003);
            f_put(12, bx & 0x00ff);
            return;
        }
        uint8_t ah = ax >> 8, al = ax & 0xff;
        if (trace)
            std::cerr << "DOS AH=0x" << std::hex << int(ah) << " AX=0x" << ax << " DX=0x" << dx
                      << " DS=0x" << ds << " ret=" << f_get(22) << ":" << f_get(20) << std::dec << '\n';
        auto nextchar = [&]() -> uint8_t {
            if (cursor >= commands.size())
                throw std::runtime_error("DEBUG requested excess console input");
            return uint8_t(commands[cursor++]);
        };
        uint32_t addr = physical(ds, dx);
        switch (ah) {
            case 0x00: exited = true; break;
            case 0x01: { uint8_t c = nextchar(); ax = (ax & 0xff00) | c; output += char(c); break; }
            case 0x02: output += char(dx & 0xff); break;
            case 0x06: if ((dx & 0xff) != 0xff) output += char(dx & 0xff); else ax &= 0xff00; break;
            case 0x07: case 0x08: ax = (ax & 0xff00) | nextchar(); break;
            case 0x09: {
                unsigned n = 0;
                while (brd.get(addr) != '$' && n++ < 65536) {
                    output += char(brd.get(addr));
                    addr = (addr + 1) & 0xfffff;
                }
                if (n >= 65536) throw std::runtime_error("unterminated DOS string");
                break;
            }
            case 0x0a: {
                uint8_t max = brd.get(addr);
                unsigned n = 0;
                while (true) {
                    uint8_t c = nextchar();
                    output += char(c);
                    if (c == 13) break;
                    if (n + 1 >= max) throw std::runtime_error("DOS input buffer overflow");
                    brd.set(addr + 2 + n++, c);
                }
                brd.set(addr + 1, uint8_t(n));
                brd.set(addr + 2 + n, 13);
                output += '\n';
                break;
            }
            case 0x0b: ax = (ax & 0xff00) | (cursor < commands.size() ? 0xff : 0x00); break;
            case 0x0d: case 0x0e: case 0x1a: break;
            case 0x0f: ax = (ax & 0xff00) | 0xff; break;
            case 0x19: ax &= 0xff00; break;
            case 0x25: brd.put16(al * 4, dx); brd.put16(al * 4 + 2, ds); break;
            case 0x26: for (unsigned i = 0; i < 256; ++i) brd.set((uint32_t(dx) << 4) + i, brd.get(0x10000 + i)); break;
            case 0x29: {
                uint32_t fcb = physical(es, di);
                brd.set(fcb, 0);
                for (unsigned i = 1; i <= 11; ++i) brd.set(fcb + i, ' ');
                ax &= 0xff00;
                break;
            }
            case 0x35: bx = brd.get16(al * 4); es = brd.get16(al * 4 + 2); break;
            case 0x30: ax = 0x0101; bx = 0; cx = 0; break;
            case 0x49: case 0x4a: fl &= ~1u; break;
            case 0x4c: exited = true; break;
            default:
                throw std::runtime_error("unimplemented DOS INT 21h AH=" + std::to_string(ah));
        }
        f_put(0, es); f_put(12, bx); f_put(16, cx); f_put(18, ax); f_put(24, fl);
    };

    const uint64_t limit = kByteBus ? 120000000ULL : 80000000ULL;
    uint64_t retired = 0;
    uint64_t prev_retire = 0;
    for (uint64_t i = 0; i < limit && !exited; ++i) {
        b.tick();
        if (b.dut.retire_o && !prev_retire) ++retired;
        prev_retire = b.dut.retire_o;
        if (b.dut.fault_o) throw std::runtime_error("CPU fault during DEBUG.COM");
    }
    std::ofstream transcript("debug_transcript.log");
    transcript << output;
    if (!exited || cursor != commands.size() ||
        output.find("AX=1234") == std::string::npos ||
        output.find("AX=1235") == std::string::npos ||
        output.find("IP=0105") == std::string::npos ||
        output.find("B83412") == std::string::npos ||
        output.find("MOV") == std::string::npos ||
        output.find("File not found") != std::string::npos) {
        throw std::runtime_error(
            "DEBUG.COM assertion failed: exited=" + std::to_string(exited) +
            " retired=" + std::to_string(retired) +
            " services=" + std::to_string(services) +
            " input=" + std::to_string(cursor) + "/" + std::to_string(commands.size()) +
            " tail=[" + output.substr(output.size() > 400 ? output.size() - 400 : 0) + "]");
    }
    std::cout << "PASS: unchanged Microsoft MS-DOS 1.25 DEBUG.COM on native "
              << (kByteBus ? "80188" : "80186") << " pins ("
              << retired << " RTL instructions, " << services
              << " INT services, register/edit/disassemble/single-step/quit)\n";
}
