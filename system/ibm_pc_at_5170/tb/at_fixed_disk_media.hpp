// Fixed-disk drives and decoded-sector media for the IBM PC AT fixed-disk
// adapter (src/at_fixed_disk.sv), for the batch runner and the web simulator.
//
// Two drives on the controller (0 = primary C:, 1 = secondary D:). Each drive
// holds a raw 512-byte-sector image (.img) with CHS geometry matching an IBM AT
// BIOS drive type (1-14) or an explicit --hda-chs=C,H,S / --hdb-chs=C,H,S.
// Note that Type 2 (615/4/17 = 21,411,840 bytes) and Type 6/10 share the same
// 20 MiB byte count; Type 2 is chosen by default when auto-detecting that size.
#pragma once
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

struct FixedDiskConfig {
    std::array<std::string, 2> path;
    std::array<int, 2> type = {0, 0};
    std::array<unsigned, 2> cyls = {0, 0};
    std::array<unsigned, 2> heads = {0, 0};
    std::array<unsigned, 2> spt = {0, 0};
    std::array<bool, 2> ro = {false, false};
    bool write_back = false;
};

namespace at_fixed_disk_media {

struct Geometry {
    unsigned cyls;
    unsigned heads;
    unsigned spt;
};

// IBM AT REV1 BIOS drive parameter table (F000:E401, types 1-14).
inline Geometry bios_type_geometry(int type_num) {
    static constexpr Geometry kTable[15] = {
        {0, 0, 0},       // 0: unused
        {306, 4, 17},    // 1: 10 MiB
        {615, 4, 17},    // 2: 20 MiB
        {615, 6, 17},    // 3: 30 MiB
        {940, 8, 17},    // 4: 62 MiB
        {940, 6, 17},    // 5: 47 MiB
        {615, 4, 17},    // 6: 20 MiB (wpcomp=65535)
        {462, 8, 17},    // 7: 31 MiB
        {733, 5, 17},    // 8: 30 MiB
        {900, 15, 17},   // 9: 112 MiB
        {820, 3, 17},    // 10: 20 MiB
        {855, 5, 17},    // 11: 35 MiB
        {855, 7, 17},    // 12: 50 MiB
        {306, 8, 17},    // 13: 20 MiB
        {733, 7, 17},    // 14: 43 MiB
    };
    if (type_num < 1 || type_num > 14) {
        throw std::runtime_error("fixed-disk type must be 1..14");
    }
    return kTable[type_num];
}

inline Geometry infer_geometry(size_t bytes) {
    if (bytes % 512 != 0 || bytes == 0) {
        throw std::runtime_error("fixed-disk image size must be a nonzero multiple of 512 bytes");
    }
    const uint64_t sectors = bytes / 512;
    for (int t = 1; t <= 14; t++) {
        Geometry g = bios_type_geometry(t);
        if (uint64_t(g.cyls) * g.heads * g.spt == sectors) return g;
    }
    throw std::runtime_error("cannot infer fixed-disk CHS from image size; pass --hda-type or --hda-chs");
}

inline Geometry parse_chs(const std::string& spec) {
    unsigned c = 0, h = 0, s = 0;
    if (std::sscanf(spec.c_str(), "%u,%u,%u", &c, &h, &s) != 3 ||
        c == 0 || c > 2047 || h == 0 || h > 16 || s == 0 || s > 255) {
        throw std::runtime_error("invalid --hdX-chs (expected C,H,S with C<=2047, H<=16, S<=255): " + spec);
    }
    return {c, h, s};
}

struct Drive {
    bool present = false;
    bool ro = false;
    bool dirty = false;
    Geometry geom{0, 0, 0};
    std::vector<uint8_t> data;
};

struct FixedDisks {
    std::array<Drive, 2> drive;
    uint64_t sector_reads = 0;
    uint64_t sector_writes = 0;

    void mount(unsigned unit, const std::string& path, int type_num,
               unsigned cyls, unsigned heads, unsigned spt, bool ro) {
        if (unit >= 2) throw std::runtime_error("fixed-disk unit out of range");
        std::ifstream f(path, std::ios::binary);
        if (!f) throw std::runtime_error("cannot read fixed-disk image " + path);
        std::vector<uint8_t> raw{std::istreambuf_iterator<char>(f), {}};
        Geometry g{};
        if (cyls || heads || spt) {
            if (!cyls || cyls > 2047 || !heads || heads > 16 || !spt || spt > 255) {
                throw std::runtime_error("invalid fixed-disk CHS geometry");
            }
            g = {cyls, heads, spt};
        } else if (type_num) {
            g = bios_type_geometry(type_num);
        } else {
            g = infer_geometry(raw.size());
        }
        const uint64_t expected = uint64_t(g.cyls) * g.heads * g.spt * 512ULL;
        if (raw.size() < expected) {
            throw std::runtime_error("fixed-disk image " + path + " smaller than CHS geometry");
        }
        Drive& drv = drive[unit];
        drv.present = true;
        drv.ro = ro;
        drv.dirty = false;
        drv.geom = g;
        drv.data = std::move(raw);
    }

    void save(unsigned unit, const std::string& path) {
        if (unit >= 2 || !drive[unit].present || !drive[unit].dirty) return;
        std::ofstream f(path, std::ios::binary | std::ios::trunc);
        if (!f) throw std::runtime_error("cannot write fixed-disk image " + path);
        f.write(reinterpret_cast<const char*>(drive[unit].data.data()),
                std::streamsize(drive[unit].data.size()));
        if (!f) throw std::runtime_error("write failed for fixed-disk image " + path);
        drive[unit].dirty = false;
    }

    template <class Dut>
    void apply_config(Dut* d) const {
        d->hd_present_i = (drive[0].present ? 1 : 0) | (drive[1].present ? 2 : 0);
        d->hd_ro_i      = (drive[0].ro ? 1 : 0) | (drive[1].ro ? 2 : 0);
        d->hd0_cyls_i   = uint16_t(drive[0].geom.cyls);
        d->hd0_heads_i  = uint8_t(drive[0].geom.heads);
        d->hd0_spt_i    = uint8_t(drive[0].geom.spt);
        d->hd1_cyls_i   = uint16_t(drive[1].geom.cyls);
        d->hd1_heads_i  = uint8_t(drive[1].geom.heads);
        d->hd1_spt_i    = uint8_t(drive[1].geom.spt);
    }

    template <class Dut>
    void service(Dut* d) {
        apply_config(d);
        d->hd_media_err_i = 0;
        const unsigned u = d->hd_media_drive_o ? 1u : 0u;
        if (!d->hd_media_rd_o && !d->hd_media_wr_o) return;
        const Drive& drv_ro = drive[u];
        const uint64_t off = uint64_t(d->hd_media_lba_o) * 512ULL + uint64_t(d->hd_media_byte_o);
        if (!drv_ro.present || off >= drv_ro.data.size()) {
            d->hd_media_rdata_i = 0xff;
            d->hd_media_err_i = 1;
            return;
        }
        if (d->hd_media_rd_o) {
            d->hd_media_rdata_i = drv_ro.data[off];
            if (d->hd_media_byte_o == 511) ++sector_reads;
        }
        if (d->hd_media_wr_o) {
            if (drv_ro.ro) {
                d->hd_media_err_i = 1;
                return;
            }
            drive[u].data[off] = uint8_t(d->hd_media_wdata_o);
            drive[u].dirty = true;
            if (d->hd_media_byte_o == 511) ++sector_writes;
        }
    }
};

}  // namespace at_fixed_disk_media
