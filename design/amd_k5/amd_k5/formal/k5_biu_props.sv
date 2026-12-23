// Bus unit with an arbitrary core and an arbitrary board: the rules of AMD
// 18524C sec. 5.2 that keep two bus masters apart, and the completion of each
// request exactly once with the right number of transfers. The processor clock
// equals CLK here; other ratios are covered by simulation.
module k5_biu_props
    import k5_pkg::*;
(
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
    // The core presents one request at a time and holds it until it is done.
    // A locked sequence is a read followed by its last write.
    logic inlock = 0;
    logic legal;
    assign legal = bq_i.op <= BR_CODEFILL && (!bq_i.lock || ((bq_i.op == BR_READ && !bq_i.last && !inlock) || (bq_i.op == BR_WRITE && bq_i.last && inlock))) && (!inlock || bq_i.lock) && bq_i.be != 0;
    bus_req_t held;
    assign bq = busy ? held : bq_i;
    assign bv = t >= 4 && !bs.done && (busy || (bv_i && legal));
    always_ff @(posedge clk) begin
        if (bv && !busy) begin busy <= 1; held <= bq_i; inlock <= bq_i.lock && !bq_i.last; end
        if (bs.done) busy <= 0;
    end
    k5_biu dut (.cclk(clk), .crst_n(!rst), .bv, .bq, .bline, .bs, .sn, .sr('{sr.hit || sr.hitm, sr.hitm, sr.line}), .ewbe_ok, .mchk, .mchk_pen, .mc_addr, .mc_type, .clk, .rst,
        .ads_n, .a_o, .a_oe, .c_oe, .ap_o, .be_n, .cache_n, .dc, .mio, .wr, .lock_n, .pcd, .pwt, .scyc, .d_o, .dp_o, .d_oe, .breq, .hlda, .hit_n, .hitm_n, .apchk_n, .pchk_n,
        .d_i, .dp_i, .a_i, .ap_i, .brdy_n, .ken_n, .na_n, .wbwt, .boff_n, .ahold, .hold, .eads_n, .inv, .ewbe_n, .pen_n, .buschk_n);

    // One clock of history of the pins
    logic boff1 = 0, hold1 = 0, hold2 = 0, ahold1 = 0, hlda1 = 0, ads1 = 0, hitm1 = 0, ahold2 = 0, boff2 = 0, win = 0, open = 0, own = 0, ending = 0;
    logic [2:0] left = 0;
    logic kv = 0, kn = 0, snwb = 0;
    logic [31:5] sna;
    logic ads, brdy, lastb;
    assign ads = !ads_n && c_oe;
    assign brdy = open && !brdy_n && boff_n;
    logic know;
    assign know = kv ? kn : ken_n;
    logic one;                          // a single transfer
    assign one = cache_n || (!wr && know);
    assign lastb = brdy && (one || left == 1);
    logic lockseq = 0, second = 0, firsta = 0, snend = 0;
    always_ff @(posedge clk) begin
        boff1 <= !boff_n; hold1 <= hold; hold2 <= hold1; ahold1 <= ahold; hlda1 <= hlda; ads1 <= ads; hitm1 <= !hitm_n; ahold2 <= ahold1; boff2 <= boff1;
        // An inquire address is sampled from two clocks after AHOLD or BOFF#, or with HLDA (table 5-1).
        win <= !eads_n && ((ahold && ahold1 && ahold2) || (boff1 && boff2) || (hlda && hold1));
        if (!eads_n && hitm_n && sn.v == 0) sna <= sna;
        if (sn.v) sna <= sn.pa;
        if (ads) begin open <= boff_n; left <= 4; kv <= 0; snwb <= !hitm_n; end
        if (open && !kv && (!na_n || brdy) && boff_n) begin kv <= 1; kn <= ken_n; end
        if (brdy) left <= left - 3'd1;
        if (lastb || !boff_n) open <= 0;
        ending <= lastb && !snwb; snend <= lastb && snwb;
        firsta <= lastb && !mio && !dc && !wr && !second;
        if (lastb && !mio && !dc && !wr) second <= !second;
        if (ads && !lock_n && boff_n) lockseq <= 1;
        if (t < 4) begin open <= 0; lockseq <= 0; second <= 0; end
        if (t >= 4) begin
            // Who drives the bus
            assert (c_oe == (!boff1 && !hlda));
            assert (a_oe == (!boff1 && !hlda && !ahold1));
            if (hlda && !hlda1) assert (hold2 && !open && !ending);
            if (hlda1 && !hlda) assert (!hold2);
            if (hlda) assert (hold2);
            assert (!(d_oe && c_oe) || open);
            if (sn.v) assert (win);
            // Address strobes
            if (ads) begin
                assert (!ads1);
                assert (!open && !ending);
                assert (!hlda1);
                assert (!ahold1 || !hitm_n);
                if (!hitm_n) assert (hitm1 && wr && !cache_n && mio && be_n == 0);      // the writeback goes first
                if (!hitm_n && a_oe) assert (a_o[31:5] == sna);
                assert (cache_n || mio);
                assert (breq);
            end
            // Each request ends once, after its last transfer
            if (ending && !firsta) assert (bs.done);
            if (bs.done) assert ((ending && !firsta) || snend);
            if (ads && !mio && !dc && !wr) assert (!lock_n && a_o == 0 && be_n == (second ? 8'hfe : 8'hef));
            if (bs.done) assert (busy);
        end
    end
    assign cov = t > 4 && ads && !hitm_n && wr;
endmodule
