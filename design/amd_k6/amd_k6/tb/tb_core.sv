// The core with its caches and TLBs, the bus unit and the other pins. The C++ side is the board.
module tb_core
    import k6_pkg::*;
#(
    parameter int GEN = 0           // 1 and 2: K6-2, Model 8/[7:0] and 8/[F:8]
) (
    input  logic              clk, ce,
    input  logic              model7,
    output logic              core_stopped,      // the clock of the core stands
    input  logic              pg, wp, cd, nw, pse, ci, user, em,
    input  logic [31:0]       cr3,
    input  logic [7:0]        whcr,              // WHCR bits 7:0 of the K6; the K6-2 has more and other ones
    input  logic [31:0]       whcr2,
    input  logic              calm,              // clock ratio 2 also for Model 8/[F:8], whose BF pins do not give it
    input  logic              more,              // set the next two, too
    input  logic [63:0]       uwccr,
    input  logic [3:0]        efer,
    input  logic [15:0][31:0] base,
    input  logic [5:0][31:0]  sel,
    input  logic              cs_d, ss_b, single, stop,
    input  logic              real_mode,
    input  logic [31:0]       smbase, dr7,
    input  logic [3:0][31:0]  dr,
    input  logic [7:0]        cr4,               // besides PSE
    output logic              booted,
    input  logic [31:0]       efl, idtb, idtl,
    input  logic              start,
    input  logic [31:0]       start_pc,
    input  logic              taken, tlb_flush,
    // Pins
    input  logic              reset,
    input  logic [2:0]        bf,
    input  logic              a20m_n, flush_n, smi_n, nmi, init, intr, stpclk_n, ignne_n,
    output logic              smiact_n, smm, ferr_n,
    output logic              ads_n,
    output logic [28:0]       a_o,
    output logic              ap_o,
    output logic [7:0]        be_n,
    output logic              cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc,
    output logic [63:0]       d_o,
    output logic [7:0]        dp_o,
    output logic              a_oe, be_oe, c_oe, d_oe,
    output logic              breq, hlda, hit_n, hitm_n, apchk_n, pchk_n,
    input  logic [26:0]       a_i,
    input  logic              ap_i,
    input  logic [63:0]       d_i,
    input  logic [7:0]        dp_i,
    input  logic              brdy_n, brdyc_n, na_n, ken_n, wbwt, ewbe_n,
    input  logic              boff_n, ahold, hold, eads_n, inv,
    output logic [3:0]        ratio,
    output logic              empty, writing,    // the bus unit has nothing to do; a write is on its way
    input  logic              f_req, f_wb,
    output logic              f_done,
    // Results
    output logic              commit, exc_v, restart, kill,
    output logic [1:0]        commit_n,
    output logic [31:0]       commit_ipc, exc_pc, exc_info,
    output logic [5:0]        exc_code,
    output logic              hlt,               // everything is done, and HLT is next
    output logic              hlt_v,             // HLT enters the scheduler
    output logic [31:0]       ipc,
    output logic              fault,             // the exception is a page fault of the code
    output logic [31:0]       fault_a,
    output logic [2:0]        fault_code,
    output logic [31:0]       now_efl,
    output logic [5:0][31:0]  now_sel,
    output logic [7:0]        flags,
    output logic              busy, both,        // work in progress; a line is in both caches
    output logic              from4,
    input  logic              set,
    input  logic [7:0][31:0]  set_regs,
    input  logic [7:0]        set_flags,
    output logic [7:0][31:0]  regs,
    // State of a line: MESI, and valid in the code cache
    input  logic [31:0]       look,
    output logic [1:0]        look_d,
    output logic              look_i,
    output logic              u_lu, u_su, u_lm, mem_idle,
    // Events for coverage
    output logic              code_a,                // sets A for a page of code
    output logic [19:0]       code_page,
    output logic [27:0]       ev
);
    logic    rst_n, ordered;
    stat_t  f;
    logic   idle;
    assign flags = f;

    // A program starts when the microcode of RESET has told where faults go
    always_ff @(posedge clk) booted <= rst_n && (booted || chip.core.hset[0]);

    k6_chip #(.GEN(GEN)) chip (.start(start && booted), .flags(f), .drive_hi(), .float_all(), .bist_off(1'b1), .*);
    assign ordered = chip.ordered;
    assign smm     = chip.core.smm;
    assign f_done     = chip.core.f_done;
    assign fault      = exc_code[5:3] == F_OP && exc_info[7];
    assign fault_a    = chip.core.fault_a;
    assign fault_code = chip.core.fault_code;
    assign now_efl    = chip.core.sys.efl;
    assign hlt_v      = chip.core.u_start && !chip.core.v_two && chip.core.v_op == 8'hf4;
    // HLT at level 0 goes on to SYNC, which waits until all before it is done
    logic in_hlt;
    assign hlt        = in_hlt && chip.core.sr_we && chip.core.sr_num == SR_SYNC;
    always_ff @(posedge clk)
        if (!rst_n || start || chip.core.restart) in_hlt <= 1'b0;
        else if (chip.core.u_start) in_hlt <= hlt_v;
    always_comb begin
        busy = !idle || chip.core.u_busy;
        for (int i = 0; i < 6; i++) now_sel[i] = {16'd0, chip.core.sys.sel[i]};
        for (int r = 0; r < 6; r++) busy |= chip.core.exec.sched.q[r].v;
        for (int i = 0; i < 8; i++) regs[i] = chip.core.exec.regs.r[i];
        from4 = chip.core.exec.sched.from4;
        // The memory control writes a line into one cache: the other must not have it
        both   = (chip.core.d_put && chip.core.i_mhit) || (chip.core.i_put && chip.core.d_state != INV);
        look_d = INV;
        look_i = 1'b0;
        for (int w = 0; w < 2; w++) begin
            if (chip.core.dcache.tag[w][look[13:6]] == look[31:14] && chip.core.dcache.st[w][look[13:6]][look[5]] != INV)
                look_d = chip.core.dcache.st[w][look[13:6]][look[5]];
            if (chip.core.icache.tag[w][look[13:6]] == look[31:14] && chip.core.icache.v[w][look[13:6]][look[5]]) look_i = 1'b1;
        end
        u_lu = chip.core.lu2_v && chip.core.lu2_done;
        u_su = chip.core.su2_v && chip.core.su2_done;
        u_lm = chip.core.lm_done;
        writing = chip.core.mem.st == MC_WBACK;
        for (int i = 0; i < 3; i++) writing |= chip.biu.v[i] && chip.biu.c[i].wr;
        mem_idle = chip.core.mem.st == MC_IDLE;
        code_a    = chip.core.mem.st == MC_UPDATE && chip.core.mem.who;
        code_page = chip.core.mem.la;
        ev = '0;
        ev[23] = chip.core.fetch.take;                                                          // from the target cache
        ev[24] = chip.core.br_done && chip.core.br_from.v && !chip.core.br_wrong;
        ev[25] = chip.core.br_done && chip.core.br_from.v && chip.core.br_wrong;
        ev[26] = chip.core.ret_go && chip.core.ras_v;                                           // RET with a prediction
        ev[27] = chip.core.br_done && !chip.core.br_from.v && chip.core.br_wrong;               // of the ROM
        ev[0]  = chip.core.lu2_v && chip.core.lu2_done && !chip.core.lu2_fault && chip.core.lsu.mv && chip.core.lsu.mpark; // hit under miss
        ev[1]  = chip.core.lu2_park;
        ev[2]  = chip.core.lu2_v && chip.core.lu2_done && chip.core.lsu.any;                    // forwarded
        ev[3]  = chip.core.lu2_v && chip.core.lsu.any && !chip.core.lsu.all;                    // waits for a store
        ev[4]  = chip.core.lu2_v && chip.core.lu2_done && chip.core.lsu.lcross;
        ev[5]  = chip.core.su2_v && chip.core.su2_done && chip.core.lsu.scross;
        ev[6]  = chip.core.exec.sched.smc && chip.core.kill;
        ev[7]  = chip.core.dec_smc && chip.core.st_go;
        ev[8]  = chip.core.mem.st == MC_EVICT && chip.core.d_vic && chip.core.d_set;       // a modified line is replaced
        ev[9]  = chip.core.mem.job == J_ALLOC && chip.core.d_put;
        ev[10] = chip.core.mem.job == J_CODE && chip.core.mem.st == MC_EVICT && chip.core.mem.second;
        ev[11] = chip.core.mem.st == MC_UPDATE;
        ev[12] = chip.core.mem.job == J_WALK && chip.core.mem.st == MC_FLUSH && chip.core.d_state == MOD;
        ev[13] = chip.core.mem.job == J_CODE && chip.core.mem.st == MC_FLUSH && chip.core.d_state == MOD;
        ev[14] = chip.core.i_inv && chip.core.i_mhit;
        ev[16] = chip.sn.v && chip.core.mem.coming[chip.sn.a[0]];                             // inquiry for a line that is being filled
        ev[17] = chip.core.mem.st == MC_EVICT && chip.core.mem.gone[chip.core.mem.a[2]];   // which is then not kept
        ev[18] = chip.sn.v && chip.core.mem.w_hit;                                       // for a line between cache and bus unit
        ev[19] = chip.sn.v && chip.biu.mine != 2'b00;                                   // for a line in the bus unit
        ev[20] = chip.core.mem.asked && chip.biu.st == chip.biu.PIPE_A;                       // second code line overlaps the first
        ev[21] = !ordered && chip.core.c2_v && (chip.core.s_state == EXC || chip.core.s_state == MOD);   // a store waits for the bus
        ev[22] = chip.sn.v && chip.sr.hitm;
        ev[15] = chip.core.fetch.hh && chip.core.fetch.load != 5'd0;
    end
    always_ff @(posedge clk) if (set) begin
        for (int i = 0; i < 8; i++) chip.core.exec.regs.r[i] <= set_regs[i];
        chip.core.exec.sched.flags <= set_flags;
    end else if (f_req && !f_done) begin
        chip.core.sys.f_req <= 1'b1;
        chip.core.sys.f_wb  <= f_wb;
    end
    // The special registers change between the clock edges, so that fetching starts with them
    always @(negedge clk) if (set && booted) begin
        for (int i = 0; i < 8; i++)
            chip.core.sys.d[i] = '{i < 6 ? base[i] : 32'd0, real_mode ? 32'hffff : 32'hffff_ffff, 1'b1, 1'b1, 1'b1, 1'b0,
                              i == 1 ? cs_d : i == 2 ? ss_b : 1'b0};
        for (int i = 0; i < 6; i++) chip.core.sys.sel[i] = sel[i][15:0];
        chip.core.sys.cr0  = {pg, cd, nw, 12'd0, wp, 11'd0, 2'b10, em, 1'b0, !real_mode};
        chip.core.sys.cr4  = {27'd0, pse, 4'd0} | 32'(cr4);
        chip.core.sys.smbase = smbase;
        chip.core.sys.dr   = dr;
        chip.core.sys.dr7  = dr7 | 32'h400;
        chip.core.sys.cr3  = cr3;
        chip.core.sys.efl  = efl;
        chip.core.sys.idtb = idtb;
        chip.core.sys.idtl = idtl[15:0];
        chip.core.sys.cpl  = {2{user}};
        for (int i = 0; i < 6; i++) chip.core.sys.acc[i] = {1'b1, {2{user}}, 5'b10011};     // for RSM. Programs write through CS, too
        chip.core.sys.wh = {1'b0, whcr};
        chip.core.sys.whcr_f = {whcr2[31:22], whcr2[16]};
        if (GEN == 2 && calm) chip.pins.ratio = 4'd4;
        if (more) chip.core.sys.uwccr = uwccr;
        if (more) chip.core.sys.efer = efer;
        chip.core.sys.tr12 = {4'd0, ci, 3'd0};
        if (tlb_flush) chip.core.sys.tlb_flush = 1'b1;
    end
    // Model 8/[7:0] always prefetches data. Only the bench can stop that, for the rules of the K6 that count bus cycles
    if (GEN == 1) begin : no_prefetch
        always @(negedge clk) if (set && booted) begin
            if (more && !efer[1]) force chip.core.dpe = 1'b0; else release chip.core.dpe;
        end
    end
endmodule
