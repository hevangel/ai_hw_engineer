// Memory and I/O on the P5 bus for the core benches (Intel 241428-003
// ch. 5 and 6), with checks of the bus protocol.
//
//  * RAM fills the low RAM bytes; the 64 KiB ROM image is at F0000h (as
//    writable RAM) and at FFFF0000h. Other reads return FFh.
//  * KEN# is low for memory reads below RAM outside A0000h-BFFFFh, and for
//    the ROM. WB/WT# is high, except in one of eight 4 KiB pages when `wt`
//    is set. Wait states are pseudo-random up to `waits`.
//  * I/O reads return bytes of io_value, which starts at port io_base.
module p5_bus_model #(
    parameter int RAM = 16 * 1024 * 1024
) (
    input  logic clk, rst_n,
    input  logic ads_n, m_io_n, d_c_n, w_r_n, cache_n, lock_n,
    input  logic [31:3] a,
    input  logic [7:0] be_n,
    input  logic [63:0] d_out,
    input  logic d_oe,
    output logic [63:0] d_in,
    output logic brdy_n, ken_n, wb_wt_n, boff_n,
    input  int waits,
    input  logic wt, backoff,
    input  logic hitm_n,
    input  logic shared,                 // WB/WT# low: another cache holds line `ad`
    input  int boff_max,                 // longest BOFF#, in clocks
    input  logic [31:0] io_value,
    input  logic [15:0] io_base,
    input  logic [7:0] inta_vector,
    output logic io_wr,                  // an I/O write completes in this clock
    output logic [15:0] io_port,
    output logic [31:0] io_data,
    output int n_cycles, n_bursts, n_special, n_inta, n_locked, n_boff
);
    /* verilator lint_off WIDTHEXPAND */
    /* verilator lint_off WIDTHTRUNC */
    logic [7:0] ram [0:RAM-1];
    logic [7:0] rom [65536];
    logic active, wr, mem, code, line, special, io;
    logic [31:3] ad;
    logic [7:0] be;
    int beat, left, total, boff_left;
    logic [31:0] rng;
    logic [1:0] inta_phase;

    function automatic logic in_rom(input logic [31:0] x);
        in_rom = x[31:16] == 16'hffff;
    endfunction
    function automatic logic [7:0] get(input logic [31:0] x);
        get = in_rom(x) ? rom[x[15:0]] : x < RAM ? ram[x] : 8'hff;
    endfunction
    function automatic logic cacheable(input logic [31:0] x);
        cacheable = in_rom(x) || (x < RAM && !(x >= 32'ha0000 && x < 32'hc0000));
    endfunction
    function automatic int delay(input logic [31:0] r);
        delay = waits == 0 ? 0 : int'(r[15:0]) % (waits + 1);
    endfunction

    initial begin
        for (int i = 0; i < RAM; i++) ram[i] = 0;
        brdy_n = 1; ken_n = 1; wb_wt_n = 1; boff_n = 1; d_in = 0; active = 0; rng = 32'h1234567;
        n_cycles = 0; n_bursts = 0; n_special = 0; n_inta = 0; n_locked = 0; n_boff = 0;
    end

    always @(negedge clk) if (rst_n) begin
        rng = {rng[30:0], rng[31] ^ rng[21] ^ rng[1] ^ rng[0]};
        // finish the transfer the processor sampled at the last rising edge
        if (!brdy_n) begin
            brdy_n = 1;
            beat++;
            if (beat == total) active = 0;
            else left = delay(rng);
        end
        if (!boff_n) begin
            if (boff_left == 0) boff_n = 1;
            else boff_left--;
        end
        ken_n = 1;
        io_wr = 0;
        if (!ads_n) begin
            if (active) $fatal(1, "bus: ADS# during a cycle");
            active = 1;
            wr = w_r_n;
            mem = m_io_n;
            code = !d_c_n;
            io = !m_io_n && d_c_n;
            special = !m_io_n && !d_c_n;
            ad = a;
            be = ~be_n;
            line = !cache_n;
            beat = 0;
            total = 1;
            left = delay(rng >> 7);
            n_cycles++;
            if (!lock_n) n_locked++;
            if (mem && be == 0) $fatal(1, "bus: no byte enables");
            if (line && wr && be != 8'hff) $fatal(1, "bus: partial write-back");
            if (!lock_n && line && hitm_n) $fatal(1, "bus: locked line transfer");
            if (backoff && rng[10:7] == 0 && !special) begin
                // BOFF# in the first T2: the processor must restart the cycle.
                boff_n = 0;
                boff_left = boff_max == 0 ? 0 : int'(rng[27:20]) % boff_max;
                active = 0;
                n_boff++;
            end
        end
        if (active && boff_n && ads_n) begin
            if (left != 0) left--;
            else begin
                logic [31:0] q;
                logic [1:0] s;
                if (beat == 0) begin
                    if (line && (wr || cacheable({ad, 3'b0}))) begin total = 4; n_bursts++; end
                    ken_n = !(mem && !wr && cacheable({ad, 3'b0}));
                    wb_wt_n = !(wt && ad[14:12] == 3'd5) && !shared;
                end
                s = wr ? 2'(beat) : ad[4:3] ^ 2'(beat);
                q = total == 4 ? {ad[31:5], s, 3'b000} : {ad, 3'b000};
                brdy_n = 0;
                if (special && !wr) begin
                    d_in = {8{inta_vector}};
                    if (be == 8'h10) inta_phase = 1;
                    else if (be == 8'h01 && inta_phase == 1) begin inta_phase = 0; n_inta++; end
                    else $fatal(1, "bus: bad interrupt acknowledge byte enables %h", be);
                    if (lock_n) $fatal(1, "bus: interrupt acknowledge without LOCK#");
                end else if (special) n_special++;
                else if (io) begin
                    int lo;
                    lo = 0;
                    for (int i = 7; i >= 0; i--) begin
                        logic [15:0] o;
                        o = {ad[15:3], 3'(i)} - io_base;
                        d_in[8*i +: 8] = o < 4 ? io_value[8*o[1:0] +: 8] : 8'hff;
                        if (be[i]) lo = i;
                    end
                    if (wr) begin
                        io_wr = 1;
                        io_port = {ad[15:3], 3'(lo)};
                        io_data = 32'(d_out >> (8 * lo));
                    end
                end else if (wr) begin
                    if (!d_oe) $fatal(1, "bus: write data not driven");
                    for (int i = 0; i < 8; i++) if (be[i] || total == 4) begin
                        if (q + i < RAM) ram[q + i] = d_out[8*i +: 8];
                    end
                end else for (int i = 0; i < 8; i++) d_in[8*i +: 8] = be[i] || code || line ? get(q + i) : 8'hxx;
            end
        end
    end
    /* verilator lint_on WIDTHTRUNC */
    /* verilator lint_on WIDTHEXPAND */
endmodule
