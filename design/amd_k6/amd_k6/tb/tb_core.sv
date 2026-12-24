// The core with its caches and TLBs. The C++ side is the bus unit and memory.
module tb_core
    import k6_pkg::*;
(
    input  logic              clk, rst_n,
    input  logic              pg, wp, cd, nw, pse, ci, user,
    input  logic [31:0]       cr3,
    input  logic [7:0]        whcr,
    input  logic [15:0][31:0] base,
    input  logic [5:0][31:0]  sel,
    input  logic              cs_d, ss_b, df, single,
    input  logic              start,
    input  logic [31:0]       start_pc,
    input  logic              taken, tlb_flush, tlb_inv,
    input  logic [19:0]       tlb_la,
    // Requests and answers, fields spread out
    output logic              p_v, p_wr, p_burst, p_code, p_lock, p_cache, p_ack, p_pcd, p_pwt,
    output logic [31:0]       p_addr,
    output logic [7:0]        p_be,
    output logic [255:0]      p_data,
    input  logic              p_ready,
    input  logic              r_v, r_last, r_ken, r_wb,
    input  logic [1:0]        r_qw,
    input  logic [63:0]       r_data,
    input  logic              q_req, q_inv,
    input  logic [26:0]       q_a,
    output logic              q_done, q_hit, q_hitm,
    input  logic              f_req, f_wb,
    output logic              f_done,
    // Results
    output logic              commit, exc_v, restart, kill,
    output logic [1:0]        commit_n,
    output logic [31:0]       commit_ipc, exc_pc, exc_info,
    output logic [2:0]        exc_code,
    output logic              vector,
    output logic [2:0]        vexc,
    output logic [31:0]       vpc,
    output logic              fault,
    output logic [31:0]       fault_a,
    output logic [2:0]        fault_code,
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
    output logic [15:0]       ev
);
    preq_t  preq;
    prsp_t  prsp;
    exc_t   x;
    stat_t  f;
    logic   idle, sr_we;
    logic [3:0]  sr_num;
    logic [31:0] sr_rdata, sr_wdata;
    assign {p_wr, p_burst, p_code, p_lock, p_cache, p_ack, p_pcd, p_pwt} =
        {preq.wr, preq.burst, preq.code, preq.lock, preq.cache, preq.ack, preq.pcd, preq.pwt};
    assign {p_addr, p_be, p_data} = {preq.addr, 3'd0, preq.be, preq.data};
    assign prsp = '{r_v, r_last, r_qw, r_ken, r_wb, r_data};
    assign vexc = x;
    assign flags = f;
    assign sr_rdata = sr_num < 4'd6 ? sel[sr_num[2:0]] : 32'd0;

    k6_core dut (.clk, .rst_n, .pg, .wp, .cd, .nw, .pse, .ci, .user, .cr3, .whcr, .base, .cs_d, .ss_b, .df, .single,
        .stop(1'b0), .start, .start_pc, .taken, .tlb_flush, .tlb_inv, .tlb_la, .p_v, .preq, .p_ready, .prsp, .q_req, .q_inv,
        .q_a, .q_done, .q_hit, .q_hitm, .f_req, .f_wb, .f_done, .sr_num, .sr_rdata, .sr_we, .sr_wdata, .commit, .exc_v,
        .restart, .kill, .commit_n, .commit_ipc, .exc_pc, .exc_info, .exc_code, .vector, .vexc(x), .vpc, .fault,
        .fault_a, .fault_code, .flags(f), .idle);

    always_comb begin
        busy = !idle;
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
        ev[15] = dut.fetch.hh && dut.fetch.load != 5'd0;
    end
    always_ff @(posedge clk) if (set) begin
        for (int i = 0; i < 8; i++) dut.exec.regs.r[i] <= set_regs[i];
        dut.exec.sched.flags <= set_flags;
    end
endmodule
