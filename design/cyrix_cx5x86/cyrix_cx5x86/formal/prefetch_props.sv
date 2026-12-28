// The instruction buffer must always present the bytes that memory holds at
// the address decode expects, however it is filled, consumed and redirected.
module prefetch_props (input logic clk);
    (* anyconst *) logic [31:0] seed;
    (* anyseq *) logic enable, redirect, near_redirect, predict, loop_enable, fetch_ready, line_valid;
    (* anyseq *) logic [5:0] redirect_low, predict_low;
    // Jumps stay within one 64-byte window at the reset vector, which keeps the
    // address arithmetic small enough for the solver.
    logic [31:0] redirect_addr, predict_addr;
    assign redirect_addr = {26'h3ff_ffff, redirect_low};
    assign predict_addr = {26'h3ff_ffff, predict_low};
    (* anyseq *) logic [4:0] want;

    logic rst_n = 0;
    always @(posedge clk) rst_n <= 1'b1;

    // Every address holds a different byte pattern.
    function [7:0] memory_byte;
        input [31:0] a;
        memory_byte = a[7:0] ^ a[15:8] ^ seed[7:0];
    endfunction

    logic [5:0] queued_bytes;
    logic [127:0] window;
    logic [63:0] line;
    logic fetch_valid, fetch_blocked, blocked_present, reused;
    logic [31:0] fetch_addr, fetch_rdata, expected;
    logic [4:0] consume;

    // Decode takes no more than is queued and nothing while jumping.
    assign consume = redirect || predict || {1'b0, want} > queued_bytes ? 5'd0 : want;

    for (genvar i = 0; i < 4; i++) begin : word
        assign fetch_rdata[8*i +: 8] = memory_byte({fetch_addr[31:2], 2'(i)});
    end
    for (genvar i = 0; i < 8; i++) begin : whole
        assign line[8*i +: 8] = memory_byte({fetch_addr[31:3], 3'(i)});
    end

    // The same logic with an 8-byte line in a 16-byte buffer holding 12.
    cyrix_cx5x86_prefetch #(.LINE(8), .STORE(16), .HOLD(12)) dut (
        .clk, .rst_n, .enable, .redirect, .redirect_addr, .near_redirect, .predict, .predict_addr,
        .loop_enable, .reused, .store_valid(1'b0), .store_addr('0), .consume, .queued_bytes, .window,
        .fetch_valid, .fetch_addr, .fetch_ready, .fetch_fault(1'b0), .fetch_fault_present(1'b0),
        .fetch_blocked, .blocked_present, .fetch_rdata, .line_valid, .line
    );

    // `expected` is the address decode believes it is at.
    always @(posedge clk) begin
        if (!rst_n) expected <= 32'hffff_fff0;
        else if (redirect) expected <= redirect_addr;
        else if (predict) expected <= predict_addr;
        else expected <= expected + 32'(consume);
    end

    (* anyconst *) logic [3:0] lane;
    always @(*) begin
        if (rst_n) begin
            assert (queued_bytes <= 6'd12);
            if ({2'b0, lane} < queued_bytes) assert (window[8*lane +: 8] == memory_byte(expected + 32'(lane)));
        end
    end
endmodule
