// Cyrix 5x86 instruction buffer: 48 bytes, filled 16 at a time from a cache
// hit. With PCR0.LOOP_EN a near branch into bytes still held reuses them.
//
// The buffer is addressed by linear address: bytes [start, tail) are held and
// head is the next byte to decode.
module cyrix_cx5x86_prefetch #(
    // Sizes in bytes, powers of two except HOLD. Formal checks use a smaller
    // buffer with the same logic.
    parameter int LINE = 16,
    parameter int STORE = 64,
    parameter int HOLD = 48
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         enable,
    input  logic         redirect,           // from execute; overrides predict
    input  logic [31:0]  redirect_addr,
    input  logic         near_redirect,      // the redirect stays in this code segment
    input  logic         predict,            // from decode
    input  logic [31:0]  predict_addr,
    input  logic         loop_enable,
    output logic         reused,
    input  logic         store_valid,        // watched for writes into held code
    input  logic [31:0]  store_addr,
    input  logic [4:0]   consume,
    output logic [5:0]   queued_bytes,
    output logic [127:0] window,
    output logic         fetch_valid,
    output logic [31:0]  fetch_addr,
    input  logic         fetch_ready,
    input  logic         fetch_fault, fetch_fault_present,
    output logic         fetch_blocked, blocked_present,
    input  logic [31:0]  fetch_rdata,
    input  logic         line_valid,
    input  logic [8*LINE-1:0] line
);
    localparam int AT = $clog2(STORE);
    localparam int IN_LINE = $clog2(LINE);
    logic [7:0] bytes [STORE];
    logic [31:0] head, tail, start, held_addr;
    logic pending, discard, modified;
    logic accepted, append, whole_line, jump, reuse;
    logic [4:0] append_count;
    logic [31:0] jump_addr, new_tail;

    assign queued_bytes = 6'(tail - head);
    assign fetch_valid = pending || (enable && !fetch_blocked && queued_bytes <= 6'(HOLD - 4));
    assign fetch_addr = pending ? held_addr : {tail[31:2], 2'b00};
    assign accepted = fetch_valid && fetch_ready;

    assign jump = redirect || predict;
    assign jump_addr = redirect ? redirect_addr : predict_addr;
    // ASSUMPTION P1: a write into the held bytes forbids reuse until the buffer
    // is next refilled from empty.
    assign reuse = jump && (!redirect || near_redirect) && loop_enable && !modified &&
                   jump_addr - start < tail - start;
    assign reused = reuse;

    // A reused target moves head back, so a fetch that was already under way may
    // no longer fit; it is dropped and made again later. Nothing is appended in
    // the clock of a jump.
    assign append = accepted && !fetch_fault && !jump && !(pending && discard) && queued_bytes <= 6'(HOLD - 4);
    // The rest of the line arrives at once when there is room for it.
    assign whole_line = line_valid && queued_bytes <= 6'(HOLD - LINE);
    assign append_count = !append ? 5'd0 : whole_line ? 5'(5'(LINE) - 5'(tail[IN_LINE-1:0]))
                                                      : 5'(3'd4 - {1'b0, tail[1:0]});
    assign new_tail = tail + 32'(append_count);

    always_comb begin
        for (int i = 0; i < 16; i++)
            window[8*i +: 8] = bytes[AT'(head[AT-1:0] + AT'(i))];
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            head <= 32'hffff_fff0;
            tail <= 32'hffff_fff0;
            start <= 32'hffff_fff0;
            held_addr <= '0;
            pending <= 1'b0;
            discard <= 1'b0;
            modified <= 1'b0;
            fetch_blocked <= 1'b0;
            blocked_present <= 1'b0;
        end else begin
            pending <= fetch_valid && !fetch_ready;
            if (!pending && fetch_valid && !fetch_ready) held_addr <= fetch_addr;
            if (accepted) discard <= 1'b0;
            if (store_valid && store_addr + 32'd3 - start < tail - start + 32'd3) modified <= 1'b1;

            if (accepted && fetch_fault && !(pending && discard)) begin
                fetch_blocked <= 1'b1;
                blocked_present <= fetch_fault_present;
            end
            if (append) begin
                for (int i = 0; i < 16; i++)
                    if (5'(i) < append_count)
                        bytes[AT'(tail[AT-1:0] + AT'(i))] <=
                            whole_line ? line[{IN_LINE'(tail[IN_LINE-1:0] + IN_LINE'(i)), 3'b0} +: 8]
                                       : fetch_rdata[{2'(tail[1:0] + 2'(i)), 3'b0} +: 8];
                tail <= new_tail;
                if (new_tail - start > 32'(HOLD)) start <= new_tail - 32'(HOLD);
            end
            if (jump && !reuse) begin
                fetch_blocked <= 1'b0;
                head <= jump_addr;
                tail <= jump_addr;
                start <= jump_addr;
                modified <= 1'b0;
                discard <= fetch_valid && !fetch_ready;
            end else head <= reuse ? jump_addr : head + 32'(consume);
        end
    end
endmodule
