// Translation lookaside buffer, 4 ways, SETS sets, with a pseudo LRU of three
// bits per set (Intel 241428-003 sec. 3.7.2). LARGE = 1 holds 4 MiB pages.
// Otherwise it holds 4 KiB pages, or 4 KiB parts of 4 MiB pages (`part4m`), as
// the code cache's TLB does.
// The offset in a 4 MiB page is not used when LARGE = 1.
/* verilator lint_off UNUSEDSIGNAL */
module p5_tlb import p5_pkg::*; #(
    parameter int SETS = 16,
    parameter bit LARGE = 0,
    parameter int PORTS = 1
) (
    input  logic clk, rst_n,
    input  logic flush_all, flush_page,
    input  logic [19:0] flush_vpn,
    input  logic fill, part4m,
    input  logic [19:0] fill_vpn,
    input  tlb_t fill_entry,
    // lookups; `used` makes the entry the most recent one
    input  logic [PORTS-1:0][19:0] vpn,
    input  logic [PORTS-1:0] used,
    output logic [PORTS-1:0] hit,
    output tlb_t [PORTS-1:0] entry
);
    localparam int S = $clog2(SETS);
    localparam int L = LARGE ? 10 : 0;       // lowest page number bit in use
    logic [SETS-1:0][3:0] v, big;
    logic [SETS-1:0][3:0][19-L-S:0] tag;
    tlb_t [SETS-1:0][3:0] e;
    logic [SETS-1:0][2:0] plru, plru_n;      // [0] older half, [1] in 1:0, [2] in 3:2

    function automatic logic [2:0] touch(input logic [2:0] p, input logic [1:0] w);
        touch = p;
        touch[0] = !w[1];
        if (w[1]) touch[2] = !w[0]; else touch[1] = !w[0];
    endfunction

    logic [PORTS-1:0][1:0] hway;
    always_comb
        for (int p = 0; p < PORTS; p++) begin
            hit[p] = 0; hway[p] = 0; entry[p] = '0;
            for (int w = 0; w < 4; w++)
                if (v[vpn[p][L +: S]][w] && tag[vpn[p][L +: S]][w] == vpn[p][19:L+S]) begin
                    hit[p] = 1; hway[p] = 2'(w); entry[p] = e[vpn[p][L +: S]][w];
                end
            if (LARGE) entry[p].ppn[9:0] = vpn[p][9:0];
        end

    // A fill replaces an entry of the same page, an invalid way or the victim.
    logic [S-1:0] fs;
    logic [1:0] fw;
    assign fs = fill_vpn[L +: S];
    always_comb begin
        fw = plru[fs][0] ? {1'b1, plru[fs][2]} : {1'b0, plru[fs][1]};
        for (int w = 3; w >= 0; w--) if (!v[fs][w]) fw = 2'(w);
        for (int w = 0; w < 4; w++) if (v[fs][w] && tag[fs][w] == fill_vpn[19:L+S]) fw = 2'(w);
        plru_n = plru;
        for (int p = 0; p < PORTS; p++)
            if (used[p] && hit[p]) plru_n[vpn[p][L +: S]] = touch(plru_n[vpn[p][L +: S]], hway[p]);
        if (fill) plru_n[fs] = touch(plru_n[fs], fw);
    end

    always_ff @(posedge clk) begin
        plru <= rst_n ? plru_n : '0;
        if (fill) begin
            v[fs][fw] <= 1;
            big[fs][fw] <= part4m;
            tag[fs][fw] <= fill_vpn[19:L+S];
            e[fs][fw] <= fill_entry;
        end
        // INVLPG drops every part of a 4 MiB page.
        if (flush_page)
            for (int s = 0; s < SETS; s++) for (int w = 0; w < 4; w++)
                if (s == int'(flush_vpn[L +: S]) && tag[s][w] == flush_vpn[19:L+S] ||
                    !LARGE && big[s][w] && 20'(tag[s][w]) >> (10 - S) == 20'(flush_vpn[19:10])) v[s][w] <= 0;
        if (!rst_n || flush_all) v <= '0;
    end
endmodule
/* verilator lint_on UNUSEDSIGNAL */
