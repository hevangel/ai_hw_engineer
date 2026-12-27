// The rest of a multiprocessor system for the core benches: with `snoop_on` set it
// takes the P5 bus at random times with AHOLD, HOLD or BOFF#, runs inquire
// cycles and plays a second cache that keeps lines in the S state. It checks
// Intel 241428-003 sec. 3.7, 6.3.3 and 6.4:
//
//  * HIT# and HITM# answer two clocks after EADS#; HITM# is never low
//    without HIT# low, and rises after the write-back
//  * no ADS# while HLDA or BOFF# is active, or with AHOLD high, except the
//    write-back of the snooped line, which starts at quadword 0 and goes
//    before any other cycle; AHOLD is held until it is over
//  * HLDA comes within LIMIT clocks and never with LOCK# low
//  * after an inquiry with INV high, the line is in neither cache and is not
//    written back again until the processor has read it anew
//  * after one with INV low, the processor does not write the line without
//    a bus cycle: the copy kept here stays equal to the processor's view
//
// The program must not notice any of it.
// Included by a bench with instances `dut` (p5_cpu) and `bus` (p5_bus_model).
// Its pins are declared in p5_pins.svh.
if (1) begin : snooper
    localparam int LIMIT = 3000;
    logic on, active;
    logic [31:3] ad;
    assign on = snoop_on;
    assign active = bus.active;          // a bus cycle is open
    assign ad = bus.ad;                  // its address
    /* verilator lint_off WIDTHEXPAND */
    /* verilator lint_off WIDTHTRUNC */
    typedef enum logic [2:0] {WAIT, OWN, EADS, ANSWER, WRITEBACK, COPY, NEXT} st_t;
    st_t st;
    logic [1:0] how;                     // 0 AHOLD, 1 HOLD, 2 BOFF#
    logic [31:0] rng;
    logic [31:5] seen [16];
    logic [3:0] put;
    int gap, wait_n, more;
    // Lines kept in the second cache
    logic [31:5] ctag [8];
    logic [7:0] cvalid;
    logic [7:0] cdata [8][32];
    logic [31:5] gone [8];               // lines taken away with INV
    logic [7:0] gvalid;
    logic q_ahold, q_boff, q_hlda;
    initial begin
        hold = 0; ahold = 0; eads_n = 1; inv = 0; a_in = 0; st = WAIT; rng = 32'h89abcdef; put = 0;
        gvalid = 0;
        for (int i = 0; i < 8; i++) gone[i] = 0;
        gap = 50; wait_n = 0; more = 0; cvalid = 0; n_snoop = 0; n_hit = 0; n_mod = 0; how = 0;
        for (int i = 0; i < 16; i++) seen[i] = 0;
        for (int i = 0; i < 8; i++) ctag[i] = 0;
        q_ahold = 0; q_boff = 0; q_hlda = 0;
    end
    always_comb begin
        // An open cycle of the line that is being inquired for a copy, also a
        // write, must leave it shared.
        shared = on && st != WAIT && st != OWN && st != EADS && !inv && a_in == ad[31:5];
        for (int i = 0; i < 8; i++) if (!bus.wr && cvalid[i] && ctag[i] == ad[31:5]) shared = 1;
    end

    // Protocol checks on what the processor drives in this clock, against the
    // pins it sampled at the last rising edge.
    always @(posedge clk) if (rst_n && on) begin
        q_ahold <= ahold;
        q_boff <= !boff_n;
        q_hlda <= hlda;
        if (!hitm_n && hit_n) $fatal(1, "snoop: HITM# without HIT#");
        if (hlda && !lock_n) $fatal(1, "snoop: HLDA in a locked sequence");
        if (!ads_n) begin
            if (hlda || q_boff) $fatal(1, "snoop: ADS# while the bus is given away");
            if (!hitm_n && !(m_io_n && w_r_n && !cache_n && a == {a_in, 2'b00}))
                $fatal(1, "snoop: ADS# of another cycle (%h) while HITM# is low for %h", {a, 3'b0}, {a_in, 5'b0});
            if (hitm_n && q_ahold) $fatal(1, "snoop: ADS# %h with AHOLD high", {a, 3'b0});
        end
    end

    always @(negedge clk) if (rst_n && on) begin
        #0.2;
        rng = {rng[30:0], rng[31] ^ rng[21] ^ rng[1] ^ rng[0]};
        rng = {rng[30:0], rng[31] ^ rng[21] ^ rng[1] ^ rng[0]};
        if (!ads_n && m_io_n) begin
            seen[put] = a[31:5];
            put++;
            for (int i = 0; i < 8; i++) if (gvalid[i] && gone[i] == a[31:5]) begin
                if (w_r_n && !cache_n) $fatal(1, "snoop: write-back of line %h, which was given up", {a[31:5], 5'b0});
                if (!w_r_n) gvalid[i] = 0;
            end
            // A write on the bus invalidates the copy.
            if (w_r_n) for (int i = 0; i < 8; i++) if (ctag[i] == a[31:5]) cvalid[i] = 0;
        end
        // One copy per clock, between bus cycles. A store miss or a write to an
        // S line has its bus cycle queued before it changes anything here.
        if (!active && ads_n && !dut.b_req && !dut.s_req && !dut.snp_pending && cvalid[rng[4:2]])
            for (int i = 0; i < 32; i++)
                if (peek({ctag[rng[4:2]], 5'(i)}) != cdata[rng[4:2]][i])
                    $fatal(1, "snoop: line %h changed without a bus cycle", {ctag[rng[4:2]], 5'b0});
        eads_n = 1;
        wait_n++;
        if (wait_n > LIMIT) $fatal(1, "snoop: no answer in state %0d, how %0d", st, how);
        case (st)
            WAIT: begin
                wait_n = 0;
                if (gap != 0 && !(!boff_n && rng[0])) gap--;
                else begin
                    how = !boff_n ? 2'd2 : {1'b0, rng[5]};
                    more = rng[9:8];
                    st = OWN;
                    if (how == 0) begin ahold = 1; st = EADS; end
                    if (how == 1) hold = 1;
                    if (how == 2) st = EADS;
                end
            end
            OWN: if (hlda) st = EADS;
            EADS: if (how == 2 && boff_n) begin st = WAIT; gap = rng[14:8]; end
            else begin
                eads_n = 0;
                inv = rng[12];
                a_in = rng[17:16] == 0 && active ? ad[31:5] : seen[rng[23:20]];
                if (inv) for (int i = 0; i < 8; i++) if (ctag[i] == a_in) cvalid[i] = 0;
                wait_n = 0;
                n_snoop++;
                st = ANSWER;
            end
            ANSWER: if (wait_n == 2) begin
                // EADS# was sampled one clock and a half ago
                if (!hit_n) n_hit++;
                if (!hitm_n) begin
                    n_mod++;
                    // The write-back needs the bus.
                    if (how == 1) hold = 0;
                    st = WRITEBACK;
                end else st = inv || hit_n || (how == 2 && boff_n) ? NEXT : COPY;
            end
            WRITEBACK: if (hitm_n) st = inv || how != 0 ? NEXT : COPY;
            COPY: if (!active && ads_n) begin
                logic [2:0] k;
                logic held;
                k = rng[2:0];
                held = 0;
                for (int i = 0; i < 8; i++) if (cvalid[i] && ctag[i] == a_in) held = 1;
                if (!held && dut.b_req == 0) begin
                    ctag[k] = a_in;
                    cvalid[k] = 1;
                    for (int i = 0; i < 32; i++) cdata[k][i] = peek({a_in, 5'(i)});
                end
                st = NEXT;
            end
            default: begin                                       // NEXT
                if (inv && how != 2 && ahold &&
                    ((dut.dcache.st0[a_in[11:5]] != 0 && dut.dcache.tag0[a_in[11:5]] == a_in[31:12]) ||
                     (dut.dcache.st1[a_in[11:5]] != 0 && dut.dcache.tag1[a_in[11:5]] == a_in[31:12])))
                    $fatal(1, "snoop: line %h survived INV", {a_in, 5'b0});
                if (inv && how == 0 && !active) begin gone[rng[27:25]] = a_in; gvalid[rng[27:25]] = 1; end
                if (more != 0 && how != 2 && (how == 0 || hlda)) begin more--; st = EADS; end
                else begin
                    ahold = 0;
                    hold = 0;
                    gap = rng[24] ? rng[10:8] : rng[14:8];
                    st = WAIT;
                end
            end
        endcase
    end
    /* verilator lint_on WIDTHTRUNC */
    /* verilator lint_on WIDTHEXPAND */
end
