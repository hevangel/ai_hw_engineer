// The core with its retirement trace, for lockstep.cpp
module tb_core
    import p6_pkg::*;
#(parameter bit BP = 1, parameter int DECODERS = 3, parameter bit INORDER = 0, parameter int MSHR = 4, parameter bit FORWARD = 1) (
    input  logic          clk, rst_n,
    input  logic          mode32,
    input  logic [31:0]   base, rst_eip,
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
    output logic              t_df
);
    sys_t sys;
    always_comb begin
        sys = '0; sys.cs32 = mode32; sys.ss32 = mode32; sys.efl = 32'h2;
        for (int i = 0; i < 6; i++) sys.base[i] = base;
        // Different segments in 16-bit programs, as lockstep.cpp sets them
        if (!mode32) begin sys.base[0] = base + 32'h100; sys.base[2] = base + 32'h200; sys.base[4] = base + 32'h300; sys.base[5] = base + 32'h400; end
    end
    logic sn_hit;
    p6_core #(.BP(BP), .DECODERS(DECODERS), .INORDER(INORDER), .MSHR(MSHR), .FORWARD(FORWARD)) dut (.*, .rq_pa(rq_pa[35:3]), .ev_pa(ev_pa[35:5]), .irq_pa(irq_pa[35:3]),
        .sn_pa(sn_pa[35:5]), .rs_shared(1'b0));
    assign rq_pa[2:0] = 0; assign ev_pa[4:0] = 0; assign irq_pa[2:0] = 0;
    assign sb_empty = dut.u_mob.sb_empty; assign t_df = dut.df;
    always_comb for (int i = 0; i < 3; i++) begin
        t_v[i] = dut.rt_v[i]; t_bad[i] = dut.u_ooo.u_rob.rob[dut.rt_tag[i]].bad; t_end[i] = dut.rt_u[i].last || t_bad[i];
        t_br[i] = dut.rt_u[i].br;
        t_dv[i] = dut.rt_u[i].d.v && dut.rt_u[i].d.r < 8; t_r[i] = dut.rt_u[i].d.r; t_hi[i] = dut.rt_u[i].d.hi; t_sz[i] = dut.rt_u[i].d.sz;
        t_fw[i] = dut.rt_u[i].fw; t_f[i] = dut.u_ooo.u_rob.rob[dut.rt_tag[i]].f; t_d[i] = dut.u_ooo.u_rob.rob[dut.rt_tag[i]].d[31:0];
        t_eip[i] = dut.rt_u[i].eip;
    end
endmodule
