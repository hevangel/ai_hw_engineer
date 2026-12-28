// The scheduler of the K6: 24 operations in six groups of four. Groups enter at
// the top, move down one row per clock and retire from the bottom row, so it is
// reservation station, rename buffer and reorder buffer in one (DS 2.5).
//
// After US 6,195,744 (the scheduler) and US 5,926,642 (the operations). Entry 0 is the youngest, 23 the
// oldest; row r holds the entries 4r to 4r+3. Each clock the oldest waiting
// operation of each kind is issued without a look at its operands. They are
// fetched in the next clock, stage 0. An operation of a register unit goes back
// from there to waiting ("bumping") if a source has not been issued yet.
module k6_sched
    import k6_pkg::*;
#(
    parameter bit TWO = 1'b0             // K6-2: a multimedia unit beside each register unit
) (
    input  logic             clk,
    input  logic             rst_n,
    // A group from the decoders or the ROM
    input  logic             in_v,
    input  op_t [3:0]        in_ops,     // 0 is the first in program order
    input  quad_t            in_quad,
    input  logic [31:0]      in_alt,     // where execution goes on if its branch was predicted wrongly
    input  logic             in_untaken, // its branch was predicted as not taken
    output logic             ready,
    // Register file
    output logic [8:0][4:0]  ra,
    input  logic [8:0][31:0] rd,
    output logic [3:0]       we,
    output logic [3:0][4:0]  wa,
    output logic [3:0][2:0]  wbm,
    output logic [3:0][31:0] wd,
    // MMX registers: upper halves; the registers themselves are those of the FPU
    input  logic [8:0][31:0] rdh,
    output logic [3:0][31:0] wdh,
    output logic             mm_touch,   // an MMX instruction is complete: TOS 0, all tags valid
    output logic             mm_busy,    // one is in the scheduler
    // Register units, execution stage 1
    output logic             x1_v, y1_v,
    output logic [37:0]      x1_op, y1_op,
    output logic [31:0]      x1_a, x1_b, y1_a, y1_b,
    output stat_t            x1_flags,
    input  logic [31:0]      x_res, y_res,
    input  stat_t            x_st, y_st,
    input  logic             x_no_stat,
    output logic [31:0]      x1_ah, x1_bh,    // upper halves of the operands, for the multimedia unit
    input  logic [63:0]      m_res,
    input  logic [63:0]      mul_res,         // of the multiplication that was in stage 1 a clock ago
    // Only with TWO
    output logic [31:0]      y1_ah, y1_bh,
    input  logic [63:0]      my_res,
    input  logic [63:0]      td_res,          // of the operation that was in the 3DNow! ALU
    output logic             x_hold, y_hold,  // the shared unit works for the other one: stay in stage 1
    // Load and store unit, execution stages 1 and 2. Stage 2 finishes with *_done.
    output logic             lu1_v, su1_v, lu2_v, su2_v,
    output logic [37:0]      lu1_op, su1_op,
    output logic [31:0]      lu1_base, lu1_index, lu1_disp, su1_base, su1_index, su1_disp,
    output logic             lu1_go, su1_go,      // stage 1 moves to stage 2
    input  logic [31:0]      su1_ea,              // effective address
    output logic             lu2_wait,            // an older store has no address yet
    output logic [2:0]       lu2_skip,            // so many of the last queued stores are younger
    output logic             su2_older,           // the store in stage 2 is older than the load there
    input  logic [1:0][3:0]  met,         // breakpoints that the load and the store in stage 1 meet
    input  logic             lu2_done, lu2_fault,
    input  logic [63:0]      lu2_data,            // aligned to bit 0; address of a fault
    input  logic [5:0]       lu2_code, su2_code,  // kind of a fault, and its page fault error code
    input  logic             lu2_park,            // it missed: stage 2 is free for the next load
    input  logic             lm_done,             // the parked load has its data
    input  logic [63:0]      lm_data,
    output logic             lu2_safe, su2_safe, lm_safe, // nothing older can fault, branch or write any more
    output logic             su2_ready,           // the store data is there
    output logic [63:0]      su2_data,
    input  logic             su2_done, su2_fault,
    input  logic [31:0]      su2_info,
    // Branches and exceptions
    input  logic             stop,       // an interrupt or trap waits
    output logic             restart,    // the decoders go on at restart_pc
    output logic [31:0]      restart_pc,
    output logic             kill,      // everything that is not committed is discarded
    // What a wrong branch discards at once, while the older operations go on
    output logic             kl2, klm, ks2,     // the load, the parked load, the store in stage 2
    output logic             sq_drop, sq_open,  // entries of the store queue: so many stores, and
    output logic [2:0]       sq_n,              // one of which only the first part is there
    output logic             br_done, br_wrong, // a branch is resolved, and was not as predicted
    output bpi_t             br_from,
    output logic             u_restart, u_on, // so is what the sequencer does; it goes on
    output logic [11:0]      u_addr,     // there, except after a fault: then at the fault handler
    output quad_t            u_from,     // the group with the fault or branch
    input  logic             quiet,      // no store is on its way
    // Commit
    output logic             commit,
    output logic [1:0]       commit_n,   // x86 instructions
    output logic [31:0]      commit_ipc,
    output logic             st_go,      // the oldest store of the queue commits,
    input  logic             st_adv,     // if this clock takes it, or its last part
    input  logic [14:0]      st_addr,    // bits 19:5 of its address
    input  logic             dec_smc,    // they match code in front of the scheduler
    input  logic [31:0]      dec_ipc,    // the next instruction there
    output logic             exc_v,
    output logic [31:0]      exc_pc, exc_info,
    output logic [5:0]       exc_code,
    output logic             last,       // the last group of a microcoded instruction retires
    output logic [1:0]       hset,       // LDDHA, LDAHA retires
    output logic [11:0]      hset_a,
    output stat_t            flags,      // committed
    output logic [3:0]       commit_met, // breakpoints that the committed accesses met
    output logic             none_left,  // no group is here
    // Floating-point unit: operations in order, complete at once
    output logic             fp_v,
    output logic [37:0]      fp_what,
    output logic [63:0]      fp_data,
    output logic [31:0]      fp_ip,
    output logic [10:0]      fp_fop,
    output logic [2:0]       fp_n,       // so many retire
    output logic             fp_wait,    // some have not been given to it
    input  logic             fp_ready, fp_busy,
    input  logic             sd_v, sd_none,       // data for a store
    input  logic [63:0]      sd,
    output logic             sd_pop,
    // Of the instruction whose special register is written in the next clock
    output logic [31:0]      sr_ipc,
    output logic             sr_a32, sr_d32
);
    localparam int N = 24;
    ent_t [N-1:0] e;
    quad_t [5:0] q;
    typedef logic [N-1:0] vec_t;

    // The stages of the entries, one-hot for each unit
    vec_t l0, l1, l2, pk, s0, s1, s2, x0, x1, x2, y0, y1, y2;
    vec_t mul;                           // multimedia operations of two clocks
    always_comb
        for (int i = 0; i < N; i++) begin
            logic lu, su, rg;
            lu = e[i].typ == K_LU;
            su = e[i].typ[2:1] == 2'b10;
            rg = e[i].typ[2:1] == 2'b11;
            l0[i] = lu && e[i].state == S_0;
            l1[i] = lu && e[i].state == S_1;
            l2[i] = lu && e[i].state == S_2 && !e[i].pk;
            pk[i] = e[i].pk;
            s0[i] = su && e[i].state == S_0;
            s1[i] = su && e[i].state == S_1;
            s2[i] = su && e[i].state == S_2;
            x0[i] = rg && e[i].state == S_0 && e[i].x;
            y0[i] = rg && e[i].state == S_0 && !e[i].x;
            x1[i] = rg && e[i].state == S_1 && e[i].x;
            x2[i] = rg && e[i].state == S_2 && e[i].x;      // only a multimedia operation of two clocks gets there
            y2[i] = rg && e[i].state == S_2 && !e[i].x;
            mul[i] = mm_unit(e[i].op)[1];
            y1[i] = rg && e[i].state == S_1 && !e[i].x;
        end

    // ---- Issue: the oldest waiting operation of each kind ----
    vec_t il, is, ix, iy;
    always_comb begin
        logic [3:0] found;               // load, store, X, Y
        il = '0; is = '0; ix = '0; iy = '0;
        found = 4'd0;
        for (int i = N - 1; i >= 0; i--) if (e[i].state == S_WAIT) begin
            if (e[i].typ == K_LU && !found[0]) begin
                il[i] = 1'b1;
                found[0] = 1'b1;
            end
            if (e[i].typ[2:1] == 2'b10 && !found[1]) begin
                is[i] = 1'b1;
                found[1] = 1'b1;
            end
            // Unit Y gets the next that it can run after the one for unit X
            if (e[i].typ == K_XY && found[2] && !found[3]) begin
                iy[i] = 1'b1;
                found[3] = 1'b1;
            end
            if (e[i].typ[2:1] == 2'b11 && !found[2]) begin
                ix[i] = 1'b1;
                found[2] = 1'b1;
            end
        end
    end

    // ---- Results that exist in this clock, or will in the next ----
    // One block for each signal: some depend on whether a store moves on, which depends on others
    logic lgo0, lgo1, lgo2, sgo0, sgo1, sgo2, xgo, ygo, xbump, ybump;
    vec_t have, near, written;
    logic [N-1:0][31:0] val;
    logic [N-1:0][4:0]  dst;
    logic [N-1:0][2:0]  dbm;
    logic [31:0] x_put, y_put, l_put, m_put;

    function automatic logic [31:0] put(logic [31:0] r, logic [1:0] size, logic [4:0] d);
        return size == B1 && d[2] ? {16'd0, r[7:0], 8'd0} : r;
    endfunction
    logic [37:0] lu2_op, su2_op, lm_op;
    logic        su2_lea;                // no memory access
    logic        su2_fp;                 // the FPU has the data
    assign su2_lea = su2_op[35:32] == M_LEA;
    assign su2_fp  = su2_op[35:32] == M_STF;
    assign x_put = is_meu(x1_op) ? m_res[31:0] : put(x_res, x1_op[23:22], x1_op[21:17]);
    assign y_put = TWO && is_meu(y1_op) ? my_res[31:0] : put(y_res, y1_op[23:22], y1_op[21:17]);
    assign l_put = put(lu2_data[31:0], lu2_op[23:22], lu2_op[21:17]);
    assign m_put = put(lm_data[31:0], lm_op[23:22], lm_op[21:17]);

    // What an operation of two clocks gives
    function automatic logic [63:0] res2(logic [37:0] op);
        return TWO && mm_unit(op) == MM_3D ? td_res : mul_res;
    endfunction

    // Two operations that begin in the same clock and need the same shared unit: the younger one stays in
    // stage 1. Never more than a clock: one that has waited goes first (3DN). ASSUMPTION A205 of the K6-2
    logic x_held, y_held, clash;
    assign clash  = TWO && x1_v && y1_v && mm_unit(x1_op) == mm_unit(y1_op) && mm_unit(x1_op) != MM_ALU;
    assign x_hold = clash && !x_held && (y_held || y1 > x1);
    assign y_hold = clash && !x_hold;
    always_ff @(posedge clk) {x_held, y_held} <= {x_hold, y_hold};

    always_comb
        for (int i = 0; i < N; i++) begin
            dst[i] = e[i].dst;
            dbm[i] = e[i].dbm;
        end
    always_comb
        for (int i = 0; i < N; i++)
            val[i]  = x2[i] || y2[i] ? 32'(res2(e[i].op)) : x1[i] ? x_put : y1[i] ? y_put : l2[i] ? l_put : pk[i] ? m_put : s1[i] ? su1_ea : e[i].val;
    always_comb
        for (int i = 0; i < N; i++)
            have[i] = e[i].state == S_DONE || (x1[i] && !mul[i] && !x_hold) || x2[i] ||
                (y1[i] && !(TWO && mul[i]) && !y_hold) || y2[i] || (l2[i] && lu2_done) ||
                (pk[i] && lm_done) || s1[i] || s2[i];
    always_comb
        for (int i = 0; i < N; i++)
            // Table B.43: issued, and a load is past stage 0. The same for an address
            // that must wait there itself: OPT table 4, last row, clock 8.
            near[i] = e[i].state != S_WAIT && !l0[i] && !(s0[i] && !sgo0);

    // Upper halves: of the multimedia unit and of loads. A load of MMX data of four bytes clears them
    logic [N-1:0][31:0] valh;
    logic [31:0] l_hi, m_hi;
    assign l_hi = lu2_op[35:32] == M_LDM && lu2_op[23:22] == F4 ? 32'd0 : lu2_data[63:32];
    assign m_hi = lm_op[35:32] == M_LDM && lm_op[23:22] == F4 ? 32'd0 : lm_data[63:32];
    always_comb
        for (int i = 0; i < N; i++)
            valh[i] = x2[i] || y2[i] ? 32'(res2(e[i].op) >> 32) : x1[i] ? m_res[63:32] : TWO && y1[i] ? my_res[63:32] : l2[i] ? l_hi : pk[i] ? m_hi : e[i].hi;

    // ---- Operands ----
    // 0, 1: load; 2, 3: store address; 4: store data; 5, 6: unit X; 7, 8: unit Y
    vec_t [8:0]        reader;
    logic [8:0]        rdy, stay;
    logic [8:0][31:0]  opv;
    logic [31:0]       oph4, oph5, oph6;    // upper halves of the store data and of unit X
    logic [31:0]       oph7, oph8;          // and of unit Y
    logic [8:0][2:0]   rbm;
    logic [8:0]        imm;
    logic [8:0][31:0]  imv;
    assign reader = {y0, y0, x0, x0, s2, s0, s0, l0, l0};
    always_comb begin
        for (int p = 0; p < 9; p++) begin
            ra[p]  = 5'd0;
            rbm[p] = 3'd0;
            imv[p] = 32'd0;
            imm[p] = 1'b0;
            for (int i = 0; i < N; i++) if (reader[p][i]) begin
                ra[p]  |= p == 4 ? e[i].srcst : p inside {0, 2, 5, 7} ? e[i].src1 : e[i].src2;
                rbm[p] |= p == 4 ? e[i].bmst  : p inside {0, 2, 5, 7} ? e[i].bm1  : e[i].bm2;
                imv[p] |= e[i].val;
                imm[p] |= p inside {6, 8} && e[i].op[8];
            end
        end
    end
    for (genvar p = 0; p < 9; p++) begin : bus
        logic [31:0] data;
        k6_operand u (.older(~(reader[p] | (reader[p] - 24'd1))), .src(ra[p]), .bm(rbm[p]), .dst, .dbm,
            .have, .near, .val, .regval(rd[p]), .ready(rdy[p]), .stay(stay[p]), .data);
        assign opv[p] = imm[p] ? imv[p] : data;
    end
    // The same choice for the upper half
    k6_operand h4 (.older(~(reader[4] | (reader[4] - 24'd1))), .src(ra[4]), .bm(rbm[4]), .dst, .dbm,
        .have, .near, .val(valh), .regval(rdh[4]), .ready(), .stay(), .data(oph4));
    k6_operand h5 (.older(~(reader[5] | (reader[5] - 24'd1))), .src(ra[5]), .bm(rbm[5]), .dst, .dbm,
        .have, .near, .val(valh), .regval(rdh[5]), .ready(), .stay(), .data(oph5));
    k6_operand h6 (.older(~(reader[6] | (reader[6] - 24'd1))), .src(ra[6]), .bm(rbm[6]), .dst, .dbm,
        .have, .near, .val(valh), .regval(rdh[6]), .ready(), .stay(), .data(oph6));

    if (TWO) begin : pipe_y
        k6_operand h7 (.older(~(reader[7] | (reader[7] - 24'd1))), .src(ra[7]), .bm(rbm[7]), .dst, .dbm,
            .have, .near, .val(valh), .regval(rdh[7]), .ready(), .stay(), .data(oph7));
        k6_operand h8 (.older(~(reader[8] | (reader[8] - 24'd1))), .src(ra[8]), .bm(rbm[8]), .dst, .dbm,
            .have, .near, .val(valh), .regval(rdh[8]), .ready(), .stay(), .data(oph8));
    end else begin : pipe_y
        assign {oph7, oph8} = '0;
    end

    // ---- Status flags ----
    // For each entry the flags of the older ones, by group: ready and value
    stat_t [N-1:0]     sv;
    logic [N-1:0][3:0] srdy;
    always_comb begin
        logic [3:0] ok;
        stat_t      s;
        ok = 4'b1111;
        s  = flags;
        for (int i = N - 1; i >= 0; i--) begin
            srdy[i] = ok;
            sv[i]   = s;
            for (int g = 0; g < 4; g++) if (e[i].smod[g]) begin
                ok[g] = e[i].state == S_DONE;
                s     = (s & ~stat_mask(4'b0001 << g)) | (e[i].sval & stat_mask(4'b0001 << g));
            end
        end
    end

    // Operations that read flags get them in row 3 and stage 0. If they must wait
    // there for a register their group moves on, and row 3 is held for them; those that cannot be undone
    // from row 4, when everything older is finished and there was no fault
    logic [5:0] go;                      // the row moves down, or is empty
    logic       cc_held;                 // such an operation has left row 3 without execution
    logic       x_stat, x_low, hold3, hold4, x_cc, x_na, mispred;
    stat_t      x_sv;
    always_comb begin
        logic [3:0] need;
        logic [3:0] clean;               // everything older than an entry of row 4
        logic       c;
        c = !mispred && (!q[5].v || commit);
        for (int i = 19; i >= 16; i--) begin
            clean[i - 16] = c;
            if (e[i].state != S_DONE || e[i].fault || e[i].wrong) c = 1'b0;
        end
        need   = 4'd0;
        x_stat = 1'b1;
        x_cc   = 1'b0;
        x_na   = 1'b0;
        x_low  = 1'b0;
        x_sv   = '0;
        for (int i = 0; i < N; i++) if (x0[i]) begin
            x_cc = is_ccdep(e[i]);
            x_na = is_nonab(e[i]);
            need = e[i].op[35:34] == 2'b10 ? (e[i].op[31] ? cc_groups({e[i].op[29:26], e[i].op[30]}) : 4'b0111) :
                e[i].op[35:34] == 2'b11 ? 4'b0011 : 4'b0001;
            if (x_cc) begin
                x_low  = i / 4 > 3;
                x_stat = x_low || (i / 4 == 3 && !cc_held && (need & ~srdy[i]) == 4'd0);
                x_sv   = sv[i];
            end
            // Status and control word of the FPU: when it has computed everything older
            if (is_fpsr(e[i].op)) begin
                x_stat = !fp_busy;
                for (int j = i + 1; j < N; j++) if (e[j].fw) x_stat = 1'b0;
            end
            if (x_na) x_stat = i / 4 == 4 && clean[2'(i)] && (quiet || e[i].op[35:30] != {R_WRSR[5:1], 1'b1} || e[i].op[29:28] != 2'b10);
        end
    end
    // An older operation of the group had a fault. Such an operation holds no row,
    // because what it waits for may never come.
    vec_t dead;
    always_comb
        for (int i = 0; i < N; i++) begin
            dead[i] = 1'b0;
            for (int j = i + 1; j < N; j++) if (j / 4 == i / 4 && e[j].fault) dead[i] = 1'b1;
        end
    vec_t leave;                         // the flag reader of row 3 that does not start now
    vec_t held;                          // the one in row 4 that waits
    always_comb begin
        hold3 = cc_held;
        leave = '0;
        held  = '0;
        for (int i = 16; i < 20; i++) held[i] = is_ccdep(e[i]) && e[i].state inside {S_WAIT, S_0};
        hold4 = 1'b0;
        for (int i = 0; i < 4; i++) begin
            if (!dead[12 + i] && is_ccdep(e[12 + i]) && e[12 + i].state inside {S_WAIT, S_0}) begin
                if (!(x_cc && x_stat && !x_low)) hold3 = 1'b1;
                leave[12 + i] = !xgo;
            end
            if (!dead[16 + i] && is_nonab(e[16 + i]) && e[16 + i].state inside {S_WAIT, S_0}) hold4 = !(x_na && xgo);
        end
    end

    // ---- Movement in the pipes ----
    logic x_older;                       // the operation for unit X is older than the one there
    logic [2:0] x_time, y_time;          // clocks until an operation has waited too long in stage 0
    always_comb begin
        lgo2  = lu2_v && (lu2_done || lu2_park);
        lgo1  = lu1_v && (!lu2_v || lgo2);
        lgo0  = l0 != '0 && rdy[0] && rdy[1] && (!lu1_v || lgo1);
        sgo2  = su2_v && su2_ready && (su2_done || su2_lea);
        sgo1  = su1_v && (!su2_v || sgo2);
        sgo0  = s0 != '0 && rdy[2] && rdy[3] && (!su1_v || sgo1);
        xgo   = x0 != '0 && rdy[5] && rdy[6] && x_stat && !x_hold;
        ygo   = y0 != '0 && rdy[7] && rdy[8] && !y_hold;
    end
    assign lu1_go    = lgo1;
    assign su1_go    = sgo1;
    assign su2_ready = su2_fp ? sd_v : rdy[4];
    assign sd_pop    = sgo2 && su2_fp;
    logic x_only0, x_only_i;
    always_comb begin
        x_only0  = 1'b0;
        x_only_i = 1'b0;
        for (int i = 0; i < N; i++) begin
            if (x0[i] && e[i].typ == K_X) x_only0 = 1'b1;
            if (ix[i] && e[i].typ == K_X) x_only_i = 1'b1;
        end
        x_older = ix > x0;
        // Two operations that need unit X do not change places.
        // ASSUMPTION: they do if the waiting one is older; Table B.43 has no such
        // term, but without it both can wait for each other.
        xbump = x0 != '0 && !xgo && !(x_only0 && x_only_i && !x_older) &&
            (!(stay[5] && stay[6]) || x_time == 3'd0);
        ybump = y0 != '0 && !ygo && (!(stay[7] && stay[8]) || y_time == 3'd0);
    end
    // ---- Branches ----
    // The oldest unresolved one is resolved as soon as its flags are there, in any row, also with the flags that
    // the units compute in this clock. A wrong one discards everything younger at once; the older ones go on
    // and the decoders start again (C23). If an x87 operation would have to be taken back, it waits for row 4
    // instead, and what is younger is discarded when its group retires (SCH tables B.50, B.61).
    vec_t br, ky, x87;                   // the branch; what is younger than it; waiting for or given to the FPU
    logic br_ok, br_true, br_lim, br_emc, resolve, early_ok, cut;
    logic [2:0] br_row;
    logic [31:0] br_alt;
    always_comb begin
        logic [4:0] cc;
        logic [3:0] ok;
        stat_t      s;
        vec_t       older;
        br      = '0;
        br_row  = 3'd0;
        cc      = 5'd0;
        br_alt  = 32'd0;
        br_lim  = 1'b0;
        for (int i = 0; i < 20; i++) if (!dead[i] && is_branch(e[i]) && e[i].state == S_WAIT) begin
            br      = vec_t'(1) << i;    // the last one is the oldest
            br_row  = 3'(i / 4);
            cc      = e[i].op[30:26];
            br_alt  = e[i].val;
            br_lim  = e[i].op[25];       // it goes behind the code limit
        end
        older = ~(br | (br - 24'd1));
        ok = 4'b1111;
        s  = flags;
        for (int i = N - 1; i >= 0; i--)
            if (older[i] && !(x1[i] && x_no_stat))
                for (int g = 0; g < 4; g++) if (e[i].smod[g]) begin
                    ok[g] = e[i].state == S_DONE || x1[i] || y1[i];
                    s     = (s & ~stat_mask(4'b0001 << g)) |
                        ((x1[i] ? x_st : y1[i] ? y_st : e[i].sval) & stat_mask(4'b0001 << g));
                end
        br_true = cc_true(cc, s, stop);
        ky = br == '0 ? '0 : br - 24'd1;
        for (int i = 0; i < N; i++) x87[i] = e[i].fw || e[i].fg;
        br_emc   = q[br_row].emc;
        early_ok = !br_lim && (ky & x87) == '0;
        br_ok    = br != '0 && (cc_groups(cc) & ~ok) == 4'd0 && (br_row == 3'd4 || (!br_lim && (br_true || early_ok)));
        resolve  = br_ok && !mispred;
    end

    // ---- Commit of row 5 ----
    // Registers are written as soon as an operation and all older ones are
    // finished (Table B.53). Its byte marks are cleared, so an operation that
    // needs bytes of two writers finds them in the register file. Status flags
    // and stores follow when the whole group is finished. Row 4 writes registers
    // in clocks in which row 5 has nothing left to write: a branch waiting in row 4
    // may need a result that needs such bytes.
    logic       smc, smc_now, smc_trap, smc_hit;
    logic [7:0] st_sel;                  // the oldest store that has not committed: rows 4 and 5, by program order
    logic [3:0] take, bad;               // by program order
    logic [3:0] early;                   // this one and all before it are finished
    logic       done5, exc, wrip, stopped, ends;
    logic [1:0] hset_try;
    always_comb begin
        logic [1:0] at;
        done5     = q[5].v;
        stopped   = 1'b0;
        exc       = 1'b0;
        wrip      = 1'b0;
        at        = 2'd0;
        exc_info  = 32'd0;
        exc_code  = 6'd0;
        hset_try  = 2'b00;
        hset_a    = 12'd0;
        take      = 4'd0;
        bad       = 4'd0;
        early     = 4'd0;
        for (int k = 0; k < 4; k++) begin
            ent_t t;
            t = e[23 - k];
            bad[k] = t.fault || t.wrong;
            if (!stopped) begin
                if (t.state != S_DONE) done5 = 1'b0;
                take[k] = !bad[k];
                if (bad[k]) begin
                    stopped  = 1'b1;
                    exc      = t.fault;
                    at       = 2'(k);
                    exc_info = t.val;
                    exc_code = t.sval[5:0];
                end
                if (is_wrip(t)) wrip = 1'b1;
                early[k] = q[5].v && done5 && !bad[k];
                if (is_handler(t) && !bad[k]) begin
                    hset_try[t.op[32]] = 1'b1;
                    hset_a = t.val[11:0];
                end
            end
        end
        // A faulting instruction leaves no trace, the one before it does
        if (exc) begin
            wrip = 1'b0;
            for (int k = 0; k < 4; k++)
                if (q[5].emc || !q[5].second[at] || q[5].second[k]) take[k] = 1'b0;
        end
        exc_pc     = q[5].ipc + (q[5].second[at] ? 32'(q[5].ilen0) : 32'd0);
        commit_ipc = q[5].ipc;
        ends       = !q[5].emc || q[5].last;      // no branch is in the last group of an instruction
        commit_n   = exc ? {1'b0, q[5].second[at]} : q[5].count;
    end

    always_comb begin
        // A group leaves when its stores have committed (Table B.56)
        commit = done5;
        for (int k = 0; k < 4; k++)
            if (take[k] && e[23 - k].unc && !(st_sel[4 + k] && st_go && st_adv)) commit = 1'b0;
        smc_now    = smc_trap || (st_go && smc_hit && st_sel[7:4] != 4'd0);
        smc        = smc_now && ends;     // ASSUMPTION: an instruction in the ROM goes on to its end
        kill       = commit && (stopped || wrip || smc);
        exc_v      = commit && exc;
        last       = commit && q[5].emc && ends;
        hset       = commit && !exc ? hset_try : 2'b00;
    end

    stat_t flags_next;
    logic  from4;                        // registers are written from row 4
    // ASSUMPTION: a register is not written while a later memory access of the
    // same instruction, or its jump beyond the code limit, can still fault. Table B.53 does not say this, but POP
    // changes ESP in its first operation. Microcode has to put such changes last.
    logic [1:0][3:0] safe;               // rows 4 and 5, by program order
    always_comb begin
        safe = '1;
        for (int r = 0; r < 2; r++)
            for (int k = 0; k < 4; k++)
                for (int j = k + 1; j < 4; j++) begin
                    ent_t t;
                    t = e[4 * r + 19 - j];
                    if (!q[4 + r].emc && q[4 + r].second[k] == q[4 + r].second[j] &&
                            (t.typ == K_LU || t.typ == K_ST || (is_branch(t) && t.op[25])) && (t.state != S_DONE || t.fault))
                        safe[r][k] = 1'b0;
                end
    end
    always_comb begin
        flags_next = flags;
        commit_met = 4'd0;
        written    = '0;
        from4      = !q[5].v || (commit && !kill);
        for (int i = 20; i < 24; i++) if (e[i].dbm != 3'd0) from4 = 1'b0;
        for (int k = 0; k < 4; k++) begin
            ent_t t;
            t = e[23 - k];
            we[k]  = early[k] && (commit ? take[k] : (safe[1] | ~(4'b1111 >> (3 - k))) == 4'b1111);
            if (from4) begin
                we[k]  = q[4].v && (safe[0] | ~(4'b1111 >> (3 - k))) == 4'b1111;
                for (int j = 0; j <= k; j++)
                    if (e[19 - j].state != S_DONE || e[19 - j].fault || e[19 - j].wrong) we[k] = 1'b0;
                written[19 - k] = we[k];
            end else written[23 - k] = we[k];
            wa[k]  = from4 ? e[19 - k].dst : t.dst;
            wbm[k] = from4 ? e[19 - k].dbm : t.dbm;
            wd[k]  = from4 ? e[19 - k].val : t.val;
            wdh[k] = from4 ? e[19 - k].hi : t.hi;
            if (commit && take[k]) begin
                flags_next = (flags_next & ~stat_mask(t.smod)) | (t.sval & stat_mask(t.smod));
                commit_met |= t.met;
            end
        end
    end

    always_comb begin
        mm_touch = 1'b0;
        for (int k = 0; k < 4; k++)
            if ((commit && take[k] && e[23 - k].mm) || (we[k] && (from4 ? e[19 - k].mm : e[23 - k].mm))) mm_touch = 1'b1;
        mm_busy = 1'b0;
        for (int i = 0; i < N; i++) if (e[i].mm) mm_busy = 1'b1;
    end

    // ---- Commit of stores (Table B.55) and self-modifying code (Table B.52) ----
    always_comb begin
        logic ok;
        st_sel = 8'd0;
        for (int k = 3; k >= 0; k--) if (q[4].v && e[19 - k].unc) st_sel = 8'd1 << k;
        for (int k = 3; k >= 0; k--) if (q[5].v && e[23 - k].unc) st_sel = 8'd16 << k;
        smc_hit = dec_smc;
        for (int r = 0; r < 5; r++)
            if (q[r].v && (q[r].sa1 == st_addr || q[r].sa2 == st_addr)) smc_hit = 1'b1;
        st_go = 1'b0;
        for (int k = 0; k < 4; k++) if (st_sel[4 + k] && early[k] && safe[1][k]) st_go = 1'b1;
        // From row 4 only if row 5 leaves nothing behind, and the code was not changed
        ok = (!q[5].v || (done5 && !stopped && !wrip)) && !smc_hit;
        for (int k = 0; k < 4; k++) begin
            if (e[19 - k].state != S_DONE || e[19 - k].fault || e[19 - k].wrong) ok = 1'b0;
            if (st_sel[k] && ok && safe[0][k] && !smc_trap) st_go = 1'b1;
        end
    end

    // ---- Accesses that nothing older can call back ----
    // ASSUMPTION: only these may go to the bus.
    always_comb begin
        logic ok, own;
        own = !q[5].v || q[5].emc;       // still the instruction whose store changed code
        {lu2_safe, su2_safe, lm_safe} = '0;
        ok = 1'b1;
        for (int i = N - 1; i >= 0; i--) begin
            if (i % 4 == 3 && i < 20 && ((q[i / 4 + 1].v && q[i / 4 + 1].last) || !q[i / 4].emc)) own = 1'b0;
            if (i < 20 && smc_trap && !own) ok = 1'b0;
            if (l2[i] && ok) lu2_safe = 1'b1;
            if (s2[i] && ok) su2_safe = 1'b1;
            if (pk[i] && ok) lm_safe = 1'b1;
            if (e[i].state != S_DONE || e[i].fault || e[i].wrong || e[i].unc || is_wrip(e[i])) ok = 1'b0;
        end
    end

    // ---- Restart of the decoders ----
    logic [31:0] smc_pc;
    always_comb begin
        smc_pc = dec_ipc;
        if (!stopped) for (int r = 0; r < 5; r++) if (q[r].v) smc_pc = q[r].ipc;
    end
    logic [31:0] wrip_pc;
    logic        passed, wrong;
    always_comb begin
        wrip_pc = 32'd0;
        for (int i = 20; i < 24; i++) if (is_wrip(e[i])) wrip_pc = e[i].val;
        // A wrong branch in the ROM: the decoders have gone on only if the instruction
        // had been thought to be at its end
        passed = 1'b0;
        for (int r = 0; r < 5; r++) if (q[r].v && q[r].last) passed = 1'b1;
        wrong      = resolve && !br_true && !br_lim;
        cut      = wrong && early_ok && !kill;
        restart    = (wrong && (!br_emc || passed)) || (kill && (exc || wrip || smc));
        restart_pc = kill && (exc || wrip || smc) ? (exc ? exc_pc : wrip ? wrip_pc : smc_pc) : br_emc ? q[br_row].env.npc : br_alt;
        u_restart  = wrong || (kill && (exc || wrip || smc));
        u_on       = kill && (exc || wrip || smc) ? exc : br_emc;
        u_addr     = br_alt[11:0];
        u_from     = kill && exc ? q[5] : q[br_row];
        br_done    = resolve;
        br_wrong   = wrong;
        br_from    = q[br_row].bp;
    end

    // ---- What a wrong branch discards in the load and store path ----
    always_comb begin
        kl2     = cut && (l2 & ky) != '0;
        klm     = cut && (pk & ky) != '0;
        ks2     = cut && (s2 & ky) != '0;
        sq_drop = cut;
        sq_open = (s2 & ~ky) == '0;      // no older store is between its two parts
        sq_n    = 3'd0;
        for (int i = 0; i < N; i++)
            if (ky[i] && e[i].typ == K_ST && e[i].state == S_DONE && !e[i].fault && e[i].unc) sq_n++;
    end

    // ---- Floating-point unit ----
    // The oldest operation that it has not got, if it has its operand: that of the load in front of
    // it. Microcode that reads or writes the unit's registers lets no younger one pass. An operation
    // behind a fault or a wrong branch may go, too: the unit takes it back when it is cancelled
    vec_t fp_sel;
    always_comb begin
        logic open;
        fp_sel  = '0;
        fp_v    = 1'b0;
        fp_what   = '0;
        fp_data = '0;
        fp_ip   = '0;
        fp_fop  = '0;
        fp_wait = 1'b0;
        open    = 1'b1;
        for (int i = N - 1; i >= 0; i--) begin
            if (e[i].fw) fp_wait = 1'b1;
            if (open && e[i].fw) begin
                open      = 1'b0;
                fp_sel[i] = 1'b1;
                fp_v      = fp_ready;
                fp_what     = e[i].op;
                fp_ip     = q[i / 4].ipc;                  // never the second one of a group
                fp_fop    = q[i / 4].emc ? q[i / 4].env.fop : e[i].typ == K_FP ? e[i].op[31:21] :
                    {e[i].op[22], 2'b01, e[i].op[11:4]};
                if (e[i].typ == K_FP && e[i].op[20]) begin
                    if (i % 4 == 3 || !have[(i + 1) % N]) fp_v = 1'b0;
                    fp_data = {l2[(i + 1) % N] ? lu2_data[63:32] : pk[(i + 1) % N] ? lm_data[63:32] : e[(i + 1) % N].hi, val[(i + 1) % N]};
                end
            end
            if (is_fpstate(e[i].op) && e[i].state != S_DONE) open = 1'b0;
        end
        fp_n = 3'd0;
        for (int k = 0; k < 4; k++) if (commit && take[k] && e[23 - k].fg) fp_n++;
    end

    // ---- Memory order ----
    always_comb begin
        logic seen;                      // from the youngest on, the load has been passed
        lu2_wait  = 1'b0;
        lu2_skip  = 3'd0;
        su2_older = 1'b0;
        seen      = 1'b0;
        for (int i = 0; i < N; i++) begin
            if (e[i].typ == K_ST) begin
                if (seen && e[i].state inside {S_WAIT, S_0, S_1}) lu2_wait = 1'b1;
                if (seen && s2[i]) su2_older = 1'b1;
                if (!seen && e[i].state == S_DONE && !e[i].fault && e[i].unc && lu2_v) lu2_skip++;
            end
            if (l2[i]) seen = 1'b1;
        end
    end

    // ---- Rows ----
    always_comb begin
        go[5] = !q[5].v || commit;
        go[4] = !q[4].v || (go[5] && !hold4 && !(br != '0 && br_row == 3'd4 && !br_ok && !mispred));
        go[3] = !q[3].v || (go[4] && !hold3);
        go[2] = !q[2].v || go[3];
        go[1] = !q[1].v || go[2];
        go[0] = !q[0].v || go[1];
    end
    // After a wrong prediction the new path waits for the abort
    // ASSUMPTION: nothing enters behind a write of a special register until it is done
    logic changing;
    always_comb begin
        changing = 1'b0;
        for (int i = 0; i < N; i++) if (is_nonab(e[i]) && e[i].state != S_DONE) changing = 1'b1;
    end
    assign ready = kill ? !exc && !wrip && !smc : go[0] && !mispred && !changing;

    ent_t [N-1:0] n;                     // the entries after this clock, in place
    always_comb begin
        n = e;
        for (int i = 0; i < N; i++) begin
            if (il[i] && (l0 == '0 || lgo0)) n[i].state = S_0;
            if (is[i] && (s0 == '0 || sgo0)) n[i].state = S_0;
            if (ix[i] && (x0 == '0 || xgo || xbump)) begin
                n[i].state = S_0;
                n[i].x     = 1'b1;
            end
            if (iy[i] && (y0 == '0 || ygo || ybump)) begin
                n[i].state = S_0;
                n[i].x     = 1'b0;
            end
            if (x0[i]) n[i].state = xgo ? S_1 : xbump ? S_WAIT : S_0;
            if (y0[i]) n[i].state = ygo ? S_1 : ybump ? S_WAIT : S_0;
            if ((l0[i] && lgo0) || (s0[i] && sgo0)) n[i].state = S_1;
            if (l1[i] && lgo1) begin
                n[i].state = S_2;
                n[i].met   = met[0];
            end
            if (s1[i]) begin
                if (e[i].dbm != 3'd0) n[i].val = su1_ea;
                if (sgo1) n[i].state = S_2;
                n[i].met = met[1];
            end
            if (l2[i] && lgo2) begin
                if (lu2_done) n[i].state = S_DONE;
                else n[i].pk = 1'b1;
                n[i].val   = lu2_fault ? lu2_data[31:0] : l_put;
                n[i].hi    = l_hi;
                n[i].fault = lu2_done && lu2_fault;
                n[i].sval[5:0] = lu2_code;
            end
            if (pk[i] && lm_done) begin
                n[i].state = S_DONE;
                n[i].pk    = 1'b0;
                n[i].val   = m_put;
                n[i].hi    = m_hi;
            end
            if (s2[i] && sgo2) begin
                n[i].state = S_DONE;
                n[i].fault = su2_fault && !su2_lea;
                if (su2_fault && !su2_lea) n[i].val = su2_info;
                if (su2_fp && sd_none) n[i].unc = 1'b0;
                n[i].sval[5:0] = su2_code;
            end
            if (x2[i] || y2[i]) begin
                n[i].state = S_DONE;
                {n[i].hi, n[i].val} = res2(e[i].op);
            end
            if (x1[i] && x_hold) n[i].state = S_1;
            else if (x1[i] && mul[i]) n[i].state = S_2;
            else if (x1[i]) begin
                n[i].state = S_DONE;
                n[i].val   = x_put;
                n[i].hi    = m_res[63:32];
                n[i].sval  = x_st;
                if (x_no_stat) n[i].smod = 4'd0;
            end
            if (y1[i] && y_hold) n[i].state = S_1;
            else if (TWO && y1[i] && mul[i]) n[i].state = S_2;
            else if (y1[i]) begin
                n[i].state = S_DONE;
                n[i].val   = y_put;
                if (TWO) n[i].hi = my_res[63:32];
                n[i].sval  = y_st;
            end
            if (written[i]) n[i].dbm = 3'd0;
            if (fp_sel[i] && fp_v) begin
                {n[i].fw, n[i].fg} = 2'b01;
                if (e[i].typ == K_FP) n[i].state = S_DONE;
            end
            if (i >= 16 && st_sel[3'(23 - i) ^ 3'd4] && st_go && st_adv) n[i].unc = 1'b0;
            if (br[i] && resolve) begin
                n[i].state = S_DONE;
                n[i].wrong = !br_true && !br_lim && !early_ok;   // else it is dealt with now
                n[i].fault = !br_true && br_lim;
                n[i].sval  = {2'b00, F_LIM, 3'd0};
            end
        end
    end

    ent_t [3:0] fresh, none;
    always_comb
        for (int k = 0; k < 4; k++) begin
            fresh[3 - k] = new_entry(in_ops[k], 1'b1, in_alt, in_untaken, TWO);
            none[k]      = new_entry('0, 1'b0, 32'd0, 1'b0);
        end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            q     <= '0;
            e     <= {6{none}};
            flags <= '0;
            mispred <= 1'b0;
            smc_trap <= 1'b0;
            cc_held <= 1'b0;
            {x_time, y_time} <= '1;
        end else begin
            for (int r = 0; r < 6; r++) begin
                if (kill) begin
                    q[r].v <= 1'b0;
                    e[4*r +: 4] <= none;
                end else if (go[r]) begin
                    if (r != 0) begin
                        q[r] <= q[r - 1];
                        q[r].v <= q[r - 1].v && go[r - 1];
                        e[4*r +: 4] <= go[r - 1] ? n[4*(r - 1) +: 4] : none;
                    end else begin
                        q[0].v <= 1'b0;
                        e[3:0] <= none;
                    end
                end else e[4*r +: 4] <= n[4*r +: 4];
            end
            // What is younger than a wrong branch goes, also while it moves down
            if (cut)
                for (int r = 0; r < 6; r++) begin
                    logic [2:0] from;            // the row whose contents it gets
                    from = 3'(r != 0 && go[r] ? r - 1 : r);
                    if (from < br_row) begin
                        q[r].v <= 1'b0;
                        e[4*r +: 4] <= none;
                    end else if (from == br_row)
                        for (int k = 0; k < 4; k++)
                            if (ky[4 * br_row + k]) e[4*r + k] <= none[k];
                end
            if (ready && in_v) begin
                q[0]   <= in_quad;
                q[0].v <= 1'b1;
                e[3:0] <= fresh;
            end
            if (commit) flags <= flags_next;
            mispred <= !kill && (mispred || (wrong && !early_ok));
            smc_trap <= smc_now && !(kill && (exc || wrip || smc));
            // (a wrong branch of its own row may discard the reader, if something follows it there)
            cc_held <= !kill && (cc_held ? !(x_cc && x_low && xgo) && !(cut && (held & ky) != '0) :
                (leave & ~(cut ? ky : '0)) != '0 && q[3].v && go[3]);
            // ASSUMPTION: the start value; the patent says "a start value" of 3 bits
            x_time <= x0 == '0 || xgo || xbump ? 3'd7 : x_time - 3'(x_time != 3'd0);
            y_time <= y0 == '0 || ygo || ybump ? 3'd7 : y_time - 3'(y_time != 3'd0);
        end
    end

    always_comb begin
        none_left = 1'b1;
        for (int r = 0; r < 6; r++) if (q[r].v) none_left = 1'b0;
    end

    // ---- Pipeline registers ----
    always_ff @(posedge clk) begin
        if (xgo) {sr_ipc, sr_a32, sr_d32} <= {q[4].ipc, q[4].env.a32, q[4].env.d32};     // they start only from row 4
        if (!rst_n || kill) begin
            {x1_v, y1_v, lu1_v, lu2_v, su1_v, su2_v} <= '0;
        end else begin
            vec_t k;
            k = cut ? ky : '0;
            x1_v  <= (xgo && (x0 & k) == '0) || (x_hold && (x1 & k) == '0);
            y1_v  <= (ygo && (y0 & k) == '0) || (y_hold && (y1 & k) == '0);
            lu1_v <= (lgo0 && (l0 & k) == '0) || (lu1_v && !lgo1 && (l1 & k) == '0);
            su1_v <= (sgo0 && (s0 & k) == '0) || (su1_v && !sgo1 && (s1 & k) == '0);
            lu2_v <= (lgo1 && (l1 & k) == '0) || (lu2_v && !lgo2 && (l2 & k) == '0);
            su2_v <= (sgo1 && (s1 & k) == '0) || (su2_v && !sgo2 && (s2 & k) == '0);
        end
        if (!x_hold) {x1_ah, x1_a, x1_bh, x1_b} <= {oph5, opv[5], oph6, opv[6]};
        if (!y_hold) {y1_ah, y1_a, y1_bh, y1_b} <= {oph7, opv[7], oph8, opv[8]};
        x1_flags <= x_sv;
        if (lgo0) {lu1_base, lu1_index, lu1_disp} <= {opv[0], opv[1], imv[0]};
        if (sgo0) {su1_base, su1_index, su1_disp} <= {opv[2], opv[3], imv[2]};
        if (lgo1) lu2_op <= lu1_op;
        if (sgo1) su2_op <= su1_op;
        if (lu2_v && lu2_park) lm_op <= lu2_op;
        if (!x_hold) x1_op <= '0;
        if (!y_hold) y1_op <= '0;
        for (int i = 0; i < N; i++) begin
            if (x0[i] && !x_hold) x1_op <= e[i].op;
            if (y0[i] && !y_hold) y1_op <= e[i].op;
            if (l0[i] && lgo0) lu1_op <= e[i].op;
            if (s0[i] && sgo0) su1_op <= e[i].op;
        end
    end

    // Store data, aligned to bit 0
    assign su2_data = su2_fp ? sd : su2_op[35:32] == M_STM ? {oph4, opv[4]} : su2_op[23:22] == B1 && su2_op[19] && su2_op[21:17] != T0 ? {32'd0, opv[4] >> 8} : {32'd0, opv[4]};

`ifdef FORMAL
    // Proven by induction, so without a limit in clocks. With the proof of
    // k6_operand this is the correctness of renaming: see plans/formal_plan.md.
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_comb if (!past) assume (!rst_n);
    always_comb if (past) assume (rst_n);

    // Groups carry their number instead of an address
    logic [7:0] f_in, f_out;             // the next to enter, the next to retire
    always_comb assume (in_quad.ipc == 32'(f_in));
    // The decoders and the sequencer give nothing away while the sequencer is turned to another address
    always_comb assume (!(u_restart && in_v));
    logic [2:0] f_gone;                  // groups that a wrong branch discards
    always_comb begin
        f_gone = 3'd0;
        for (int r = 0; r < 6; r++) if (3'(r) < br_row && q[r].v) f_gone++;
    end
    always_ff @(posedge clk)
        if (!rst_n) {f_in, f_out} <= '0;
        else begin
            if (cut) f_in <= f_in - 8'(f_gone);
            else if (ready && in_v) f_in <= f_in + 8'd1;
            f_out <= kill ? f_in : f_out + 8'(commit);
        end

    // Rules for groups
    logic [2:0] f_br;
    always_comb begin
        f_br = 3'd0;
        for (int k = 0; k < 4; k++) f_br += 3'(in_ops[k].op[37:31] == {ID_SPEC, 4'b0000});
        assume (f_br <= 3'd1);
        // Operations that read flags are those of unit X: the decoders and the assembler of the ROM make no others
        for (int k = 0; k < 4; k++) if (in_ops[k].op[37:36] == ID_REG && in_ops[k].op[33:32] == 2'b01) assume (in_ops[k].op[25]);
    end

    function automatic logic one(vec_t a);
        return (a & (a - 24'd1)) == '0;
    endfunction
    // All of a are older than all of b
    function automatic logic ahead(vec_t a, vec_t b);
        return a == '0 || b == '0 || (a & ~(a - 24'd1)) > b;
    endfunction
    vec_t lw, sw, wt, done, broken, unc, settled, f_st;
    logic [5:0] f_v;
    // Everything older than this one is finished and its stores have committed
    function automatic logic oldest(vec_t a);
        return a == '0 || (~settled & ~a) < a;
    endfunction
    // The load path parks one load at a time, and answers only for that one
    always_comb begin
        assume (!lu2_park || (lu2_v && !lu2_done && (pk == '0)));
        assume (!lm_done || pk != '0);
        assume (!lu2_done || lu2_v);
    end
    always_comb begin
        for (int i = 0; i < N; i++) begin
            wt[i]     = e[i].state == S_WAIT;
            lw[i]     = wt[i] && e[i].typ == K_LU;
            sw[i]     = wt[i] && e[i].typ[2:1] == 2'b10;
            done[i]   = e[i].state == S_DONE;
            broken[i] = e[i].fault || e[i].wrong;
            unc[i]    = e[i].unc;
        end
        settled = done & ~broken & ~unc;
        f_st = '0;
        for (int i = 16; i < N; i++) f_st[i] = st_sel[3'(23 - i) ^ 3'd4];
        for (int r = 0; r < 6; r++) f_v[r] = q[r].v;
    end

    always_comb if (past) begin
        // Each stage of each unit holds one operation, and the units agree
        assert (one(l0) && one(l1) && one(l2) && one(s0) && one(s1) && one(s2));
        assert (one(x0) && one(x1) && one(x2) && one(y0) && one(y1) && one(y2));
        // An operation never waits for a shared unit for more than a clock, and only one of two waits
        assert (!(x_hold && y_hold) && !(x_hold && x_held) && !(y_hold && y_held));
        assert (lu1_v == (l1 != '0) && lu2_v == (l2 != '0) && su1_v == (s1 != '0) && su2_v == (s2 != '0));
        assert (x1_v == (x1 != '0) && y1_v == (y1 != '0));
        // Loads stay in order, and so do stores
        assert (ahead(l2, l1) && ahead(l2, l0) && ahead(l2, lw) && ahead(l1, l0) && ahead(l1, lw) && ahead(l0, lw));
        assert (ahead(s2, s1) && ahead(s2, s0) && ahead(s2, sw) && ahead(s1, s0) && ahead(s1, sw) && ahead(s0, sw));

        assert (one(pk) && ahead(pk, l2) && ahead(pk, l1) && ahead(pk, l0) && ahead(pk, lw));
        // Stores commit one by one in program order, each when everything older is
        // finished and has committed. What must not be called back waits likewise.
        if (st_go) assert (f_st != '0 && one(f_st) && (f_st & unc & done & ~broken) == f_st && oldest(f_st));
        assert ((!lu2_safe || oldest(l2)) && (!su2_safe || oldest(s2)) && (!lm_safe || oldest(pk)));
        for (int i = 0; i < N; i++) begin
            if (unc[i]) assert (e[i].typ == K_ST);
            if (pk[i]) assert (e[i].typ == K_LU && e[i].state == S_2);
        end
        // A group leaves no store behind; after a store to younger code nothing younger stays
        if (commit && !kill) assert (unc[23:20] == 4'd0 || (st_go && st_adv && one(24'(unc[23:20]))));
        // (one in the ROM goes on to its last group before that)
        if (commit && smc_trap && ends) assert (kill && !(in_v && ready));
        if (commit && ends && st_go && smc_hit && st_sel[7:4] != 4'd0) assert (kill);
        // Only row 5 holds a store that changed code: no younger instruction has written anything
        if (smc_trap && q[5].v && !q[5].emc) assert (kill || !commit);

        for (int i = 0; i < N; i++) begin
            // An empty row holds nothing that could be issued or written
            if (!q[i / 4].v) assert (done[i] && e[i].dbm == 3'd0 && !broken[i] && !unc[i] && e[i].typ == K_NONE);
            assert (e[i].state inside {S_WAIT, S_0, S_1, S_2, S_DONE});
            if (!TWO && e[i].typ[2:1] == 2'b11 && mul[i]) assert (e[i].typ == K_X);   // never for unit Y
            if (e[i].typ[2:1] == 2'b11 && e[i].state == S_2) assert (mul[i] && (TWO || (e[i].typ == K_X && e[i].x)));
            // The pipeline registers hold what the entry asks for; no shared unit works for two
            if (x1[i] && is_meu(e[i].op)) assert (x1_op == e[i].op);
            if (y1[i] && is_meu(e[i].op)) assert (y1_op == e[i].op);
            for (int j = 0; j < N; j++) if (x2[i] && y2[j]) assert (mm_unit(e[i].op) != mm_unit(e[j].op));
            if (e[i].typ == K_NONE && !is_branch(e[i])) assert (done[i]);
            if (is_branch(e[i])) assert (e[i].typ == K_NONE && (done[i] || wt[i]));
            if (broken[i]) assert (done[i]);
            // Issue: the oldest waiting operation of its kind
            if (il[i]) assert (lw[i] && (lw >> i) == 24'd1);
            if (is[i]) assert (sw[i] && (sw >> i) == 24'd1);
            if (iy[i]) assert (e[i].typ == K_XY && wt[i] && ix > iy);
            if (ix[i]) for (int j = i + 1; j < N; j++) assert (!(wt[j] && e[j].typ[2:1] == 2'b11));
            // A result never changes, and its bytes are given up only when written
            if (done[i]) assert (n[i].state == S_DONE && n[i].val == e[i].val && n[i].hi == e[i].hi && n[i].fault == e[i].fault &&
                n[i].wrong == e[i].wrong && (n[i].dbm == e[i].dbm || (n[i].dbm == 3'd0 && written[i])));
            else assert (n[i].dbm == e[i].dbm);
            // The register file gets a result when everything older is finished
            // without a fault or wrong branch. So no older operation can still
            // read the register, and none can write it later.
            if (written[i]) begin
                assert (done[i] && !broken[i]);
                for (int j = i + 1; j < N; j++) assert (done[j] && !broken[j]);
            end
        end
        for (int k = 0; k < 4; k++) if (we[k]) begin
            assert (written[(from4 ? 19 : 23) - k]);
            assert (wa[k] == e[(from4 ? 19 : 23) - k].dst && wbm[k] == e[(from4 ? 19 : 23) - k].dbm &&
                wd[k] == e[(from4 ? 19 : 23) - k].val && wdh[k] == e[(from4 ? 19 : 23) - k].hi);
        end

        // Groups leave in the order in which they came, none is lost
        for (int r = 0; r < 6; r++)
            if (q[r].v) begin
                automatic logic [2:0] younger = 3'd0;
                for (int j = 0; j < r; j++) younger += 3'(q[j].v);
                assert (q[r].ipc[7:0] == f_in - 8'd1 - 8'(younger));
            end
        assert (f_in - f_out == 8'($countones(f_v)));
        if (commit) assert (commit_ipc[7:0] == f_out);
        // No result is lost
        for (int k = 0; k < 4; k++)
            if (commit && take[k]) assert (e[23 - k].dbm == 3'd0 || written[23 - k]);
        // Retired: finished, up to a fault, wrong branch or WRIP
        if (commit && !kill) assert (done[23:20] == 4'b1111 && broken[23:20] == 4'd0);

        for (int i = 0; i < N; i++) if (is_ccdep(e[i])) assert (e[i].typ == K_X);
        // What only unit X can run is in no stage of unit Y
        for (int i = 0; i < N; i++) if (e[i].typ == K_X && e[i].state inside {S_0, S_1}) assert (e[i].x);
        // Row 3 is held for a flag reader only while one that has left it waits, in row 4 or 5
        if (cc_held) begin
            automatic logic there = 1'b0;
            for (int i = 16; i < N; i++) if (is_ccdep(e[i]) && e[i].state inside {S_WAIT, S_0}) there = 1'b1;
            assert (there);
        end
        // A group has one branch, so the oldest waiting one is the only one of its row
        for (int r = 0; r < 6; r++) begin
            automatic logic [2:0] here = 3'd0;
            for (int k = 0; k < 4; k++) here += 3'(is_branch(e[4 * r + k]));
            assert (here <= 3'd1);
        end
        // After a wrong branch that waits for row 4 nothing enters until the abort, and it is found in row 4 or 5
        if (mispred) assert ((broken[23:16] & 8'({e[23].wrong, e[22].wrong, e[21].wrong, e[20].wrong,
            e[19].wrong, e[18].wrong, e[17].wrong, e[16].wrong})) != 8'd0);
        for (int i = 0; i < N; i++) if (e[i].wrong) assert (mispred && i >= 16);
        if (in_v && ready) assert (!mispred || kill);
        // No branch passes row 4 undecided, except behind a fault or a wrong branch
        for (int i = 20; i < N; i++)
            if (is_branch(e[i]) && wt[i]) begin
                automatic logic hit = 1'b0;
                for (int j = i + 1; j < N; j++) if (broken[j]) hit = 1'b1;
                assert (hit || mispred);
            end
    end
    (* keep *) logic cov;                           // must be reachable
    assign cov = from4 && we == 4'b0011 && f_v == 6'b011111 && f_out == 8'd2;
`endif
endmodule
