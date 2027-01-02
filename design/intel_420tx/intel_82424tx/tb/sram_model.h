// The cache's asynchronous SRAMs: data, tag with valid bit, and dirty bit.
// Contents are random at power-on. read() before the DUT is evaluated, write()
// with the values of the clock edge. The data SRAMs are on HD: the board's two
// ports there are cd_i (what they drive) and cd_o (HD). A testbench of the
// controller alone, which has no data ports, uses read_tags() and write_hd().
#pragma once
#include <cstdint>
#include <cstdlib>
#include <vector>

struct SramModel {
    std::vector<uint32_t> data;
    std::vector<uint16_t> tag;
    std::vector<uint8_t> dirty;
    uint32_t q = 0;
    SramModel() : data(1 << 17), tag(1 << 15), dirty(1 << 15) {
        for (auto &v : data) v = uint32_t(std::rand()) * 2654435761u;
        for (auto &v : tag) v = std::rand() & 0x3FF;
        for (auto &v : dirty) v = std::rand() & 1;
    }
    template <class T> void read(T &d) {
        read_tags(d);
        d.cd_i = q;
        d.eval();
    }
    template <class T> void write(const T &d) { write_hd(d, d.cd_o); }
    template <class T> void read_tags(T &d) {
        d.eval();
        q = data[d.c_idx << 2 | d.c_dw];
        d.ta_i = tag[d.c_idx] & 0x1FF;
        d.valid_i = tag[d.c_idx] >> 9;
        d.dirty_i = dirty[d.c_idx];
        d.eval();
    }
    template <class T> void write_hd(const T &d, uint32_t hd) {
        uint32_t &v = data[d.c_idx << 2 | d.c_dw];
        for (int i = 0; i < 4; i++)
            if (!(d.cwe_n >> i & 1))
                v = (v & ~(0xFFu << 8 * i)) | (hd & 0xFFu << 8 * i);
        if (!d.twe_n) tag[d.c_idx] = d.ta_o | d.valid_o << 9;
        if (!d.dwe_n) dirty[d.c_idx] = d.dirty_o;
    }
};
