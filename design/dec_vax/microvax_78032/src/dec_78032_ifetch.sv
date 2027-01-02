// DEC MicroVAX 78032 (DC333) 8-Byte Instruction Prefetch Buffer
// Matches DC333 I-buffer architecture: unaligned peek up to 4 bytes, byte pop,
// branch/exception flush, and deferred speculative prefetch fault delivery.

module dec_78032_ifetch (
    input  logic        clk,
    input  logic        rst_n,

    // Control (flush on branch/exception/context switch)
    input  logic        flush,
    input  logic [31:0] flush_va,

    // Consumer side (decode/specifier FSM)
    input  logic        pop_en,
    input  logic [2:0]  pop_len,         // 1..4 bytes
    output logic [31:0] peek_data,       // little-endian bytes starting at head
    output logic [3:0]  avail_bytes,     // 0..8 bytes currently valid
    output logic [31:0] head_va,
    output logic        fault_pending,   // asserted ONLY when avail_bytes == 0
    output logic        fault_is_acv,
    output logic [2:0]  fault_param,
    output logic [31:0] fault_va,

    // Producer side (CPU virtual fetch port)
    output logic        req_valid,
    output logic [31:0] req_va,
    input  logic        req_ready,
    input  logic        resp_valid,
    input  logic [31:0] resp_data,
    input  logic [2:0]  resp_nbytes,     // 1..4 bytes returned
    input  logic        resp_fault,
    input  logic        resp_fault_is_acv,
    input  logic [2:0]  resp_fault_param
);
    logic [7:0]  buf_mem [0:7];
    logic [3:0]  count;
    logic [31:0] fetch_va;
    logic        in_flight;
    logic        hold_fault;
    logic        hold_acv;
    logic [2:0]  hold_param;
    logic [31:0] hold_va;
    logic        discard_resp;

    always_comb begin
        avail_bytes = count;
        peek_data   = {buf_mem[3], buf_mem[2], buf_mem[1], buf_mem[0]};
        // Issue fetch when fewer than 5 bytes buffered, no fault held, and not busy
        req_valid   = (!flush) && (!in_flight) && (!hold_fault) && (count <= 4'd4);
        req_va      = fetch_va;
        // Surface speculative prefetch fault only after all earlier valid bytes are consumed
        fault_pending = hold_fault && (count == 4'd0);
        fault_is_acv  = hold_acv;
        fault_param   = hold_param;
        fault_va      = hold_va;
    end

    logic [3:0] pop_eff;
    logic [3:0] base_cnt;
    logic [7:0] shifted [0:7];
    logic [3:0] next_cnt;
    logic [3:0] add_n;
    logic       accept_resp;
    logic       accept_req;

    always_comb begin
        pop_eff     = (pop_en && !flush) ? {1'b0, pop_len} : 4'd0;
        base_cnt    = (count >= pop_eff) ? (count - pop_eff) : 4'd0;
        accept_resp = resp_valid && in_flight && !discard_resp && !flush;
        accept_req  = req_valid && req_ready;
        add_n       = (accept_resp && !resp_fault) ? {1'b0, resp_nbytes} : 4'd0;
        next_cnt    = base_cnt + add_n;

        for (int k = 0; k < 8; k = k + 1) begin
            if ((k + int'(pop_eff)) < 8) shifted[k] = buf_mem[k + int'(pop_eff)];
            else                         shifted[k] = 8'd0;
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (int k = 0; k < 8; k = k + 1) buf_mem[k] <= 8'd0;
            count        <= 4'd0;
            head_va      <= 32'd0;
            fetch_va     <= 32'd0;
            in_flight    <= 1'b0;
            hold_fault   <= 1'b0;
            hold_acv     <= 1'b0;
            hold_param   <= 3'd0;
            hold_va      <= 32'd0;
            discard_resp <= 1'b0;
        end else if (flush) begin
            for (int k = 0; k < 8; k = k + 1) buf_mem[k] <= 8'd0;
            count        <= 4'd0;
            head_va      <= flush_va;
            fetch_va     <= flush_va;
            hold_fault   <= 1'b0;
            hold_acv     <= 1'b0;
            hold_param   <= 3'd0;
            hold_va      <= 32'd0;
            if (in_flight && !resp_valid) begin
                discard_resp <= 1'b1;
            end else begin
                in_flight    <= 1'b0;
                discard_resp <= 1'b0;
            end
        end else begin
            // Shift out popped bytes
            for (int k = 0; k < 8; k = k + 1) buf_mem[k] <= shifted[k];
            if (pop_en) head_va <= head_va + {29'd0, pop_len};

            // Track fetch response
            if (resp_valid && in_flight) begin
                in_flight    <= 1'b0;
                discard_resp <= 1'b0;
                if (!discard_resp) begin
                    if (resp_fault) begin
                        hold_fault <= 1'b1;
                        hold_acv   <= resp_fault_is_acv;
                        hold_param <= resp_fault_param;
                        hold_va    <= fetch_va;
                    end else begin
                        if (resp_nbytes >= 3'd1) buf_mem[base_cnt[2:0]]          <= resp_data[7:0];
                        if (resp_nbytes >= 3'd2) buf_mem[base_cnt[2:0] + 3'd1]   <= resp_data[15:8];
                        if (resp_nbytes >= 3'd3) buf_mem[base_cnt[2:0] + 3'd2]   <= resp_data[23:16];
                        if (resp_nbytes >= 3'd4) buf_mem[base_cnt[2:0] + 3'd3]   <= resp_data[31:24];
                        fetch_va <= fetch_va + {29'd0, resp_nbytes};
                    end
                end
            end else if (accept_req) begin
                in_flight <= 1'b1;
            end

            count <= next_cnt;
        end
    end

`ifdef FORMAL
    logic past_valid;
    initial past_valid = 1'b0;
    always_ff @(posedge clk) past_valid <= 1'b1;

    always_ff @(posedge clk) begin
        if (past_valid && rst_n) begin
            assert(count <= 4'd8);
            if (in_flight && !discard_resp) assert(count <= 4'd4);
            if (fault_pending) assert(count == 4'd0);
            if (req_valid) assert(count <= 4'd4 && !in_flight && !hold_fault);
        end
        if (past_valid && $past(rst_n) && $past(flush)) begin
            assert(count == 4'd0);
            assert(head_va == $past(flush_va));
            assert(!hold_fault);
        end
    end
`endif

endmodule
