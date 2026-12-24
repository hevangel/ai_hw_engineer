// The core with its caches and TLBs, the bus unit and the other pins. The C++ side is the board.
module tb_core
    import k6_pkg::*;
(
    input  logic              clk, ce,
    input  logic              pg, wp, cd, nw, pse, ci, user,
    input  logic [31:0]       cr3,
    input  logic [7:0]        whcr,
    input  logic [15:0][31:0] base,
    input  logic [5:0][31:0]  sel,
    input  logic              cs_d, ss_b, single, stop,
    input  logic              real_mode,
    output logic              booted,
    input  logic [31:0]       efl, idtb, idtl,
    input  logic              start,
    input  logic [31:0]       start_pc,
    input  logic              taken, tlb_flush,
    // Pins
    input  logic              reset,
    input  logic [2:0]        bf,
    input  logic              a20m_n,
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
    output logic [22:0]       ev
);
    preq_t   preq;
    prsp_t   prsp;
    snoop_t  sn;
    sreply_t sr;
    logic    rst_n, p_v, p_ready, ordered, a20m;
    stat_t  f;
    logic   idle;
    assign flags = f;

    // A program starts when the microcode of RESET has told where faults go
    always_ff @(posedge clk) booted <= rst_n && (booted || dut.hset[0]);

    k6_core dut (.clk, .rst_n, .single, .stop, .start(start && booted), .start_pc, .taken, .a20m, .p_v, .preq, .p_ready,
        .prsp, .sn, .sr, .ordered, .commit, .exc_v, .restart, .kill, .commit_n, .commit_ipc, .exc_pc, .exc_info, .exc_code,
        .ipc, .flags(f), .idle);
    k6_biu biu (.p(preq), .r(prsp), .cd(dut.cd), .*);
    assign f_done     = dut.f_done;
    assign fault      = exc_code[5:3] == F_OP && exc_info[7];
    assign fault_a    = dut.fault_a;
    assign fault_code = dut.fault_code;
    assign now_efl    = dut.sys.efl;
    assign hlt_v      = dut.u_start && !dut.v_two && dut.v_op == 8'hf4;
    // HLT at level 0 goes on to SYNC, which waits until all before it is done
    logic in_hlt;
    assign hlt        = in_hlt && dut.sr_we && dut.sr_num == SR_SYNC;
    always_ff @(posedge clk)
        if (!rst_n || start || dut.restart) in_hlt <= 1'b0;
        else if (dut.u_start) in_hlt <= hlt_v;
    // verilator lint_off PINCONNECTEMPTY
    k6_pins pins (.flush_n(1'b1), .smi_n(1'b1), .nmi(1'b0), .init(1'b0), .intr(1'b0), .stpclk_n(1'b1), .ignne_n(1'b1),
        .nmi_ack(1'b0), .init_ack(1'b0), .flush_ack(1'b0), .smi_ack(1'b0), .a20m_q(a20m), .drive_hi(), .float_all(),
        .nmi_q(), .init_q(), .flush_q(), .smi_q(), .intr_q(), .stpclk_q(), .ignne_q(), .*);

    always_comb begin
        busy = !idle || dut.u_busy;
        for (int i = 0; i < 6; i++) now_sel[i] = {16'd0, dut.sys.sel[i]};
        for (int r = 0; r < 6; r++) busy |= dut.exec.sched.q[r].v;
        for (int i = 0; i < 8; i++) regs[i] = dut.exec.regs.r[i];
        from4 = dut.exec.sched.from4;
        // The memory control writes a line into one cache: the other must not have it
        both   = (dut.d_put && dut.i_mhit) || (dut.i_put && dut.d_state != INV);
        look_d = INV;
        look_i = 1'b0;
        for (int w = 0; w < 2; w++) begin
            if (dut.dcache.tag[w][look[13:6]] == look[31:14] && dut.dcache.st[w][look[13:6]][look[5]] != INV)
                look_d = dut.dcache.st[w][look[13:6]][look[5]];
            if (dut.icache.tag[w][look[13:6]] == look[31:14] && dut.icache.v[w][look[13:6]][look[5]]) look_i = 1'b1;
        end
        u_lu = dut.lu2_v && dut.lu2_done;
        u_su = dut.su2_v && dut.su2_done;
        u_lm = dut.lm_done;
        writing = dut.mem.st == dut.mem.WBACK;
        for (int i = 0; i < 3; i++) writing |= biu.v[i] && biu.c[i].wr;
        mem_idle = dut.mem.st == dut.mem.IDLE;
        code_a    = dut.mem.st == dut.mem.UPDATE && dut.mem.who;
        code_page = dut.mem.la;
        ev = '0;
        ev[0]  = dut.lu2_v && dut.lu2_done && !dut.lu2_fault && dut.lsu.mv && dut.lsu.mpark; // hit under miss
        ev[1]  = dut.lu2_park;
        ev[2]  = dut.lu2_v && dut.lu2_done && dut.lsu.any;                    // forwarded
        ev[3]  = dut.lu2_v && dut.lsu.any && !dut.lsu.all;                    // waits for a store
        ev[4]  = dut.lu2_v && dut.lu2_done && dut.lsu.lcross;
        ev[5]  = dut.su2_v && dut.su2_done && dut.lsu.scross;
        ev[6]  = dut.exec.sched.smc && dut.kill;
        ev[7]  = dut.dec_smc && dut.st_go;
        ev[8]  = dut.mem.st == dut.mem.EVICT && dut.d_vic && dut.d_set;       // a modified line is replaced
        ev[9]  = dut.mem.job == dut.mem.J_ALLOC && dut.d_put;
        ev[10] = dut.mem.job == dut.mem.J_CODE && dut.mem.st == dut.mem.EVICT && dut.mem.second;
        ev[11] = dut.mem.st == dut.mem.UPDATE;
        ev[12] = dut.mem.job == dut.mem.J_WALK && dut.mem.st == dut.mem.FLUSH && dut.d_state == MOD;
        ev[13] = dut.mem.job == dut.mem.J_CODE && dut.mem.st == dut.mem.FLUSH && dut.d_state == MOD;
        ev[14] = dut.i_inv && dut.i_mhit;
        ev[16] = sn.v && dut.mem.coming[sn.a[0]];                             // inquiry for a line that is being filled
        ev[17] = dut.mem.st == dut.mem.EVICT && dut.mem.gone[dut.mem.a[2]];   // which is then not kept
        ev[18] = sn.v && dut.mem.w_hit;                                       // for a line between cache and bus unit
        ev[19] = sn.v && biu.mine != 2'b00;                                   // for a line in the bus unit
        ev[20] = dut.mem.asked && biu.st == biu.PIPE_A;                       // second code line overlaps the first
        ev[21] = !ordered && dut.c2_v && (dut.s_state == EXC || dut.s_state == MOD);   // a store waits for the bus
        ev[22] = sn.v && sr.hitm;
        ev[15] = dut.fetch.hh && dut.fetch.load != 5'd0;
    end
    always_ff @(posedge clk) if (set) begin
        for (int i = 0; i < 8; i++) dut.exec.regs.r[i] <= set_regs[i];
        dut.exec.sched.flags <= set_flags;
    end else if (f_req && !f_done) begin
        dut.sys.f_req <= 1'b1;
        dut.sys.f_wb  <= f_wb;
    end
    // The special registers change between the clock edges, so that fetching starts with them
    always @(negedge clk) if (set && booted) begin
        for (int i = 0; i < 8; i++)
            dut.sys.d[i] = '{i < 6 ? base[i] : 32'd0, real_mode ? 32'hffff : 32'hffff_ffff, 1'b1, 1'b1, 1'b1, 1'b0,
                              i == 1 ? cs_d : i == 2 ? ss_b : 1'b0};
        for (int i = 0; i < 6; i++) dut.sys.sel[i] = sel[i][15:0];
        dut.sys.cr0  = {pg, cd, nw, 12'd0, wp, 11'd0, 4'b1000, !real_mode};
        dut.sys.cr4  = {27'd0, pse, 4'd0};
        dut.sys.cr3  = cr3;
        dut.sys.efl  = efl;
        dut.sys.idtb = idtb;
        dut.sys.idtl = idtl[15:0];
        dut.sys.cpl  = {2{user}};
        dut.sys.whcr = whcr;
        dut.sys.tr12 = {4'd0, ci, 3'd0};
        if (tlb_flush) dut.sys.tlb_flush = 1'b1;
    end
endmodule
