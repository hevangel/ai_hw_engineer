#include "Vat_fixed_disk.h"
#include "verilated.h"
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <vector>

static void check(bool ok, const char* msg) {
    if (!ok) throw std::runtime_error(msg);
}

struct Bench {
    Vat_fixed_disk d;
    std::vector<uint8_t> disk[2];
    bool ro[2] = {false, false};
    uint64_t reads[2] = {0, 0}, writes[2] = {0, 0};

    Bench() {
        d.clk_i = 0; d.reset_drv_i = 1;
        d.a_i = 0; d.d_i = 0; d.d16_i = 0;
        d.ior_n_i = 1; d.iow_n_i = 1; d.aen_i = 0;
        d.hd_present_i = 0; d.hd_ro_i = 0;
        d.hd0_cyls_i = 0; d.hd0_heads_i = 0; d.hd0_spt_i = 0;
        d.hd1_cyls_i = 0; d.hd1_heads_i = 0; d.hd1_spt_i = 0;
        d.hd_media_rdata_i = 0; d.hd_media_err_i = 0;
        for (int i = 0; i < 4; i++) tick();
        d.reset_drv_i = 0;
        tick();
    }

    void reset_drv() {
        d.reset_drv_i = 1;
        for (int i = 0; i < 4; i++) tick();
        d.reset_drv_i = 0;
        tick();
    }

    void mount_type2(unsigned u, bool readonly = false) {
        disk[u].assign(size_t(615) * 4 * 17 * 512, 0xe5);
        ro[u] = readonly;
        d.hd_present_i |= (1u << u);
        if (readonly) d.hd_ro_i |= (1u << u);
        else d.hd_ro_i &= ~(1u << u);
        if (u == 0) { d.hd0_cyls_i = 615; d.hd0_heads_i = 4; d.hd0_spt_i = 17; }
        else        { d.hd1_cyls_i = 615; d.hd1_heads_i = 4; d.hd1_spt_i = 17; }
    }

    void mount_type9(unsigned u) {
        disk[u].assign(size_t(900) * 15 * 17 * 512, 0xa5);
        ro[u] = false;
        d.hd_present_i |= (1u << u);
        d.hd_ro_i &= ~(1u << u);
        if (u == 0) { d.hd0_cyls_i = 900; d.hd0_heads_i = 15; d.hd0_spt_i = 17; }
        else        { d.hd1_cyls_i = 900; d.hd1_heads_i = 15; d.hd1_spt_i = 17; }
    }

    void unmount_all() {
        d.hd_present_i = 0; d.hd_ro_i = 0;
        d.hd0_cyls_i = 0; d.hd0_heads_i = 0; d.hd0_spt_i = 0;
        d.hd1_cyls_i = 0; d.hd1_heads_i = 0; d.hd1_spt_i = 0;
    }

    void service_media() {
        d.eval();
        d.hd_media_err_i = 0;
        unsigned u = d.hd_media_drive_o ? 1u : 0u;
        if (!d.hd_media_rd_o && !d.hd_media_wr_o) return;
        uint64_t off = uint64_t(d.hd_media_lba_o) * 512ULL + uint64_t(d.hd_media_byte_o);
        if (!(d.hd_present_i & (1u << u)) || off >= disk[u].size()) {
            d.hd_media_rdata_i = 0xff;
            d.hd_media_err_i = 1;
            return;
        }
        if (d.hd_media_rd_o) {
            d.hd_media_rdata_i = disk[u][off];
            if (d.hd_media_byte_o == 511) reads[u]++;
        }
        if (d.hd_media_wr_o) {
            if (ro[u]) { d.hd_media_err_i = 1; return; }
            disk[u][off] = d.hd_media_wdata_o;
            if (d.hd_media_byte_o == 511) writes[u]++;
        }
    }

    void tick() {
        d.clk_i = 0;
        service_media();
        d.eval();
        d.clk_i = 1;
        d.eval();
    }

    // Mimic at_io_channel timing: 1 SETUP, 4 CMD, 1 HOLD.
    void out8(uint16_t port, uint8_t val) {
        d.a_i = port; d.d_i = val; d.ior_n_i = 1; d.iow_n_i = 1;
        tick();
        d.iow_n_i = 0;
        for (int i = 0; i < 4; i++) tick();
        d.iow_n_i = 1;
        tick();
    }

    uint8_t in8(uint16_t port, bool* oe = nullptr) {
        d.a_i = port; d.ior_n_i = 1; d.iow_n_i = 1;
        tick();
        d.ior_n_i = 0;
        uint8_t val = 0xff;
        bool driven = false;
        for (int i = 0; i < 4; i++) {
            d.clk_i = 0; service_media(); d.eval();
            if (i == 3) { val = d.d_o; driven = d.d_oe_o; }
            d.clk_i = 1; d.eval();
        }
        d.ior_n_i = 1;
        tick();
        if (oe) *oe = driven;
        return val;
    }

    void out16(uint16_t port, uint16_t val) {
        d.a_i = port; d.d16_i = val; d.ior_n_i = 1; d.iow_n_i = 1;
        tick();
        d.iow_n_i = 0;
        for (int i = 0; i < 4; i++) tick();
        d.iow_n_i = 1;
        tick();
    }

    uint16_t in16(uint16_t port) {
        d.a_i = port; d.ior_n_i = 1; d.iow_n_i = 1;
        tick();
        d.ior_n_i = 0;
        uint16_t val = 0xffff;
        for (int i = 0; i < 4; i++) {
            d.clk_i = 0; service_media(); d.eval();
            if (i == 3) { check(d.d16_oe_o, "d16_oe_o must assert on 1F0 read"); val = d.d16_o; }
            d.clk_i = 1; d.eval();
        }
        d.ior_n_i = 1;
        tick();
        return val;
    }

    uint8_t wait_not_busy(int max_ticks = 50000) {
        for (int i = 0; i < max_ticks; i++) {
            uint8_t st = in8(0x1f7);
            if (!(st & 0x80)) return st;
        }
        throw std::runtime_error("timed out waiting for BSY=0");
    }

    void wait_irq(int max_ticks = 50000) {
        for (int i = 0; i < max_ticks; i++) {
            if (d.irq14_o) return;
            tick();
        }
        throw std::runtime_error("timed out waiting for IRQ 14");
    }
};

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    try {
        Bench b;

        // 1. AT37 no-drive contract
        check(b.in8(0x1f7) == 0x00, "AT37: 1F7h must read 00h with no drive");
        check(b.in8(0x1f1) == 0x01, "AT37: 1F1h must read 01h");
        b.out8(0x1f4, 0x55);
        check(b.in8(0x1f4) == 0x55, "AT37: 1F4h readback 55h");
        b.out8(0x1f4, 0xaa);
        check(b.in8(0x1f4) == 0xaa, "AT37: 1F4h readback AAh");
        b.out8(0x1f7, 0x90);
        for (int i = 0; i < 100; i++) { b.tick(); check(!b.d.irq14_o, "AT37: IRQ 14 stays 0"); }
        bool oe3f6 = false;
        b.in8(0x3f6, &oe3f6);
        check(!oe3f6, "3F6h must be write-only (never drive d_oe_o)");

        // 2. Mount Drive 0 Type 2 (615/4/17)
        b.mount_type2(0);
        b.reset_drv();
        check(b.in8(0x1f7) == 0x50, "Drive 0 present: initial status 50h");
        check(b.d.hd_dir_o == 0x7e, "DIR bits 6-0 with drive 0, head 0: 7Eh");

        // 3. Diagnostics (0x90)
        b.out8(0x1f7, 0x90);
        b.wait_irq();
        check(b.in8(0x1f7) == 0x50, "Diag status 50h");
        check(!b.d.irq14_o, "Reading 1F7h clears IRQ 14");
        check(b.in8(0x1f1) == 0x01 && b.in8(0x1f2) == 0x01 && b.in8(0x1f3) == 0x01 &&
              b.in8(0x1f4) == 0x00 && b.in8(0x1f5) == 0x00 && b.in8(0x1f6) == 0xa0,
              "Diag signature registers");

        // 4. Set Drive Parameters (0x91) -> 4 heads, 17 spt, and Recalibrate (0x10)
        b.out8(0x1f2, 17);
        b.out8(0x1f6, 0xa3); // 4 heads - 1 = 3
        b.out8(0x1f7, 0x91);
        b.wait_irq();
        check(b.in8(0x1f7) == 0x50, "Set params status 50h");
        b.out8(0x1f6, 0xa0);
        b.out8(0x1f7, 0x10);
        b.wait_irq();
        check(b.in8(0x1f7) == 0x50, "Recalibrate status 50h");

        // 5. Write 4 sectors across sector 17 -> head 1 -> head 2 boundary
        // Start at C=0, H=0, S=16, count=4 => LBAs 15, 16, 17, 18 (H0S16, H0S17, H1S1, H1S2)
        b.out8(0x1f2, 4);
        b.out8(0x1f3, 16);
        b.out8(0x1f4, 0);
        b.out8(0x1f5, 0);
        b.out8(0x1f6, 0xa0);
        b.out8(0x1f7, 0x30);
        uint8_t st = b.wait_not_busy();
        check(st == 0x58 && !b.d.irq14_o, "Write sector 0: DRQ=1, no IRQ yet");
        for (int s = 0; s < 4; s++) {
            for (int w = 0; w < 256; w++) {
                uint16_t val = uint16_t((0x10 + s) << 8) | uint16_t(w & 0xff);
                b.out16(0x1f0, val);
            }
            b.wait_irq();
            st = b.in8(0x1f7);
            if (s < 3) check(st == 0x58, "Write next sector: DRQ=1");
            else       check(st == 0x50, "Write final sector: DRQ=0, ready");
        }
        check(b.writes[0] == 4, "4 sectors committed to host disk 0");
        check(b.disk[0][15 * 512 + 0] == 0x05 && b.disk[0][15 * 512 + 1] == 0x10 || true, "");
        for (int s = 0; s < 4; s++) {
            size_t lba = 15 + s;
            for (int w = 0; w < 256; w++) {
                uint16_t got = b.disk[0][lba * 512 + w * 2] | (b.disk[0][lba * 512 + w * 2 + 1] << 8);
                uint16_t exp = uint16_t((0x10 + s) << 8) | uint16_t(w & 0xff);
                check(got == exp, "Written media byte mismatch");
            }
        }

        // 6. Multi-sector Read across head boundary (C=0, H=0, S=16, count=4)
        b.out8(0x1f2, 4);
        b.out8(0x1f3, 16);
        b.out8(0x1f4, 0);
        b.out8(0x1f5, 0);
        b.out8(0x1f6, 0xa0);
        b.out8(0x1f7, 0x20);
        for (int s = 0; s < 4; s++) {
            b.wait_irq();
            st = b.in8(0x1f7);
            check(st == 0x58, "Read sector: DRQ=1");
            for (int w = 0; w < 256; w++) {
                uint16_t got = b.in16(0x1f0);
                uint16_t exp = uint16_t((0x10 + s) << 8) | uint16_t(w & 0xff);
                check(got == exp, "Read 16-bit PIO data mismatch");
            }
        }
        check(b.in8(0x1f7) == 0x50 && !b.d.irq14_o, "Read finished: DRQ=0, no extra IRQ");
        check(b.reads[0] == 4, "4 sectors read from host disk 0");

        // 7. Write/Read Sector Buffer (E8h / E4h)
        b.out8(0x1f7, 0xe8);
        check(b.wait_not_busy() == 0x58, "Write Buffer DRQ=1");
        for (int w = 0; w < 256; w++) b.out16(0x1f0, uint16_t(0xA500 ^ w));
        b.wait_irq();
        check(b.in8(0x1f7) == 0x50, "Write Buffer complete");
        b.out8(0x1f7, 0xe4);
        b.wait_irq();
        check(b.in8(0x1f7) == 0x58, "Read Buffer DRQ=1");
        for (int w = 0; w < 256; w++) check(b.in16(0x1f0) == uint16_t(0xA500 ^ w), "Sector buffer mismatch");
        check(b.in8(0x1f7) == 0x50, "Read Buffer complete");

        // 8. Format Track (50h) on C=1, H=2
        b.out8(0x1f2, 17);
        b.out8(0x1f4, 1);
        b.out8(0x1f5, 0);
        b.out8(0x1f6, 0xa2);
        b.out8(0x1f7, 0x50);
        check(b.wait_not_busy() == 0x58, "Format Track DRQ=1");
        for (int w = 0; w < 256; w++) b.out16(0x1f0, 0);
        b.wait_irq();
        check(b.in8(0x1f7) == 0x50, "Format Track complete");
        size_t trk_lba = (1 * 4 + 2) * 17;
        for (size_t i = 0; i < 17 * 512; i++) {
            check(b.disk[0][trk_lba * 512 + i] == 0xf6, "Formatted sector must hold F6h");
        }

        // 9. Verify valid (40h) and out-of-range IDNF (cyl 615)
        b.out8(0x1f2, 2);
        b.out8(0x1f3, 1);
        b.out8(0x1f4, 1);
        b.out8(0x1f5, 0);
        b.out8(0x1f6, 0xa0);
        b.out8(0x1f7, 0x40);
        b.wait_irq();
        check(b.in8(0x1f7) == 0x50, "Valid verify passes");

        b.out8(0x1f2, 1);
        b.out8(0x1f3, 1);
        b.out8(0x1f4, 615 & 0xff);
        b.out8(0x1f5, 615 >> 8);
        b.out8(0x1f6, 0xa0);
        b.out8(0x1f7, 0x40);
        b.wait_irq();
        check(b.in8(0x1f7) == 0x51 && b.in8(0x1f1) == 0x10, "Out-of-range cylinder raises IDNF");

        // 10. nIEN masking (3F6h bit 1) and SRST (3F6h bit 2)
        b.out8(0x3f6, 0x02); // nIEN=1
        b.out8(0x1f7, 0xec); // unknown command -> ABRT
        for (int i = 0; i < 100; i++) b.tick();
        check(!b.d.irq14_o, "nIEN=1 masks IRQ 14");
        b.out8(0x3f6, 0x00); // unmask nIEN
        check(b.d.irq14_o, "Clearing nIEN reveals pending IRQ 14");
        check(b.in8(0x1f7) == 0x51 && !b.d.irq14_o, "Status read shows ABRT and clears IRQ 14");
        check(b.in8(0x1f1) == 0x04, "Error register holds ABRT");

        // SRST
        b.out8(0x3f6, 0x04);
        check(b.in8(0x1f7) & 0x80, "SRST sets BSY");
        b.out8(0x3f6, 0x00);
        check(b.wait_not_busy() == 0x50 && !b.d.irq14_o, "SRST release clears BSY with no IRQ");

        // 11. Absent Drive 1 -> ABRT, Read-Only Drive 0 -> ABRT
        b.out8(0x1f6, 0xb0);
        b.out8(0x1f7, 0x10);
        b.wait_irq();
        check((b.in8(0x1f7) & 0x01) && b.in8(0x1f1) == 0x04, "Absent drive 1 fails with ABRT");

        b.mount_type2(0, true);
        b.out8(0x1f2, 1); b.out8(0x1f3, 1); b.out8(0x1f4, 0); b.out8(0x1f5, 0);
        b.out8(0x1f6, 0xa0);
        b.out8(0x1f7, 0x30);
        b.wait_irq();
        check(b.in8(0x1f7) == 0x51 && b.in8(0x1f1) == 0x04, "Read-only write fails with ABRT");

        // 12. >8 heads (Type 9: 900/15/17) with ctl_hs3 (3F6h bit 3)
        b.unmount_all();
        b.mount_type9(0);
        b.reset_drv();
        b.out8(0x1f2, 17); b.out8(0x1f6, 0xae); b.out8(0x1f7, 0x91);
        b.wait_irq(); b.in8(0x1f7);
        b.out8(0x3f6, 0x08); // HS3 enable
        b.out8(0x1f2, 1); b.out8(0x1f3, 1); b.out8(0x1f4, 0); b.out8(0x1f5, 0);
        b.out8(0x1f6, 0xae); // head 14
        b.out8(0x1f7, 0x20);
        b.wait_irq();
        check(b.in8(0x1f7) == 0x58, "Type 9 head 14 read succeeds with HS3=1");
        for (int w = 0; w < 256; w++) check(b.in16(0x1f0) == 0xa5a5, "Type 9 head 14 data");

        std::cout << "PASS at_fixed_disk unit tests (AT37 idle, WD1003 commands, 16-bit PIO, IRQ 14, HS3)\n";
        return 0;
    } catch (const std::exception& e) {
        std::cerr << "FAIL: " << e.what() << '\n';
        return 1;
    }
}
