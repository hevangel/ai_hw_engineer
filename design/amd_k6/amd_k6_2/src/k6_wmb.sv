// The write merge buffer of Model 8/[F:8] (DS2 ch. 8): one quadword that collects writes to a write-combining range on
// their way from the store path to the memory control. It also applies EWBEC: which writes wait for each other.
//
// ASSUMPTION A212: it is written out when it is full, when the store path has something else for the bus, before
// reads and page walks that could see its bytes, and 16 clocks after the last write to it.
module k6_wmb
    import k6_pkg::*;
(
    input  logic          clk, rst_n,
    input  logic [63:0]   uwccr,
    input  logic [1:0]    ewbec,                // GEWBED, SEWBED
    input  logic          uncached,             // CR0.CD or TR12.CI
    // From the second stage of store commitment
    input  logic          s_req,
    input  logic [28:0]   s_a,
    input  logic [7:0]    s_be,
    input  logic [63:0]   s_data,
    input  logic          s_pcd, s_pwt, s_nofill, s_ms, s_last,
    input  mesi_t         s_state,
    input  logic          s_sect,
    output logic          s_done, s_wb, s_denied,
    input  logic          c2_v,                 // a store is there
    // To the memory control
    output logic          m_req,
    output logic [28:0]   m_a,
    output logic [7:0]    m_be,
    output logic [63:0]   m_data,
    output logic          m_pcd, m_pwt, m_nofill, m_ms, m_last,
    output mesi_t         m_state,
    output logic          m_sect,
    output logic          m_whole,              // one cycle, whatever the byte enables are
    output logic          m_weak,               // later writes need not wait for it
    input  logic          m_done, m_wb, m_denied,
    input  logic          held,                 // within a locked sequence
    // Reads that the memory control is asked for
    input  logic          l_req, l_plain,       // l_plain: of memory, not with LOCK#, cacheable for its page
    input  logic [28:0]   l_a,
    output logic          l_go,
    input  logic          c_req, c_plain, c_busy,
    input  logic [28:0]   c_a,
    output logic          c_go,
    input  logic          w_req,
    output logic          w_go,
    // Order
    input  logic          ordered, ordered_s,   // of the bus unit: no write is under way; none that counts for SEWBED
    output logic          ordered_c,            // a write to an exclusive or modified line may go on
    output logic          empty
);
    logic        v, leave;                      // it holds something; it has to go
    logic [28:0] a;
    logic [7:0]  be;
    logic [63:0] data;
    logic        pcd, pwt;
    logic [4:0]  age;
    logic [1:0]  kind;
    logic        merge, take, out;
    assign kind  = mem_kind(uwccr, s_a[28:14]);
    assign merge = kind[0] && !s_ms && !held && s_state == INV;
    // `out`: the memory control is asked to write it. It must not change from then on
    assign out   = v && leave;
    // Code on its way from the bus is old if a store hits it. The fetch unit sees that only while the store is in
    // the store path, so the store stays there until the read has ended. No read of its line begins meanwhile
    assign take  = s_req && merge && !c_busy && (!v || (a == s_a && !leave));
    assign empty = !v;

    // Whatever the store path has goes only when the buffer is empty, so nothing overtakes it
    assign m_req    = v ? leave : s_req && !merge;
    assign {m_a, m_be, m_data, m_pcd, m_pwt} = v ? {a, be, data, pcd, pwt} : {s_a, s_be, s_data, s_pcd, s_pwt};
    assign {m_nofill, m_ms, m_last, m_sect}  = v ? 4'b1010 : {s_nofill, s_ms, s_last, s_sect};
    assign m_state  = v ? INV : s_state;
    assign m_whole  = v;
    assign m_weak   = v || (kind != 2'b00 && !s_ms);
    assign s_done   = take || (!v && m_done);
    assign s_wb     = m_wb;
    assign s_denied = !v && m_denied;

    // A line fill cannot see its bytes: ranges are not cached. Everything else waits
    function automatic logic fills(logic plain, logic [28:0] x);
        return plain && !uncached && mem_kind(uwccr, x[28:14]) == 2'b00;
    endfunction
    assign l_go = !v || fills(l_plain, l_a);
    assign c_go = !v || fills(c_plain, c_a);
    assign w_go = !v;

    always_comb case (ewbec) inside
        2'b1?:   ordered_c = 1'b1;
        2'b01:   ordered_c = ordered_s;
        default: ordered_c = ordered && !v;
    endcase

    always_ff @(posedge clk) begin
        if (take) begin
            v     <= 1'b1;
            a     <= s_a;
            {pcd, pwt} <= {s_pcd, s_pwt};
            be    <= (v ? be : 8'd0) | s_be;
            for (int i = 0; i < 8; i++) if (s_be[i]) data[8 * i +: 8] <= s_data[8 * i +: 8];
        end
        age   <= take || !v ? 5'd0 : age + 5'(!age[4]);
        leave <= v && (leave || (take ? (be | s_be) == 8'hff : be == 8'hff || age[4] || (s_req && !merge) ||
            (s_req && a != s_a) || (c2_v && !s_req && ewbec == 2'b00) || (l_req && !l_go) || (c_req && !c_go) || w_req));
        if (out && m_done) {v, leave} <= 2'b00;
        if (!rst_n) begin
            {v, leave} <= 2'b00;
            age <= 5'd0;
        end
    end

`ifdef FORMAL
    // One byte of memory, any one: what the store path handed over reaches the memory control once, with its value
    (* anyconst *) logic [28:0] f_a;
    (* anyconst *) logic [2:0]  f_b;
    logic       f_init = 1'b1, f_v, f_out;
    logic [7:0] f_d;
    logic [100:0] f_req;
    logic [4:0] f_age;                          // clocks since the last store
    always_ff @(posedge clk) begin
        f_init <= 1'b0;
        if (out && m_done && a == f_a && be[f_b]) f_v <= 1'b0;
        if (take && s_a == f_a && s_be[f_b]) begin
            f_v <= 1'b1;
            f_d <= s_data[8 * f_b +: 8];
        end
        f_out <= rst_n && out && !m_done;
        f_req <= {m_a, m_be, m_data};
        f_age <= !rst_n || take || !v ? 5'd0 : f_age + 5'(f_age != 5'd31);
        if (!rst_n) f_v <= 1'b0;
    end
    logic [63:0] f_uwccr;
    always_ff @(posedge clk) f_uwccr <= uwccr;
    always_comb begin
        assume (rst_n == !f_init);
        assume (!m_done || m_req);
        assume (f_init || !v || uwccr == f_uwccr);      // WRMSR waits until no store is on its way
        if (rst_n) begin
            assert (f_v == (v && a == f_a && be[f_b]));
            assert (!f_v || data[8 * f_b +: 8] == f_d);
            // A request to the memory control does not change until it is done
            assert (!f_out || (out && m_req && f_req == {m_a, m_be, m_data}));
            // Nothing from the store path overtakes the buffer, and nothing that is merged goes the other way too
            assert (!(s_done && !take) || (!v && m_done));
            assert (!(take && m_req) || v);
            assert (!(take && out));
            // What it holds is memory of a write-combining range alone, so no line fill that passes can have its bytes
            assert (!v || mem_kind(uwccr, a[28:14]) == 2'b01);
            assert (!(v && l_req && l_go) || l_a[28:2] != a[28:2]);
            assert (!(v && c_req && c_go) || c_a[28:2] != a[28:2]);
            assert (!(v && w_req && w_go));
            // Strict order: no write to the cache before the buffer is empty. A212: 16 clocks at most without a store
            assert (ewbec != 2'b00 || !ordered_c || (!v && ordered));
            assert (f_age == age || (age[4] && f_age > 5'd16));
            assert (!v || f_age <= 5'd16 || leave);
        end
    end
    (* keep *) logic cov;                                  // two stores fill it, it goes out, and another one follows
    logic [1:0] f_n;
    always_ff @(posedge clk) f_n <= !rst_n ? 2'd0 : take && v ? 2'd1 : f_n == 2'd1 && out && m_done && be == 8'hff ? 2'd2 : f_n;
    assign cov = f_n == 2'd2 && take;
`endif
endmodule
