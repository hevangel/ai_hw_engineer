// Formal property wrapper for DEC CVAX 78034 12-byte prefetch queue (dec_78034_ifetch)
module dec_78034_ifetch_props (
    input logic        clk,
    input logic        rst_n,
    input logic        flush,
    input logic [31:0] flush_va,
    input logic        pop_en,
    input logic [2:0]  pop_len,
    input logic        req_ready,
    input logic        resp_valid,
    input logic [31:0] resp_data,
    input logic [2:0]  resp_nbytes,
    input logic        resp_fault,
    input logic        resp_fault_is_acv,
    input logic [2:0]  resp_fault_param
);
    logic [31:0] peek_data;
    logic [3:0]  avail_bytes;
    logic [31:0] head_va;
    logic        fault_pending;
    logic        fault_is_acv;
    logic [2:0]  fault_param;
    logic [31:0] fault_va;
    logic        req_valid;
    logic [31:0] req_va;

    dec_78034_ifetch dut (
        .clk              (clk),
        .rst_n            (rst_n),
        .flush            (flush),
        .flush_va         (flush_va),
        .pop_en           (pop_en),
        .pop_len          (pop_len),
        .peek_data        (peek_data),
        .avail_bytes      (avail_bytes),
        .head_va          (head_va),
        .fault_pending    (fault_pending),
        .fault_is_acv     (fault_is_acv),
        .fault_param      (fault_param),
        .fault_va         (fault_va),
        .req_valid        (req_valid),
        .req_va           (req_va),
        .req_ready        (req_ready),
        .resp_valid       (resp_valid),
        .resp_data        (resp_data),
        .resp_nbytes      (resp_nbytes),
        .resp_fault       (resp_fault),
        .resp_fault_is_acv(resp_fault_is_acv),
        .resp_fault_param (resp_fault_param)
    );

`ifdef FORMAL
    logic [1:0] cyc;
    initial cyc = 2'd0;
    always_ff @(posedge clk) begin
        if (cyc != 2'd3) cyc <= cyc + 2'd1;
    end

    always_comb begin
        if (cyc == 2'd0) assume(!rst_n);
        else             assume(rst_n);
        // Consumer/producer interface contract
        if (pop_en) begin
            assume(pop_len >= 3'd1 && pop_len <= 3'd4);
            assume({1'b0, pop_len} <= avail_bytes);
        end
        if (resp_valid) begin
            assume(resp_nbytes >= 3'd1 && resp_nbytes <= 3'd4);
        end
    end

    always_ff @(posedge clk) begin
        if (cyc >= 2'd2) begin
            // Invariant: fault only surfaced once queue is drained
            if (fault_pending) assert(avail_bytes == 4'd0);
            // Invariant: bounded 12-byte occupancy
            assert(avail_bytes <= 4'd12);
            // Cover key behaviors
            cover(avail_bytes == 4'd12);
            cover(fault_pending && fault_is_acv);
            cover(pop_en && pop_len == 3'd4);
            cover(flush && $past(req_valid));
            cover(resp_valid && resp_fault);
        end
    end
`endif
endmodule
