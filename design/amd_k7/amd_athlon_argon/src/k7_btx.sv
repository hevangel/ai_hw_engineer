// Packets of four transfers to the system, and the pins of the data that go out (specification 5.1).
module k7_btx
    import k7_pkg::*;
(
    input  logic              clk, rst_n, clear,
    input  logic              tick,
    // What waits: the oldest answer to a probe, a command
    input  logic              r_v,
    input  resp_t             r,
    input  logic              r_more,           // more answers behind it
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
                // An answer says what has been sent so far (VS, MS): no command overtakes one
                if (k_v && !(r_v && r_more)) begin pk = k; k_take = first; end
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
`ifdef FORMAL
    // What a packet has. `f_`: all four transfers as they leave
    logic past, f_on;
    initial past = 1'b0;
    initial f_on = 1'b0;
    always_ff @(posedge clk) f_on <= 1'b1;
    xfer_t      f_x;                            // the transfer that was due
    logic       f_tick, f_clk;
    always_ff @(posedge clk) begin
        past <= rst_n && !clear;
        f_tick <= tick; f_clk <= saddoutclk_n; f_x <= first ? pk[0] : now[n];
    end
    always_comb begin
        assume (rst_n == f_on);
        if (past) begin
            if (f_tick) assert (saddout_n == ~f_x && saddoutclk_n == !f_clk);
            else assert (saddoutclk_n == f_clk);
        end
        if (f_on) assert (sdataoutclk_n == {4{saddoutclk_n}});
        if (r_take || k_take) assert (first && started);
        if (k_take && r_v) assert (r_take && !r_more);          // no answer waits longer than a command
        // Each answer in one packet: a probe response, or M1 with a command that is none, and only for a miss
        if (first) begin
            assert (r_take == (pk[0][13:9] == BC_RESP || pk[0][14]) || (k_take && k[0][14]) || (k_take && k[0][13:9] == BC_RESP));
            if (pk[0][13:9] == BC_RESP && !k_take) assert (r_take && !r.miss && !pk[0][14]);
            if (r_take && r.miss) assert (pk[0][14]);
            if (k_take) assert (k_v && {1'b1, pk[0][13:2]} == {1'b1, k[0][13:2]} && pk[3:1] == k[3:1]);
            if (started) assert (pk[0][13:9] != BC_NOP || k_take);
            else assert (pk == '0);
        end
    end
    (* keep *) logic cov;
    assign cov = past && r_take && k_take && r.miss;
`endif
endmodule
