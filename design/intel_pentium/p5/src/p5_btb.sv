// Branch target buffer: 256 entries, 4 ways, 2-bit saturating history
// (Intel 241428-003 ch. 2). The entry is read with the linear address of the
// branch in D1. A taken branch that misses allocates in the strongly taken
// state; hits move the counter by one.
// ASSUMPTION: the replacement is round robin per set, and the tag uses the
// address of the first instruction byte.
module p5_btb (
    input  logic clk, rst_n, clear,
    input  logic [31:0] pc,
    output logic taken,
    output logic [31:0] target,
    input  logic upd, upd_taken,
    input  logic [31:0] upd_pc, upd_target
);
    logic [3:0] valid [64];
    logic [3:0][25:0] tag [64];
    logic [3:0][1:0] ctr [64];
    logic [3:0][31:0] tgt [64];
    logic [1:0] rr [64];
    logic [5:0] s, us;
    logic [25:0] t, ut;
    assign s = pc[7:2];
    assign us = upd_pc[7:2];
    assign t = {pc[31:8], pc[1:0]};
    assign ut = {upd_pc[31:8], upd_pc[1:0]};

    always_comb begin
        taken = 0;
        target = 0;
        for (int i = 0; i < 4; i++)
            if (valid[s][i] && tag[s][i] == t) begin
                taken = ctr[s][i][1];
                target = tgt[s][i];
            end
    end
    always_ff @(posedge clk) begin
        logic hit;
        hit = 0;
        if (!rst_n || clear) for (int i = 0; i < 64; i++) begin
            valid[i] <= 0;
            rr[i] <= 0;
        end else if (upd) begin
            for (int i = 0; i < 4; i++)
                if (valid[us][i] && tag[us][i] == ut) begin
                    hit = 1;
                    if (upd_taken) begin
                        if (ctr[us][i] != 3) ctr[us][i] <= ctr[us][i] + 2'd1;
                        tgt[us][i] <= upd_target;
                    end else if (ctr[us][i] != 0) ctr[us][i] <= ctr[us][i] - 2'd1;
                end
            if (!hit && upd_taken) begin
                valid[us][rr[us]] <= 1;
                tag[us][rr[us]] <= ut;
                ctr[us][rr[us]] <= 2'd3;
                tgt[us][rr[us]] <= upd_target;
                rr[us] <= rr[us] + 2'd1;
            end
        end
    end
endmodule
