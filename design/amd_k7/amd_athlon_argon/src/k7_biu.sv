// Bus unit: requests, victims, writes and probes between the memory side of the L2 and the pins (specification 5 and 9.9).
//
// Eight miss buffers (MAF), eight victim buffers (VDB) and four write buffers; their numbers are the IDs on the bus.
module k7_biu
    import k7_pkg::*;
#(
    parameter int CREDITS = 4,                  // ASSUMPTION A51
    parameter int DIN     = 4,
    parameter int DOUT    = 22
) (
    input  logic               clk, rst_n,
    // Pins (DS table 2). SDATA and SCHECK: one direction each here, `sdata_oe` turns the drivers on
    input  logic               sysclk, connect, clkfwdrst,
    output logic               procrdy,
    output logic [14:2]        saddout_n,
    output logic               saddoutclk_n,
    input  logic [14:2]        saddin_n,
    input  logic               saddinclk_n, sfillval_n, sdatainval_n, sdataoutval_n,
    output logic [63:0]        sdata_out_n,
    output logic [7:0]         scheck_out_n,
    output logic               sdata_oe,
    output logic [3:0]         sdataoutclk_n,
    input  logic [63:0]        sdata_in_n,
    input  logic [7:0]         scheck_in_n,
    input  logic [3:0]         sdatainclk_n,
    // Power management: an event that ends Halt or Stop Grant; the core clock may slow down
    input  logic               wake,
    output logic               slow,
    // For the machine check
    output logic               err_one, err_two, err_data,      // check bits; ReadDataError
    output logic               late,                            // the system's clock does not fit
    // Lines
    input  logic               sr_v,
    input  cmd_t               sr_cmd,
    input  logic [2:0]         sr_id,
    input  pline_t             sr_line,
    input  logic               sr_io,
    output logic               sr_ready,
    input  logic               keep,            // the L2 keeps code
    output logic               sa_v,
    output logic [2:0]         sa_id, sa_n,
    output logic [63:0]        sa_d,
    output moesi_t             sa_st,
    output logic               sa_all,
    input  logic               sw_v, sw_probe, sw_sh,
    input  pline_t             sw_line,
    input  logic [2:0]         sw_n,
    input  logic [63:0]        sw_d,
    output logic               sw_ready,
    output logic               sp_v,
    output logic [1:0]         sp_want,
    output logic [2:0]         sp_next,
    output pline_t             sp_line,
    input  logic               sp_done, sp_hit, sp_data,
    input  moesi_t             sp_st,
    // Past the caches
    input  logic               ur_v,
    input  part_t              ur,
    output logic               ur_ready,
    output logic               ua_v,
    output logic [63:0]        ua_d,
    input  logic               pw_v, pw_strict,
    input  part_t              pw,
    input  logic [2:0]         pw_n,
    input  logic [7:0]         pw_be,
    input  logic [63:0]        pw_d,
    input  logic               pw_last,
    output logic               pw_ready,
    output logic [3:0]         bh_v,            // writes that the system has not fetched
    output pline_t [3:0]       bh_line,
    output logic               bh_strict
`ifdef FORMAL
    // In place of the receiver, the transmitter, the connection and the probe unit: anything
    , input logic              f_say, f_on, f_c_v, f_c_rvb, f_c_rpb, f_c_ack, f_f_v, f_o_last, f_k_ready, f_vic_use, f_lost,
    input  logic [4:0]         f_c_op, f_f_op,
    input  logic [3:0]         f_c_id, f_o_id,
    input  logic [2:0]         f_f_id, f_f_n,
    input  pline_t             f_pl,
    input  logic [1:0]         f_want,
    input  logic               f_drop
`endif
);
    // ---- State ----
    typedef struct packed {
        logic        v, need;                   // need: not sent
        logic        begun;                     // data arrive
        logic        up;                        // SharedToDirty
        logic        won, lost;                 // its answer, for the L2
        logic        drop;                      // the line is not kept: buffer `slot` collects it (ASSUMPTION A61)
        logic [2:0]  slot;
        logic        un;                        // of the unit for uncached accesses, else of the L2 with number `id`
        logic [2:0]  id;
        logic        mod;
        bcmd_t       cmd;
        logic        view;                      // PA[34]
        logic [35:3] a;
        logic [7:0]  mask;
    } maf_t;
    typedef struct packed {
        logic        v, p, need;                // for memory; for a probe; WrVictimBlk not sent
        logic        fill, tx;                  // data come in, go out
        logic        sh;                        // state O
        pline_t      line;
    } vdb_t;
    typedef struct packed {
        logic        v, need, tx, strict;
        logic        rel;                       // free when the data have gone out
        bcmd_t       cmd;
        logic        view;
        logic [35:3] a;
        logic [7:0]  mask;
    } wrb_t;
    maf_t [7:0]   maf;
    vdb_t [7:0]   vdb;
    wrb_t [3:0]   wrb;
    logic [511:0] vd [8], wd [4];

    // ---- Connection, receiver, transmitter ----
    logic [4:0]   credit;                       // commands without an acknowledge
    logic         tick, clear, on, say, say_q, idle, rx_idle, want;
    logic         c_v, c_rvb, c_rpb, c_ack, p_v, f_v, f_ready, o_v, o_last, r_v, r_more, r_take, k_v, k_take, pq_idle;
    logic [4:0]   c_op, f_op;
    logic [3:0]   c_id, o_id;
    logic [2:0]   f_id, f_n, o_q;
    logic [63:0]  f_d, f_q, o_d;
    logic [7:0]   f_c, o_c;
    logic         f_one, f_two;
    probe_t       p;
    resp_t        r;
    xfer_t [3:0]  k;
`ifndef FORMAL
    k7_conn u_conn (.clk, .rst_n, .sysclk, .connect, .clkfwdrst, .procrdy, .tick, .clear, .on, .slow, .wake(wake || want), .idle,
        .say, .sip());
    k7_brx #(.DIN(DIN), .DOUT(DOUT)) u_rx (.clk, .rst_n, .clear, .saddin_n, .saddinclk_n, .sfillval_n, .sdatainval_n, .sdataoutval_n,
        .sdata_n(sdata_in_n), .scheck_n(scheck_in_n), .sdatainclk_n, .c_v, .c_op, .c_rvb, .c_rpb, .c_ack, .c_id, .p_v, .p, .f_v, .f_id,
        .f_n, .f_op, .f_d, .f_c, .f_ready, .tick, .o_v, .o_last, .o_id, .o_q, .idle(rx_idle), .late);
    k7_btx u_tx (.clk, .rst_n, .clear, .tick, .r_v, .r, .r_more, .r_take, .k_v, .k, .k_take, .d_v(o_v), .d(o_d), .dc(o_c), .saddout_n,
        .saddoutclk_n, .sdata_n(sdata_out_n), .scheck_n(scheck_out_n), .sdata_oe, .sdataoutclk_n);
`else
    assign {say, on, c_v, c_rvb, c_rpb, c_ack, f_v, o_last, c_op, f_op, c_id, o_id, f_id, f_n} =
           {f_say, f_on, f_c_v, f_c_rvb, f_c_rpb, f_c_ack, f_f_v, f_o_last, f_c_op, f_f_op, f_c_id, f_o_id, f_f_id, f_f_n};
    assign k_take = k_v && f_k_ready;
    assign {tick, clear, slow, procrdy, rx_idle, p_v, o_v, r_v, r_more, r_take, o_q, f_d, f_c, p, r, late, saddout_n, saddoutclk_n, sdata_out_n,
            scheck_out_n, sdata_oe, sdataoutclk_n} = '0;
`endif
    assign o_d = o_id[3] ? wd[o_id[1:0]][64 * o_q +: 64] : vd[o_id[2:0]][64 * o_q +: 64];
`ifndef FORMAL
    k7_secc u_ecc (.d(o_d), .c(o_c), .in(f_d), .in_c(f_c), .q(f_q), .one(f_one), .two(f_two));
`else
    assign {o_c, f_q, f_one, f_two} = '0;
`endif

    // ---- Free buffers ----
    logic [7:0] v_free, m_free;
    logic       v_one, v_two, m_one;            // one, two free ones
    logic [2:0] v_i, m_i;
    logic       w_first, w_mid;                 // of the write command
    logic [1:0] wt, wh;                         // the next one to fill, to send
    logic [2:0] s_i;                            // buffer for the line from the L2
    logic       s_ok;
    always_comb begin
        v_i = '0; m_i = '0;
        for (int i = 7; i >= 0; i--) begin
            v_free[i] = !vdb[i].v && !vdb[i].p && !vdb[i].fill && !vdb[i].tx;
            m_free[i] = !maf[i].v;
            if (v_free[i]) v_i = 3'(i);
            if (m_free[i]) m_i = 3'(i);
        end
        v_one = v_free != '0; v_two = (v_free & (v_free - 8'd1)) != '0;     // the last one is for a probe
        m_one = m_free != '0;
    end
    function automatic logic leaving(pline_t l);        // the system may still need the line from here
        leaving = 1'b0;
        for (int i = 0; i < 8; i++) if ((vdb[i].v || vdb[i].p || vdb[i].fill) && vdb[i].line == l) leaving = 1'b1;
    endfunction

    // ---- From the L2 and the unit for uncached accesses ----
    logic s_new, u_new, s_drop, n_slot;
    logic s_start;                              // the first quadword of a line from the L2
    always_comb begin
        s_start  = sw_v && sw_n == '0 && !s_ok;
        s_drop   = sr_cmd == C_RDN || (sr_cmd == C_RDI && !keep);
        sr_ready = m_one && !leaving(sr_line) && (!s_drop || (v_two && !s_start));
        // Masked reads of memory do not exist (ASSUMPTION A54)
        ur_ready = m_one && !(sr_v && sr_ready) && !leaving(ur.a[35:6]) && (ur.io || (v_two && !s_start));
        s_new    = sr_v && sr_ready;
        u_new    = ur_v && ur_ready;
        n_slot   = (s_new && s_drop) || (u_new && !ur.io);
        sw_ready = s_ok;
        w_first  = !w_mid;
        pw_ready = w_mid || (!say_q && !wrb[wt].v && !leaving(pw.a[35:6]));       // the special cycle waits for the end of a command
        for (int i = 0; i < 4; i++) begin bh_v[i] = wrb[i].v; bh_line[i] = wrb[i].a[35:6]; end
        bh_strict = 1'b0;
        for (int i = 0; i < 4; i++) if (wrb[i].v && wrb[i].strict) bh_strict = 1'b1;
        want = sr_v || ur_v || pw_v || sw_v;
        idle = rx_idle && pq_idle && m_free == '1 && v_free == '1 && bh_v == '0 && credit == '0 && !say_q && !want;
    end

    // ---- The next command: the three kinds take turns ----
    localparam pline_t SPECIAL = 30'h07e00000;  // 1_F800_0000
    logic [1:0] kind, last;                     // 0: write, 1: request, 2: victim
    logic [2:0] kwho, mr, vr;                   // mr, vr: where the search starts
    logic [2:0] can;
    logic [2:0] mi, vi;
    logic       out;                            // lines are on their way to memory
    always_comb begin
        can = '0; mi = '0; vi = '0; out = 1'b0;
        for (int i = 0; i < 8; i++) out = out || vdb[i].v || vdb[i].tx;
        // A special cycle tells the system about WBINVD, Halt or Stop Grant: what was written before it must have arrived
        can[0] = wrb[wh].v && wrb[wh].need && !(out && !wrb[wh].view && wrb[wh].a[35:6] == SPECIAL);
        for (int i = 7; i >= 0; i--) begin
            if (maf[3'(mr + 3'(i))].v && maf[3'(mr + 3'(i))].need) begin can[1] = 1'b1; mi = mr + 3'(i); end
            if (vdb[3'(vr + 3'(i))].v && vdb[3'(vr + 3'(i))].need) begin can[2] = 1'b1; vi = vr + 3'(i); end
        end
        kind = last;
        for (int i = 3; i >= 1; i--) begin
            logic [2:0] c;
            c = 3'(last) + 3'(i);
            if (c >= 3'd3) c = c - 3'd3;
            if (can[c[1:0]]) kind = c[1:0];
        end
        k_v  = on && can != '0 && credit < 5'(CREDITS);
        unique case (kind)
            2'd0:    begin kwho = {1'b0, wh}; k = packet(wrb[wh].cmd, {wrb[wh].view, wrb[wh].a[33:3]}, wrb[wh].mask, kwho); end
            2'd1:    begin kwho = mi; k = packet(maf[mi].cmd, {maf[mi].view, maf[mi].a[33:3]}, maf[mi].mask, kwho); end
            default: begin kwho = vi; k = packet(BC_VICTIM, {1'b0, vdb[vi].line[33:6], 3'd0}, '1, kwho); end
        endcase
    end

    // ---- Answers ----
    logic       a_v, a_won, beat, double, unwrap;
    logic [2:0] a_i, qn;
    moesi_t     f_st;
    maf_t       fm;
    always_comb begin
        a_v = 1'b0; a_i = '0;
        for (int i = 7; i >= 0; i--) if (maf[i].v && (maf[i].won || maf[i].lost)) begin a_v = 1'b1; a_i = 3'(i); end
        a_won   = maf[a_i].won;
        f_ready = !a_v;
        beat    = f_v && f_ready;
        fm      = maf[f_id];
        double  = fm.cmd inside {BC_RDBYTES, BC_RDLWS};             // each quadword comes twice
        qn      = double ? {fm.a[5], f_op[1:0] ^ f_n[2:1]} : {f_op[1:0], 1'b0} ^ f_n;
        unwrap  = f_op == 5'd1;                                     // ReadDataError: the order does not matter
        if (unwrap) qn = double ? {fm.a[5], f_n[2:1]} : f_n;
        // E is as good as M for what will be written
        unique case (f_op[3:2])
            2'd2:    f_st = L_S;
            2'd3:    f_st = L_O;
            2'd1:    f_st = L_M;
            default: f_st = fm.mod ? L_M : L_E;
        endcase
        if (unwrap) f_st = fm.mod ? L_M : L_E;                      // ASSUMPTION A55
        sa_v   = a_v || (beat && !fm.un && (!double || !f_n[0]));
        sa_id  = a_v ? maf[a_i].id : fm.id;
        sa_n   = a_v ? 3'd0 : qn;
        sa_d   = unwrap ? '1 : fm.view || fm.cmd[4] || fm.up ? f_q : f_d;       // devices have no check bits
        sa_st  = a_v ? (a_won ? L_M : L_I) : fm.drop ? L_S : f_st;
        sa_all = !a_v && fm.up;
        ua_v   = beat && fm.un && (double ? !f_n[0] : 1'b1) && qn == fm.a[5:3];
        ua_d   = sa_d;
        err_one  = beat && f_one && !unwrap && (fm.cmd[4] || fm.up);
        err_two  = beat && f_two && !unwrap && (fm.cmd[4] || fm.up);
        err_data = beat && unwrap && f_n == '0;
    end

    // ---- Probes ----
    pline_t     pl;
    logic       p_busy, got_v, vic_v, vic_sent, vic_sh, p_done, vic_use, vic_take, vic_drop, vic_share, maf_v;
    logic [2:0] vic_i, maf_i;
    always_comb begin
        p_busy = 1'b0; vic_v = 1'b0; vic_i = '0; maf_v = 1'b0; maf_i = '0;
        for (int i = 0; i < 8; i++) begin
            if (vdb[i].p && vdb[i].line == pl) p_busy = 1'b1;
            if (maf[i].v && (maf[i].begun || maf[i].won || maf[i].lost) && maf[i].a[35:6] == pl) p_busy = 1'b1;
            if (vdb[i].v && vdb[i].line == pl) begin vic_v = 1'b1; vic_i = 3'(i); end
            if (maf[i].v && maf[i].up && !maf[i].need && maf[i].a[35:6] == pl) begin maf_v = 1'b1; maf_i = 3'(i); end
        end
        vic_sent = !vdb[vic_i].need;
        vic_sh   = vdb[vic_i].sh;
    end
    logic       lost_v;                         // a request that has not been sent is answered here
    logic [7:0] lost_i;
    always_comb for (int i = 0; i < 8; i++) lost_i[i] = lost_v && maf[i].v && maf[i].up && maf[i].need && maf[i].a[35:6] == pl;
`ifndef FORMAL
    k7_bprb u_prb (.clk, .rst_n, .p_v, .p, .line(pl), .busy(p_busy), .sp_v, .sp_want, .sp_next, .sp_line, .sp_done, .sp_hit, .sp_data, .sp_st,
        .got_v, .got_i(s_i), .vic_v, .vic_sent, .vic_sh, .vic_i, .hold(k_take), .done(p_done), .vic_use, .vic_take, .vic_drop, .vic_share,
        .maf_v, .maf_i, .gone(lost_v), .r_v, .r, .r_more, .r_take, .idle(pq_idle));
`else
    assign pl = f_pl;
    assign vic_use   = f_vic_use && vic_v && !k_take;
    assign vic_take  = vic_use && f_want != 2'd0 && !vdb[vic_i].p;
    assign vic_drop  = vic_use && !vic_sent && f_drop;
    assign vic_share = vic_use && !vic_sent && !f_drop;
    assign lost_v    = f_lost && !k_take;
    assign {pq_idle, p_done, sp_v, sp_want, sp_next, sp_line} = '0;
`endif
    assign got_v = sw_v && sw_ready && sw_n == 3'd7 && sw_probe;

    always_ff @(posedge clk) begin
        // ---- New requests ----
        if (s_new) begin
            maf[m_i] <= '{v: 1'b1, need: 1'b1, up: sr_cmd == C_UP, drop: s_drop && !sr_io, slot: v_i, id: sr_id, mod: sr_cmd inside {C_RDM, C_UP},
                          cmd: sr_io ? BC_RDQWS : sr_cmd == C_UP ? BC_DIRTY : sr_cmd == C_RDM ? BC_RDMOD : sr_cmd == C_RDI ? BC_RDI : BC_RDBLK,
                          view: 1'b0, a: {sr_line, 3'd0}, mask: '1, default: '0};
        end
        if (u_new) begin
            maf[m_i] <= '{v: 1'b1, need: 1'b1, drop: !ur.io, slot: v_i, un: 1'b1,
                          cmd: !ur.io ? BC_RDBLK : ur.cmd == P_QWS ? BC_RDQWS : ur.cmd == P_LWS ? BC_RDLWS : BC_RDBYTES,
                          view: 1'b0, a: ur.a, mask: ur.mask, default: '0};
            // The quadword that is wanted
            for (int i = 0; i < 8; i++) if (ur.cmd == P_QWS && ur.mask[i]) maf[m_i].a[5:3] <= 3'(i);
            for (int i = 0; i < 8; i++) if (ur.cmd == P_LWS && ur.mask[i]) maf[m_i].a[4:3] <= 2'(i >> 1);
        end
        if (n_slot && !(sr_v && sr_ready && sr_io)) begin
            vdb[v_i] <= '{fill: 1'b1, line: s_new ? sr_line : ur.a[35:6], default: '0};
        end
        // ---- Lines from the L2 ----
        if (s_start && (sw_probe ? v_one : v_two)) begin
            s_ok <= 1'b1; s_i <= v_i;
            vdb[v_i] <= '{fill: 1'b1, line: sw_line, default: '0};
        end
        if (sw_v && sw_ready) begin
            vd[s_i][64 * sw_n +: 64] <= sw_d;
            if (sw_n == 3'd7) begin
                s_ok <= 1'b0;
                vdb[s_i] <= '{v: !sw_probe, need: !sw_probe, p: sw_probe, sh: sw_sh, line: sw_line, default: '0};
            end
        end
        // ---- Writes ----
        if (pw_v && pw_ready) begin
            if (w_first) wrb[wt] <= '{v: 1'b1, strict: pw_strict, cmd: pw.cmd == P_QWS ? BC_WRQWS : pw.cmd == P_LWS ? BC_WRLWS : BC_WRBYTES,
                                      view: !pw.io, a: {pw.a[35:6], pw_n}, mask: pw.mask, default: '0};
            wd[wt][64 * pw_n +: 64] <= pw_d;
            w_mid <= !pw_last;
            if (pw_last) begin wrb[wt].need <= 1'b1; wt <= wt + 2'd1; end
        end
        if (say) say_q <= 1'b1;
        if (say_q && !w_mid && !wrb[wt].v) begin                        // Connect special cycle (DS table 4)
            wrb[wt] <= '{v: 1'b1, need: 1'b1, cmd: BC_WRLWS, a: {SPECIAL, 3'd0}, mask: 8'd1, default: '0};
            wd[wt] <= 512'h0004_0002; wt <= wt + 2'd1; say_q <= 1'b0;
        end
        // ---- Sent ----
        if (k_take) begin
            last <= kind;
            unique case (kind)
                2'd0:    begin wrb[wh].need <= 1'b0; wh <= wh + 2'd1; end
                2'd1:    begin maf[mi].need <= 1'b0; mr <= mi + 3'd1; end
                default: begin vdb[vi].need <= 1'b0; vr <= vi + 3'd1; end
            endcase
        end
        credit <= credit + 5'(k_take) - 5'(c_ack && credit != '0);
        // ---- Commands of the system ----
        if (c_v && c_op == 5'd4) maf[c_id[2:0]].won  <= 1'b1;
        if (c_v && c_op == 5'd5) maf[c_id[2:0]].lost <= 1'b1;
        if (c_v && c_op[4:2] == 3'b010) begin
            if (c_id[3]) wrb[c_id[1:0]].tx <= 1'b1;
            else vdb[c_id[2:0]].tx <= 1'b1;
        end
        if (c_rvb && !c_id[3]) vdb[c_id[2:0]].v <= 1'b0;
        if (c_rvb && c_id[3]) begin
            if (c_op[4:2] == 3'b010 || wrb[c_id[1:0]].tx) wrb[c_id[1:0]].rel <= 1'b1;
            else wrb[c_id[1:0]].v <= 1'b0;
        end
        if (c_rpb) vdb[c_id[2:0]].p <= 1'b0;
        if (o_last && !o_id[3]) vdb[o_id[2:0]].tx <= 1'b0;
        if (o_last && o_id[3]) begin wrb[o_id[1:0]].tx <= 1'b0; if (wrb[o_id[1:0]].rel || (c_rvb && c_id[3] && c_id[1:0] == o_id[1:0])) wrb[o_id[1:0]].v <= 1'b0; end
        // ---- Answers ----
        if (a_v) maf[a_i].v <= 1'b0;
        if (beat) begin
            maf[f_id].begun <= 1'b1;
            if (fm.drop) vd[fm.slot][64 * qn +: 64] <= sa_d;
            if (f_n == 3'd7) begin
                maf[f_id].v <= 1'b0;
                if (fm.drop) begin
                    vdb[fm.slot].fill <= 1'b0;
                    vdb[fm.slot].v    <= f_st inside {L_M, L_O} && !unwrap;
                    vdb[fm.slot].need <= 1'b1;
                    vdb[fm.slot].sh   <= f_st == L_O;
                end
            end
        end
        // ---- Probes ----
        if (vic_take) vdb[vic_i].p <= 1'b1;
        if (vic_drop) vdb[vic_i].v <= 1'b0;
        if (vic_share) vdb[vic_i].sh <= 1'b1;
        for (int i = 0; i < 8; i++) if (lost_i[i]) begin maf[i].need <= 1'b0; maf[i].lost <= 1'b1; end
        if (!rst_n) begin
            for (int i = 0; i < 8; i++) begin maf[i].v <= 1'b0; vdb[i] <= '0; end
            for (int i = 0; i < 4; i++) wrb[i].v <= 1'b0;
            wt <= '0; wh <= '0; w_mid <= 1'b0; s_ok <= 1'b0; say_q <= 1'b0; credit <= '0; last <= '0; mr <= '0; vr <= '0;
        end
    end
`ifdef FORMAL
    // Buffers and credits, for all that the L2 and the system may do
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    logic [7:0] f_other;                        // buffers that a probe can not count on
    logic [2:0] f_len;                          // writes that wait
    always_comb begin f_len = '0; for (int i = 0; i < 4; i++) f_len = f_len + 3'(wrb[i].v && wrb[i].need); end
    always_comb begin
        assume (rst_n == past);
        // The system: buffers are released and read when they have been sent, answers belong to requests
        if (c_v && c_op[4:2] == 3'b010 && !c_id[3]) assume (!vdb[c_id[2:0]].tx && !vdb[c_id[2:0]].fill && ((vdb[c_id[2:0]].v && !vdb[c_id[2:0]].need) || vdb[c_id[2:0]].p));
        if (c_v && c_op[4:2] == 3'b010 && c_id[3]) assume (wrb[c_id[1:0]].v && !wrb[c_id[1:0]].need && !wrb[c_id[1:0]].tx && !wrb[c_id[1:0]].rel && !(w_mid && c_id[1:0] == wt));
        assume (c_v || !(c_rvb || c_rpb || c_ack));
        if (c_rvb && !c_id[3]) assume (vdb[c_id[2:0]].v && !vdb[c_id[2:0]].need);
        if (o_last && o_id[3]) assume (wrb[o_id[1:0]].v);
        if (c_rvb && c_id[3]) assume (wrb[c_id[1:0]].v && !wrb[c_id[1:0]].need && !wrb[c_id[1:0]].rel && !(w_mid && c_id[1:0] == wt));
        if (c_rpb) assume (vdb[c_id[2:0]].p);
        if (c_ack) assume (credit != '0);
        if (o_last && !o_id[3]) assume (vdb[o_id[2:0]].tx);
        if (o_last && o_id[3]) assume (wrb[o_id[1:0]].tx);
        if (c_v && c_op inside {5'd4, 5'd5}) assume (maf[c_id[2:0]].v && !maf[c_id[2:0]].need && maf[c_id[2:0]].up && !maf[c_id[2:0]].won && !maf[c_id[2:0]].lost && !maf[c_id[2:0]].begun);
        if (f_v) assume (maf[f_id].v && !maf[f_id].need && !maf[f_id].won && !maf[f_id].lost);
        // The L2 sends each line in eight parts, and none that is also asked for, but for a probe (tb_l1.sv checks this)
        if (s_ok) assume (sw_v);
        for (int i = 0; i < 8; i++) if (s_start && !sw_probe && maf[i].v && maf[i].cmd[4]) assume (sw_line != maf[i].a[35:6]);
        if (sw_v && !sw_probe && s_new && !sr_io) assume (sw_line != sr_line);
        if (sw_v && !sw_probe && u_new && !ur.io) assume (sw_line != ur.a[35:6]);
        // cmd[4]: reads of lines. Those of devices leave nothing behind
        for (int i = 0; i < 8; i++) if (maf[i].v && maf[i].cmd[4])
            assume (!(s_new && !sr_io && sr_line == maf[i].a[35:6]) && !(u_new && !ur.io && ur.a[35:6] == maf[i].a[35:6]));
    end
    // `sw_probe` and `sw_line` do not change within a line
    logic f_probe;
    always_ff @(posedge clk) if (s_start) f_probe <= sw_probe;
    always_comb if (s_ok) assume (sw_probe == f_probe && sw_line == vdb[s_i].line);
    always_comb for (int i = 0; i < 8; i++) f_other[i] = vdb[i].v || (vdb[i].fill && !(s_ok && s_i == 3'(i) && f_probe));
    // 27 groups of rules, proved one at a time. Each may count on all of them in the clock before
    logic [26:0] f_bad;
    logic       f_held;
    logic [7:0][2:0] f_own;                     // whose line comes into this buffer: so no two requests have the same one
    always_ff @(posedge clk) if (n_slot) f_own[v_i] <= m_i;
    initial f_held = 1'b1;
    always_ff @(posedge clk) f_held <= f_bad == '0;
    always_comb begin
        assume (f_held);
        // Lines are only compared with each other. There are 21 at a time (8 + 8 buffers, 5 inputs), so five bits make all cases
        assume (sr_line[35:11] == '0 && ur.a[35:11] == '0 && sw_line[35:11] == '0 && pw.a[35:11] == '0 && pl[35:11] == '0);
        assert (!f_bad[`F_PART]);
    end
    always_comb begin
        f_bad = '0;
        // 0: credits and the state of buffers
        if (credit > 5'(CREDITS) || (k_take && credit >= 5'(CREDITS))) f_bad[0] = 1'b1;
        if (f_other == '1) f_bad[0] = 1'b1;                             // one is always left for a probe, or has its data
        if (s_ok && !vdb[s_i].fill) f_bad[0] = 1'b1;
        for (int i = 0; i < 8; i++) if ((vdb[i].line[35:11] != '0) || (maf[i].v && maf[i].a[35:11] != '0)) f_bad[0] = 1'b1;
        for (int i = 0; i < 8; i++) if (vdb[i].fill && (vdb[i].v || vdb[i].p || vdb[i].tx)) f_bad[0] = 1'b1;
        for (int i = 0; i < 8; i++) if (maf[i].v) begin
            // 3 to 10: a line that is not kept has a buffer, which nobody else has
            if (maf[i].drop) begin
                if (!(maf[i].cmd[4] && vdb[maf[i].slot].fill && (vdb[maf[i].slot].line == '0) == (maf[i].a[35:6] == '0) && !(s_ok && s_i == maf[i].slot))) f_bad[3 + i] = 1'b1;
                if (f_own[maf[i].slot] != 3'(i)) f_bad[3 + i] = 1'b1;
            end
            // 19 to 26: no request for a line that is in a victim buffer (EV6 table 4-34); 11 to 18: or on its way there. For line 0: any other
            // one could have this name
            for (int j = 0; j < 8; j++) if (maf[i].cmd[4] && vdb[j].line == '0 && maf[i].a[35:6] == '0) begin
                if (vdb[j].v) f_bad[19 + i] = 1'b1;
                if (vdb[j].fill && !(maf[i].drop && maf[i].slot == 3'(j)) && !(s_ok && s_i == 3'(j) && f_probe)) f_bad[11 + i] = 1'b1;
            end
        end
        // 1: numbers are free when they are used again
        if ((s_new || u_new) && (maf[m_i].v || (s_new && u_new))) f_bad[1] = 1'b1;
        if ((n_slot || (s_start && (sw_probe ? v_one : v_two))) && (!v_free[v_i] || (n_slot && s_start))) f_bad[1] = 1'b1;
        if (pw_v && pw_ready && w_first && wrb[wt].v) f_bad[1] = 1'b1;
        // 2: the writes leave in order: what waits is a row from `wh` to `wt`
        if (2'(wt - wh) != 2'(f_len)) f_bad[2] = 1'b1;
        for (int i = 0; i < 4; i++) if (wrb[i].v && ((wrb[i].tx && wrb[i].need) || (wrb[i].rel && !wrb[i].tx))) f_bad[2] = 1'b1;
        for (int i = 0; i < 4; i++) if (wrb[2'(wh + 2'(i))].v && wrb[2'(wh + 2'(i))].need)
            for (int j = 0; j < i; j++) if (!(wrb[2'(wh + 2'(j))].v && wrb[2'(wh + 2'(j))].need)) f_bad[2] = 1'b1;
        if (k_take && kind == 2'd0 && !wrb[wh].view && wrb[wh].a[35:6] == SPECIAL) for (int i = 0; i < 8; i++) if (vdb[i].v) f_bad[2] = 1'b1;
        if (w_mid && !pw_ready) f_bad[2] = 1'b1;                        // what has begun can end
        if (w_mid && !(wrb[wt].v && !wrb[wt].need && !wrb[wt].tx && !wrb[wt].rel)) f_bad[2] = 1'b1;
        if (!past || !rst_n) f_bad = '0;
    end
    (* keep *) logic cov;
    assign cov = past && k_take && kind == 2'd2 && credit == 5'd3;
`endif
endmodule
