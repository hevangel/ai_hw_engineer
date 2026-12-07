// 32-byte sequential instruction queue with one back-pressured fetch beat.
module intel_80486dx_prefetch (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         enable,
    input  logic         redirect,
    input  logic [31:0]  redirect_addr,
    input  logic [4:0]   consume,
    output logic [5:0]   queued_bytes,
    output logic [127:0] window,
    output logic         fetch_valid,
    output logic [31:0]  fetch_addr,
    input  logic         fetch_ready,
    input  logic         fetch_fault, fetch_fault_present,
    output logic         fetch_blocked, blocked_present,
    input  logic [31:0]  fetch_rdata
);
    logic [7:0] bytes [32];
    logic [4:0] head, tail;
    logic [31:0] next_addr, held_addr;
    logic [1:0] skip;
    logic pending, discard;
    logic accepted, append;
    logic [2:0] append_count;

    assign fetch_valid = pending || (enable && !fetch_blocked && queued_bytes <= 6'd28);
    assign fetch_addr = pending ? held_addr : next_addr;
    assign accepted = fetch_valid && fetch_ready;
    assign append = accepted && !fetch_fault && !redirect && !(pending && discard);
    assign append_count = append ? (3'd4 - {1'b0, skip}) : 3'd0;

    always_comb begin
        for (int i = 0; i < 16; i++)
            window[8*i +: 8] = bytes[head + 5'(i)];
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            queued_bytes <= '0;
            next_addr <= 32'hffff_fff0;
            held_addr <= '0;
            skip <= '0;
            head <= '0;
            tail <= '0;
            pending <= 1'b0;
            discard <= 1'b0;
            fetch_blocked <= 1'b0;
            blocked_present <= 1'b0;
        end else begin
            pending <= fetch_valid && !fetch_ready;
            if (!pending && fetch_valid && !fetch_ready)
                held_addr <= fetch_addr;
            if (accepted)
                discard <= 1'b0;

            if (accepted && fetch_fault && !(pending && discard)) begin
                fetch_blocked <= 1'b1;
                blocked_present <= fetch_fault_present;
            end
            if (redirect) begin
                fetch_blocked <= 1'b0;
                queued_bytes <= '0;
                next_addr <= {redirect_addr[31:2], 2'b00};
                skip <= redirect_addr[1:0];
                head <= '0;
                tail <= '0;
                discard <= fetch_valid && !fetch_ready;
            end else begin
                queued_bytes <= queued_bytes - {1'b0, consume} + {3'b0, append_count};
                head <= head + consume;
                if (append) begin
                    for (int lane = 0; lane < 4; lane++)
                        if (3'(lane) >= {1'b0, skip})
                            bytes[tail + 5'(lane) - {3'b0, skip}] <= fetch_rdata[8*lane +: 8];
                    tail <= tail + {2'b0, append_count};
                    next_addr <= next_addr + 32'd4;
                    skip <= '0;
                end
            end
        end
    end
endmodule
