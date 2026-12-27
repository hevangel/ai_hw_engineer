// Bus unit with an arbitrary core and an arbitrary board: the rules of AMD
// 18524C sec. 5.2 that keep two bus masters apart, and the completion of each
// request exactly once, in order, with the right number of transfers; also
// when two cycles overlap after NA# (data sheet 18522F p. 47 to 50). The
// processor clock equals CLK here; other ratios are covered by simulation.
module k5_biu_props
    import k5_pkg::*;
#(
    parameter int COV = 0
) (
    input logic clk,
    input logic bv_i,
    input bus_req_t bq_i,
    input logic [255:0] bline,
    input snr_t sr,
    input logic [63:0] d_i, input logic [7:0] dp_i, input logic [31:5] a_i, input logic ap_i,
    input logic brdy_n, ken_n, na_n, wbwt, boff_n, ahold, hold, eads_n, inv, ewbe_n, pen_n, buschk_n,
    output logic cov                    // reachable state, so that the proof is not vacuous
);
    logic [4:0] t = 0;
    always_ff @(posedge clk) if (t != 31) t <= t + 5'd1;
    logic rst;
    assign rst = t < 2;
    bus_req_t bq;
    logic bv, busy = 0;
    bus_rsp_t bs;
    snq_t sn;
    logic ewbe_ok, mchk, mchk_pen;
    logic [31:0] mc_addr; logic [4:0] mc_type;
    logic ads_n, a_oe, c_oe, ap_o, cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc, d_oe, breq, hlda, hit_n, hitm_n, apchk_n, pchk_n;
    logic [31:3] a_o; logic [7:0] be_n, dp_o; logic [63:0] d_o;
    // The core gives up to two requests. Writebacks, locked cycles, special and
    // interrupt acknowledge cycles are given only when no other is under way.
    // A locked sequence is a read followed by its last write.
    logic inlock = 0;
    logic legal, alone;
    bus_req_t fq [2];                   // requests under way, oldest first
    logic [1:0] fn = 0;
    assign alone = bq_i.lock || bq_i.op == BR_WB || bq_i.op == BR_SPEC || bq_i.op == BR_INTA;
    assign legal = bq_i.op <= BR_CODEFILL && (!bq_i.lock || ((bq_i.op == BR_READ && !bq_i.last && !inlock) || (bq_i.op == BR_WRITE && bq_i.last && inlock))) && (!inlock || bq_i.lock) &&
                   bq_i.be != 0 && bq_i.kind != 2'd3 && (!alone || bs.empty);
    assign bq = bq_i;
    assign bv = t >= 4 && bv_i && legal;
    logic take;
    assign take = bv && bs.ready;
    always_ff @(posedge clk) begin
        if (take) inlock <= bq_i.lock && !bq_i.last;
        if (bs.done) fq[0] <= fq[1];
        if (take) fq[fn[0] && !bs.done] <= bq_i;
        fn <= fn + 2'(take) - 2'(bs.done);
        if (t < 4) begin fn <= 0; inlock <= 0; end
    end
    k5_biu dut (.cclk(clk), .crst_n(!rst), .bv, .bq, .bline, .bs, .sn, .sr('{sr.hit || sr.hitm, sr.hitm, sr.line}), .ewbe_ok, .mchk, .mchk_pen, .mc_addr, .mc_type, .clk, .rst,
        .ads_n, .a_o, .a_oe, .c_oe, .ap_o, .be_n, .cache_n, .dc, .mio, .wr, .lock_n, .pcd, .pwt, .scyc, .d_o, .dp_o, .d_oe, .breq, .hlda, .hit_n, .hitm_n, .apchk_n, .pchk_n,
        .d_i, .dp_i, .a_i, .ap_i, .brdy_n, .ken_n, .na_n, .wbwt, .boff_n, .ahold, .hold, .eads_n, .inv, .ewbe_n, .pen_n, .buschk_n);

    // One clock of history of the pins
    logic boff1 = 0, hold1 = 0, hold2 = 0, ahold1 = 0, hlda1 = 0, ads1 = 0, hitm1 = 0, ahold2 = 0, boff2 = 0, win = 0, open = 0, ending = 0;
    logic [2:0] left = 0;
    logic kv = 0, kn = 0, snwb = 0;
    logic [31:5] sna;
    // The cycle whose data moves, and the one that started behind it
    typedef struct packed {logic cache, mio, dc, wr, lock;} cyc_t;
    cyc_t pin, cy, nx;
    logic two = 0, turn = 0, na1 = 0, na2 = 0, na3 = 0, ewh = 0;
    assign pin = '{!cache_n, mio, dc, wr, !lock_n};
    logic ads, brdy, lastb;
    assign ads = !ads_n && c_oe;
    assign brdy = open && !turn && !brdy_n && boff_n;
    logic know;
    assign know = kv ? kn : ken_n;
    logic one;                          // a single transfer
    assign one = !cy.cache || (!cy.wr && know);
    assign lastb = brdy && (one || left == 1);
    logic nas;                          // NA# counts
    assign nas = open && !two && !(ads) && !kv && !na_n && boff_n;
    logic behind;                       // this ADS# starts a cycle behind another one
    assign behind = ads && open;
    // 0 code, 1 cacheable code, 2 memory data read, 3 I/O read, 4 write, 5 others
    function automatic logic [2:0] kind(input cyc_t c);
        kind = c.lock || (c.cache && c.wr) || (!c.mio && !c.dc) ? 3'd5 : c.wr ? 3'd4 : !c.mio ? 3'd3 : c.dc ? 3'd2 : c.cache ? 3'd1 : 3'd0;
    endfunction
    logic [2:0] ka, kb;
    assign ka = kind(cy) == 1 && kn ? 3'd0 : kind(cy);
    assign kb = kind(pin);
    logic pair;
    assign pair = kb != 5 && (ka == 4 || (ka == 2 && kb < 2) || (ka == 1 && kb != 4) || (ka == 0 && (kb == 2 || kb == 3)));
    logic lockseq = 0, second = 0, firsta = 0, snend = 0;
    logic [1:0] drv;                    // the request that this ADS# belongs to
    assign drv = behind || bs.done ? 2'd1 : 2'd0;     // a request that ends now is still the first
    bus_req_t dr;
    assign dr = fq[drv[0]];
    always_ff @(posedge clk) begin
        boff1 <= !boff_n; hold1 <= hold; hold2 <= hold1; ahold1 <= ahold; hlda1 <= hlda; ads1 <= ads; hitm1 <= !hitm_n; ahold2 <= ahold1; boff2 <= boff1;
        // An inquire address is sampled from two clocks after AHOLD or BOFF#, or with HLDA (table 5-1).
        win <= !eads_n && ((ahold && ahold1 && ahold2) || (boff1 && boff2) || (hlda && hold1));
        if (sn.v) sna <= sn.pa;
        if (nas) na1 <= 1;
        na2 <= na1; na3 <= na2;
        if (open && !turn && !kv && brdy) begin kv <= 1; kn <= ken_n; end
        if (nas) begin kv <= 1; kn <= ken_n; end
        if (brdy) left <= left - 3'd1;
        turn <= 0;
        if (ads && !behind) begin open <= 1; cy <= pin; left <= 4; kv <= 0; snwb <= !hitm_n; na1 <= 0; na2 <= 0; na3 <= 0; end
        if (behind) begin two <= 1; nx <= pin; end
        if (lastb) begin
            open <= two || behind; two <= 0; left <= 4; kv <= 0; na1 <= 0; na2 <= 0;
            cy <= two ? nx : pin;
            turn <= (two || behind) && cy.wr && !(two ? nx.wr : pin.wr);
        end
        if (!boff_n) begin open <= 0; two <= 0; turn <= 0; na1 <= 0; na2 <= 0; na3 <= 0; end
        if (!ewbe_n) ewh <= 0; else if (lastb && cy.wr && (cy.mio || cy.dc)) ewh <= 1;
        ending <= lastb && !snwb; snend <= lastb && snwb;
        firsta <= lastb && !cy.mio && !cy.dc && !cy.wr && !second;
        if (lastb && !cy.mio && !cy.dc && !cy.wr) second <= !second;
        if (t < 4) begin open <= 0; two <= 0; turn <= 0; ewh <= 0; second <= 0; na1 <= 0; na2 <= 0; na3 <= 0; end
        if (t >= 4) begin
            // Who drives the bus
            assert (c_oe == (!boff1 && !hlda));
            assert (a_oe == (!boff1 && !hlda && !ahold1));
            if (hlda && !hlda1) assert (hold2 && !open && !ending);
            if (hlda1 && !hlda) assert (!hold2);
            if (hlda) assert (hold2);
            assert (!(d_oe && c_oe) || (open && cy.wr && !turn));
            if (sn.v) assert (win);
            // Address strobes
            if (ads) begin
                assert (!ads1);
                // The first cycle must be over, or NA# came three clocks ago and AMD lists the pair.
                if (open) assert (na3 && !two && pair && hitm_n);
                if (ending && !open) assert (na3 && hitm_n);
                assert (!hlda1);
                assert (!ahold1 || !hitm_n);
                if (!hitm_n) assert (hitm1 && wr && !cache_n && mio && be_n == 0);      // the writeback goes first
                if (!hitm_n && a_oe) assert (a_o[31:5] == sna);
                assert (cache_n || mio);
                assert (breq);
                if (ewh && hitm_n) assert (!wr || (!mio && !dc));
                // The requests start in their order, with their address and bytes
                if (hitm_n) begin
                    assert (fn > drv);
                    if (dr.op != BR_INTA) assert (a_o == dr.addr[31:3]);
                    if (dr.op == BR_READ || dr.op == BR_FILL || dr.op == BR_WRITE || dr.op == BR_IOR || dr.op == BR_IOW) assert (be_n == ~dr.be);
                    assert (wr == (dr.op == BR_WRITE || dr.op == BR_WB || dr.op == BR_IOW || dr.op == BR_SPEC));
                    assert (dc == !(dr.op == BR_CODE || dr.op == BR_CODEFILL || dr.op == BR_INTA || dr.op == BR_SPEC));
                    assert (mio == !(dr.op == BR_IOR || dr.op == BR_IOW || dr.op == BR_INTA || dr.op == BR_SPEC));
                end
            end
            // Each request ends once, after its last transfer
            if (ending && !firsta) assert (bs.done);
            if (bs.done) assert ((ending && !firsta) || snend);
            if (ads && !mio && !dc && !wr) assert (!lock_n && a_o == 0 && be_n == (second ? 8'hfe : 8'hef));
            if (bs.done) assert (fn != 0 && bs.kind == fq[0].kind);
            if (bs.beat) assert (fn != 0 && bs.kind == fq[0].kind);
            assert (bs.empty == (fn == 0));
        end
    end
    // Reached: the data bus turns around between two cycles, or a second cacheable
    // code read starts behind a first one (the fetch unit never asks for that).
    assign cov = t > 4 && (COV == 0 ? turn : behind && ka == 1 && kb == 1);
endmodule
