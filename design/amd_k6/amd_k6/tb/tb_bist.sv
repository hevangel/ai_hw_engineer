// The self-test with the arrays that it tests, for tb/bist.cpp, which makes bits of them stick
module tb_bist
    import k6_pkg::*;
(
    input  logic       clk, rst_n,
    output logic       done,
    output logic [6:0] result
);
    bist_t      t;
    logic [6:0] bad;
    k6_bist #(.CLOCKS(60000)) bist (.clk, .rst_n, .off(1'b0), .t, .bad, .done, .result);
    k6_icache icache (.clk, .rst_n, .f_a(27'd0), .f_use(1'b0), .f_hit(), .f_data(), .f_pre(), .m_a(27'd0), .m_hit(), .m_sect(),
        .m_inv(1'b0), .m_put(1'b0), .m_data('0), .m_pre('0), .clear(1'b0), .t, .t_bad(bad[2:0]));
    k6_dcache dcache (.clk, .rst_n, .l_a(29'd0), .l_hit(), .l_data(), .s_a(29'd0), .s_state(), .s_sect(), .s_we(1'b0), .s_be('0),
        .s_data('0), .s_new(INV), .m_a(27'd0), .m_vic(1'b0), .m_idx(1'b0), .m_vl(1'b0), .m_ix('0), .m_state(), .m_sect(), .m_adr(),
        .m_line(), .m_set(1'b0), .m_put(1'b0), .m_new(INV), .m_data('0), .clear(1'b0), .t, .t_bad(bad[4:3]));
    k6_tlb #(.SETS(64), .WAYS(1), .SEL(5)) itlb (.clk, .rst_n, .use_v(1'b0), .la(20'd0), .hit(), .ent(), .fill_v(1'b0), .fill_la('0),
        .fill_ent('0), .fill_g(1'b0), .keep(1'b0), .flush(1'b0), .inv_v(1'b0), .inv_la('0), .t, .t_bad(bad[5]));
    k6_tlb #(.SETS(64), .WAYS(2), .SEL(6)) dtlb (.clk, .rst_n, .use_v(1'b0), .la(20'd0), .hit(), .ent(), .fill_v(1'b0), .fill_la('0),
        .fill_ent('0), .fill_g(1'b0), .keep(1'b0), .flush(1'b0), .inv_v(1'b0), .inv_la('0), .t, .t_bad(bad[6]));
endmodule
