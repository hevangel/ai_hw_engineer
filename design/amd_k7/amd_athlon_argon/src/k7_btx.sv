// Packets of four transfers to the system, and the pins of the data that go out (specification 5.1).
module k7_btx
    import k7_pkg::*;
(
    input  logic              clk, rst_n, clear,
    input  logic              tick,
    // What waits: the oldest answer to a probe, a command
    input  logic              r_v,
    input  resp_t             r,
    output logic              r_take,
    input  logic              k_v,
    input  xfer_t [3:0]       k,
    output logic              k_take,
    // Data, with their check bits
    input  logic              d_v,
    input  logic [63:0]       d,
    input  logic [7:0]        dc,
    // Pins. The clocks change together with the data; `sdata_oe`: the drivers are on
    output logic [14:2]       saddout_n,
    output logic              saddoutclk_n,
    output logic [63:0]       sdata_n,
    output logic [7:0]        scheck_n,
    output logic              sdata_oe,
    output logic [3:0]        sdataoutclk_n
);
    logic [1:0]        n;
    logic              started;                 // the first packet is NOP
    xfer_t [3:0]       pk, now;
    logic              first;
    always_comb begin
        first  = tick && n == 2'd0;
        pk     = '0;
        r_take = 1'b0; k_take = 1'b0;
        if (started) begin
            pk = packet(BC_NZNOP, '0, '0, '0);
            if (r_v && !r.miss) begin
                pk[0] = {1'b0, BC_RESP, r.status, r.dm, r.vs, r.vdb};
                pk[1] = {9'd0, r.ms, r.maf};
                pk[2] = '0; pk[3] = {1'b1, 12'd0};
                r_take = first;
            end else begin
                if (k_v) begin pk = k; k_take = first; end
                // The packets with M1 answer in the order of the probes, too
                if (r_v) begin pk[0][14] = 1'b1; r_take = first; end
            end
        end
    end
    always_ff @(posedge clk) begin
        if (tick) begin
            n <= n + 2'd1;
            if (n == 2'd3) started <= 1'b1;
            if (first) now <= pk;
            saddout_n     <= ~(first ? pk[0] : now[n]);
            saddoutclk_n  <= !saddoutclk_n;
            sdataoutclk_n <= ~sdataoutclk_n;
            sdata_oe      <= d_v;
            sdata_n       <= d_v ? ~d : '1;
            scheck_n      <= d_v ? ~dc : '1;
        end
        if (!rst_n || clear) begin
            n <= '0; started <= 1'b0; saddout_n <= '1; saddoutclk_n <= 1'b1; sdataoutclk_n <= '1; sdata_oe <= 1'b0; sdata_n <= '1; scheck_n <= '1;
        end
    end
endmodule
