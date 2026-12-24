// Socket 7 adapter against an unconstrained processor and northbridge: BRDY#
// and BOFF# are one clock long and exclusive, a burst has four transfers, and
// EADS# only comes while AHOLD keeps the processor off the address bus.
module amd640_socket7_props (input logic clk);
    (* anyseq *) logic        ads_n, m_io_n, d_c_n, w_r_n, cache_n;
    (* anyseq *) logic [31:3] a;
    (* anyseq *) logic [7:0]  be_n, int_vector;
    (* anyseq *) logic [63:0] d_i, host_rdata;
    (* anyseq *) logic        host_ack, host_boff, dec_cacheable, dec_wp, snoop_valid;
    (* anyseq *) logic        snoop_inv, hitm_n;
    (* anyseq *) logic [31:5] snoop_addr;
    logic        rst_n = 1'b0, past = 1'b0;
    logic        brdy_n, ken_n, wb_wt_n, boff_n, ahold, eads_n, inv, inta_n;
    logic        host_req, host_io, host_we, snoop_done, host_boff_req;
    logic [63:0] d_o, host_wdata;
    logic [31:5] a_snoop;
    logic [31:3] host_addr;
    logic [7:0]  host_be;
    amd640_socket7 dut (.clk, .rst_n, .ads_n, .m_io_n, .d_c_n, .w_r_n,
        .cache_n, .a, .be_n, .d_i, .d_o, .brdy_n, .ken_n, .wb_wt_n, .boff_n,
        .ahold, .eads_n, .inv, .hitm_n, .a_snoop, .inta_n, .int_vector, .host_req,
        .host_io, .host_we, .host_addr, .host_be, .host_wdata, .host_ack,
        .host_boff, .host_rdata, .dec_cacheable, .dec_wp, .snoop_valid,
        .snoop_inv, .snoop_addr, .snoop_done, .host_boff_req);
    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        if (past) begin
            assert (brdy_n || boff_n);
            if (!$past(brdy_n)) assert (brdy_n);
            if (!ken_n) assert (!brdy_n);
            if (!eads_n) assert (ahold && $past(ahold) && $past(ahold, 2));
            if (ahold && $past(ahold)) assert ($stable(a_snoop));
            if (snoop_done) assert ($past(hitm_n) && !ahold);
            if (host_boff_req) assert (ahold && !hitm_n);
        end
        cover (past && !brdy_n && host_addr[4:3] == 2'd3);
        cover (past && !eads_n);
        cover (past && !boff_n);
        cover (past && !inta_n);
        cover (past && host_boff_req);
        cover (past && snoop_done);
    end
endmodule
