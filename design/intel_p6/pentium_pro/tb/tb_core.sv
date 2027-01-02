// The core with its retirement trace, for lockstep.cpp
module tb_core
    import p6_pkg::*;
#(parameter bit BP = 1, parameter int DECODERS = 3, parameter bit INORDER = 0, parameter int MSHR = 4, parameter bit FORWARD = 1, parameter bit L2 = 1, parameter bit BUS = 0, parameter int IOQ = 4) (
    output logic dual_mmx,
    output logic lock_req,                       // exclusive access until deasserted
    input  logic lock_grant,
    // Non-allocating memory cycle. The agent supplies the addressed bytes
    // and accepts masked writes only in a clock with nc_v and nc_grant.
    output logic nc_v, nc_write,
    output logic [2:0] nc_type,
    output logic [35:5] nc_pa,
    output logic [31:0] nc_be,
    output logic [255:0] nc_wdata,
    input  logic nc_grant,
    input  logic [255:0] nc_rdata,
    input  logic          clk, rst_n,
    input  logic          ignne_n,
    output logic          ferr_n,
    input  logic          mode32,
    input  logic [31:0]   base, rst_eip,
    input  logic          intr, nmi,
    input  logic          inta_ready,            // intr_vec valid on inta && inta_ready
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
    output logic [2:0]    rq_id,
    output logic [35:0]   rq_pa, ev_pa, irq_pa,
    output logic [255:0]  ev_d, sn_d,
    input  logic          rq_ready, rs_v, ev_ready, sn_v, sn_inv, irq_ready, irs_v,
    input  logic [2:0]    rs_id,
    input  logic [1:0]    rs_chunk, irs_chunk,
    output logic          l2_on, l2_ready,       // there is a second-level cache; its tags are cleared
    output logic          sn_ready, sn_done,     // a snoop is taken; answered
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
    // Between the core and the second-level cache
    logic c_rq_v, c_rq_own, c_rq_ready, c_rs_v, c_rs_shared, c_ev_v, c_ev_ready, c_sn_v, c_sn_inv, c_sn_hit, c_sn_hitm, c_irq_v, c_irq_ready, c_irs_v, c_iinv_v;
    logic [1:0] c_rq_id, c_rs_id, c_rs_chunk, c_irs_chunk; logic [35:3] c_rq_pa, c_irq_pa; logic [63:0] c_rs_d, c_irs_d;
    logic [35:5] c_ev_pa, c_sn_pa, c_iinv_pa; logic [255:0] c_ev_d, c_sn_d;
    logic core_rst_n;
    // Two loopback ports with two wait states. Leave other ports high.
    logic io_v, io_write, io_ready;
    logic [1:0] io_size, io_wait;
    logic [15:0] io_port;
    logic [31:0] io_wdata, io_rdata;
    logic [1:0][31:0] loopback;
    assign io_ready = io_wait == 2;
    assign io_rdata = io_port == 16'h80 ? loopback[0] : io_port == 16'h1234 ? loopback[1] : '1;
    always_ff @(posedge clk) begin
        if (!core_rst_n) begin loopback <= 0; io_wait <= 0; end
        else if (io_v && !io_ready) io_wait <= io_wait + 1;
        else begin
            io_wait <= 0;
            if (io_v && io_write && io_port inside {16'h80, 16'h1234})
                for (int i = 0; i < 4; i++) if (i < (1 << io_size))
                    loopback[io_port[12]][8*i +: 8] <= io_wdata[8*i +: 8];
        end
    end
    logic cache_done, cache_wb, l2_flush;
    assign l2_on = L2;
    assign core_rst_n = rst_n && l2_ready;
    p6_core #(.BP(BP), .DECODERS(DECODERS), .INORDER(INORDER), .MSHR(MSHR), .FORWARD(FORWARD)) dut (.*, .rst_n(core_rst_n),
        .warm(1'b0), .init_pin(1'b0), .init_pending(1'b0), .init_done(),
        .bsp(1'b1), .apic_rst_n(core_rst_n), .apic_id(4'd0), .tx_ready(1'b1), .tx_status(2'd2), .rr_valid(1'b0), .rr_data(0),
        .rx_valid(1'b0), .rx_msg('0), .tx_valid(), .tx_msg(), .rx_hit(), .rx_retry(), .rx_focus(),
        .apr(), .rx_rdata(), .apic_smi(), .apic_init(),
        .berr(), .binit(), .bus_error(1'b0), .bus_error_pa('0), .bus_error_type('0),
        // A test-device write supplies one machine-check event.
        .mc_valid(io_v && io_ready && io_write && io_port == 16'h501),
        .mc_bank(io_wdata[18:16]), .mc_uc(io_wdata[19]), .mc_pcc(io_wdata[20]),
        .mc_addr(36'h123456789), .mc_code(io_wdata[15:0]),
        .rq_v(c_rq_v), .rq_id(c_rq_id), .rq_pa(c_rq_pa), .rq_own(c_rq_own), .rq_ready(c_rq_ready),
        .rs_v(c_rs_v), .rs_id(c_rs_id), .rs_chunk(c_rs_chunk), .rs_d(c_rs_d), .rs_shared(c_rs_shared),
        .ev_v(c_ev_v), .ev_pa(c_ev_pa), .ev_d(c_ev_d), .ev_ready(c_ev_ready),
        .sn_v(c_sn_v), .sn_inv(c_sn_inv), .sn_pa(c_sn_pa), .sn_hit(c_sn_hit), .sn_hitm(c_sn_hitm), .sn_d(c_sn_d),
        .irq_v(c_irq_v), .irq_pa(c_irq_pa), .irq_ready(c_irq_ready), .irs_v(c_irs_v), .irs_chunk(c_irs_chunk), .irs_d(c_irs_d),
        .iinv_v(c_iinv_v), .iinv_pa(c_iinv_pa));
    if (L2) begin : g_l2
        logic wb_idle, brq_v, brq_own, brq_ready, brs_v, brs_shared, bwb_v, bwb_ready;
        logic [2:0] brq_id, brs_id;
        logic [35:3] brq_pa;
        logic [1:0] brs_chunk;
        logic [63:0] brs_d;
        logic [35:5] bwb_pa, bsn_pa;
        logic [255:0] bwb_d, bsr_d;
        logic bsn_v, bsn_inv, bsn_ready, bsr_v, bsr_hit, bsr_hitm;
        p6_l2 #(.SETS(p6_pkg::DEFAULT_L2_KB * 8)) u_l2 (.advance(1'b1), .clk, .rst_n, .ready(l2_ready),
            .rq_v(c_rq_v), .rq_id(c_rq_id), .rq_pa(c_rq_pa), .rq_own(c_rq_own), .rq_ready(c_rq_ready),
            .rs_v(c_rs_v), .rs_id(c_rs_id), .rs_chunk(c_rs_chunk), .rs_d(c_rs_d), .rs_shared(c_rs_shared),
            .ev_v(c_ev_v), .ev_pa(c_ev_pa), .ev_d(c_ev_d), .ev_ready(c_ev_ready),
            .sn_v(c_sn_v), .sn_inv(c_sn_inv), .sn_pa(c_sn_pa), .sn_hit(c_sn_hit), .sn_hitm(c_sn_hitm), .sn_d(c_sn_d),
            .irq_v(c_irq_v), .irq_pa(c_irq_pa), .irq_ready(c_irq_ready), .irs_v(c_irs_v), .irs_chunk(c_irs_chunk), .irs_d(c_irs_d),
            .iinv_v(c_iinv_v), .iinv_pa(c_iinv_pa),
            .*);
        if (BUS) begin : g_bus
            // Convert the bench's line writes and snoop replies to the
            // agent's beat interface. Reads already arrive one beat at a time.
            logic req, write_line, data_v, intervention, snoop_done, hitm;
            logic [1:0] beat;
            logic [63:0] data_out;
            logic [191:0] first_three;
            p6_bus #(.IOQ(IOQ)) bus (.*, .grant(write_line || rq_ready),
                .id(rq_id), .pa(rq_pa[35:3]), .own(rq_own), .rsp(rs_v), .rid(rs_id),
                .bus_error(), .bus_error_pa(), .bus_error_type(),
                .response(2'd0), .data_in(rs_d), .shared_line(1'b0),
                .snoop(sn_v), .invalidate(sn_inv), .snoop_pa(sn_pa[35:5]),
                .snoop_ready(sn_ready), .hit(), .data_ready(intervention || beat != 3 || ev_ready));
            assign rq_v = req && !write_line;
            always_ff @(posedge clk) begin
                if (req && write_line) ev_pa[35:5] <= rq_pa[35:5];
                if (data_v && beat != 3) first_three[beat*64 +: 64] <= data_out;
            end
            assign ev_v = data_v && !intervention && beat == 3;
            assign ev_d = {data_out, first_three};
            assign sn_d = ev_d;
            assign sn_hitm = intervention;
            assign sn_done = (snoop_done && !hitm) || (intervention && beat == 3);
        end else begin : g_direct
            assign wb_idle = 1;
            assign rq_v = brq_v;
            assign rq_id = brq_id;
            assign rq_pa[35:3] = brq_pa;
            assign rq_own = brq_own;
            assign brq_ready = rq_ready;
            assign brs_v = rs_v;
            assign brs_id = rs_id;
            assign brs_chunk = rs_chunk;
            assign brs_d = rs_d;
            assign brs_shared = 1'b0;
            assign ev_v = bwb_v;
            assign ev_pa[35:5] = bwb_pa;
            assign ev_d = bwb_d;
            assign bwb_ready = ev_ready;
            assign bsn_v = sn_v;
            assign bsn_inv = sn_inv;
            assign bsn_pa = sn_pa[35:5];
            assign sn_ready = bsn_ready;
            assign sn_done = bsr_v;
            assign sn_hitm = bsr_hitm;
            assign sn_d = bsr_d;
        end
        assign irq_v = 0; assign irq_pa[35:3] = 0;
    end else begin : g_no_l2
        assign cache_done = l2_flush;
        assign l2_ready = 1;
        assign rq_v = c_rq_v; assign rq_id = {1'b0, c_rq_id}; assign rq_pa[35:3] = c_rq_pa; assign rq_own = c_rq_own; assign c_rq_ready = rq_ready;
        assign c_rs_v = rs_v; assign c_rs_id = rs_id[1:0]; assign c_rs_chunk = rs_chunk; assign c_rs_d = rs_d; assign c_rs_shared = 0;
        assign ev_v = c_ev_v; assign ev_pa[35:5] = c_ev_pa; assign ev_d = c_ev_d; assign c_ev_ready = ev_ready;
        assign c_sn_v = sn_v; assign c_sn_inv = sn_inv; assign c_sn_pa = sn_pa[35:5]; assign sn_hitm = c_sn_hitm; assign sn_d = c_sn_d;
        assign irq_v = c_irq_v; assign irq_pa[35:3] = c_irq_pa; assign c_irq_ready = irq_ready;
        assign c_irs_v = irs_v; assign c_irs_chunk = irs_chunk; assign c_irs_d = irs_d;
        assign c_iinv_v = 0; assign c_iinv_pa = 0;
        assign sn_ready = sn_v; assign sn_done = sn_v;
    end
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
`ifdef PENTIUM_II
    assign dual_mmx = dut.iss[0].v && dut.iss[0].u.op == X_MMX &&
                      dut.iss[1].v && dut.iss[1].u.op == X_MMX;
`else
    assign dual_mmx = 0;
`endif
endmodule
