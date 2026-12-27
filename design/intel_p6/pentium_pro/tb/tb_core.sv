// The core with its retirement trace, for lockstep.cpp
module tb_core
    import p6_pkg::*;
#(parameter bit BP = 1, parameter int DECODERS = 3, parameter bit INORDER = 0, parameter int MSHR = 4, parameter bit FORWARD = 1) (
    input  logic          clk, rst_n,
    input  logic          mode32,
    input  logic [31:0]   base, rst_eip,
    input  logic          intr, nmi,
    input  logic [7:0]    intr_vec,
    output logic          inta,
    input  logic [31:0]   cr3,
    input  logic [5:0]    paging,                // user, PGE, PAE, PSE, WP, PG
    output logic [31:0]   cr2,
    output logic [3:0]    pf_err,
    // What p6_sys did
    output logic [1:0]        s_ev,
    output logic [7:0]        s_vec,
    output logic [31:0]       s_err, s_eip, s_d,
    output logic              s_we, s_w16, s_fwe, s_df,
    output logic [4:0]        s_r,
    output logic [5:0]        s_f,
    output logic          halted,
    output logic [31:0]   vector, vector_eip,
    output logic          rq_v, rq_own, ev_v, sn_hitm, irq_v, sb_empty,
    output logic [1:0]    rq_id,
    output logic [35:0]   rq_pa, ev_pa, irq_pa,
    output logic [255:0]  ev_d, sn_d,
    input  logic          rq_ready, rs_v, ev_ready, sn_v, sn_inv, irq_ready, irs_v,
    input  logic [1:0]    rs_id, rs_chunk, irs_chunk,
    input  logic [63:0]   rs_d, irs_d,
    input  logic [35:0]   sn_pa,
    // Retired micro-ops
    output logic [2:0]        t_v, t_end, t_bad, t_dv, t_hi, t_br,
    output logic [2:0][4:0]   t_r,
    output logic [2:0][1:0]   t_sz, t_fw,
    output logic [2:0][5:0]   t_f,
    output logic [2:0][31:0]  t_d, t_eip,
    output logic              t_df,
    // x87 registers in stack-slot order, TOP and the empty slots
    output logic [7:0][79:0]  t_st,
    output logic [2:0]        t_top,
    output logic [7:0]        t_empty,
    // Clocks from a restart of fetching to each stage, for its first instruction; the fastest one.
    // [0]: misprediction found in stage 10, [1]: unknown branch found in stage 7
    output logic [1:0][11:0][7:0] t_stage
);
    sys_t rst_sys;
    always_comb begin
        rst_sys = '0; rst_sys.cs32 = mode32; rst_sys.ss32 = mode32; rst_sys.efl = 32'h2; rst_sys.fcw = 16'h037f;
        {rst_sys.pe, rst_sys.pge, rst_sys.pae, rst_sys.pse, rst_sys.wp, rst_sys.pg} = paging; rst_sys.cr3 = cr3;
        for (int i = 0; i < 6; i++) rst_sys.base[i] = base;
        for (int i = 0; i < 6; i++) begin rst_sys.limit[i] = mode32 ? 32'hffffffff : 32'hffff; rst_sys.attr[i] = {mode32, 3'b011}; end
        if (paging[5]) rst_sys.attr[1] = 4'b1001;       // a code segment is not written
        // Selectors as lockstep.cpp has them in the reference: ES CS SS DS FS GS
        if (paging[5]) rst_sys.sel = {16'h0, 16'h0, 16'h23, 16'h10, 16'h08, 16'h23};
        else if (!mode32) rst_sys.sel = {base[19:4] + 16'h40, base[19:4] + 16'h30, base[19:4], base[19:4] + 16'h20, base[19:4], base[19:4] + 16'h10};
        // Different segments in 16-bit programs, as lockstep.cpp sets them
        if (!mode32) begin rst_sys.base[0] = base + 32'h100; rst_sys.base[2] = base + 32'h200; rst_sys.base[4] = base + 32'h300; rst_sys.base[5] = base + 32'h400; end
    end
    logic sn_hit;
    p6_core #(.BP(BP), .DECODERS(DECODERS), .INORDER(INORDER), .MSHR(MSHR), .FORWARD(FORWARD)) dut (.*, .rq_pa(rq_pa[35:3]), .ev_pa(ev_pa[35:5]), .irq_pa(irq_pa[35:3]),
        .sn_pa(sn_pa[35:5]), .rs_shared(1'b0));
    assign rq_pa[2:0] = 0; assign ev_pa[4:0] = 0; assign irq_pa[2:0] = 0;
    assign sb_empty = dut.u_mob.sb_empty; assign t_df = dut.df;
    assign t_top = dut.fps.top, t_empty = dut.fps.empty;
    always_comb for (int i = 0; i < 8; i++) t_st[i] = dut.u_ooo.u_rob.rrf[{2'b10, dut.fps.map[i]}];
    assign s_ev = dut.sev, s_vec = dut.sev_vec, s_err = dut.sev_err, s_eip = dut.sev_eip;
    assign s_w16 = dut.sw16;
    assign s_we = dut.swe, s_r = dut.sreg_r, s_d = dut.sreg_d, s_fwe = dut.sfl, s_f = dut.sfl_d, s_df = dut.sdf;
    // Events of the stages; from stage 8 on those of the micro-op that was followed there
    logic [11:0] ev; tag_t ft; logic [3:0] fp; logic [7:0] fn; logic fk, fa; logic [11:0][7:0] tm;
    always_comb begin
        ev = '0;
        ev[0] = dut.u_fetch.go1; ev[1] = dut.u_fetch.go2; ev[2] = dut.u_fetch.go3;
        ev[3] = dut.u_fetch.ld_go && dut.u_fetch.ldn_n != 0; ev[4] = dut.x_n != 0; ev[5] = dut.u_front.ok[0]; ev[6] = dut.q_pop != 0;
        ev[7] = dut.u_ooo.s_v[0] && dut.u_ooo.s_ready && dut.u_ooo.take;
        for (int p = 0; p < 5; p++) if (dut.iss[p].v && dut.iss[p].tag == ft) ev[8] = 1;
        for (int p = 0; p < 3; p++) begin
            if (dut.wb[p].v && dut.wb[p].tag == ft) ev[9] = 1;
            if (dut.u_ooo.u_rob.w[p].v && dut.u_ooo.u_rob.w[p].tag == ft) ev[10] = 1;
        end
        ev[11] = dut.rt_v[0] && dut.rt_tag[0] == ft;
    end
    always_ff @(posedge clk) begin
        fn <= fn + 8'd1;
        if (fa && ev[fp]) begin
            tm[fp] <= fn; fp <= fp + 4'd1;
            if (fp == 6) ft <= dut.tail;
            if (fp == 11) begin fa <= 0; if (fn < t_stage[fk][11]) t_stage[fk] <= {fn, tm[10:0]}; end
        end
        if (fn == 8'hfe) fa <= 0;
        if (dut.go || dut.dgo) begin fa <= dut.go ? dut.restart : 1'b1; fk <= !dut.go; fp <= 0; fn <= 1; end
        if (!rst_n) begin fa <= 0; t_stage <= '1; end
    end
    always_comb for (int i = 0; i < 3; i++) begin
        t_v[i] = dut.rt_v[i]; t_bad[i] = dut.u_ooo.u_rob.rob[dut.rt_tag[i]].bad; t_end[i] = dut.rt_u[i].last || t_bad[i];
        t_br[i] = dut.rt_u[i].br;
        t_dv[i] = dut.rt_u[i].d.v && dut.rt_u[i].d.r < 8; t_r[i] = dut.rt_u[i].d.r; t_hi[i] = dut.rt_u[i].d.hi; t_sz[i] = dut.rt_u[i].d.sz;
        t_fw[i] = dut.rt_u[i].fw; t_f[i] = dut.u_ooo.u_rob.rob[dut.rt_tag[i]].f; t_d[i] = dut.u_ooo.u_rob.rob[dut.rt_tag[i]].d[31:0];
        t_eip[i] = dut.rt_u[i].eip;
    end
endmodule
