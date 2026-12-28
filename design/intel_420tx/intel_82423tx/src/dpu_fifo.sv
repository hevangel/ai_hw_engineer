`timescale 1ns/1ps
// A four-entry first-in, first-out buffer of the 82423TX. A push into a full
// buffer and a pop from an empty one are ignored; a push and a pop in one
// clock both happen, also when full.
module dpu_fifo #(
    parameter int WIDTH = 36
) (
    input  wire logic             clk,
    input  wire logic             rst_n,
    input  wire logic             clear,
    input  wire logic             push,
    input  wire logic             pop,
    input  wire logic [WIDTH-1:0] wdata,
    output logic [WIDTH-1:0]      head
);
    logic [3:0][WIDTH-1:0] data_q;
    logic [1:0]            rd_q, wr_q;
    logic [2:0]            count_q;
    logic                  take, give;

    assign take = pop && count_q != 3'd0;
    assign give = push && (count_q != 3'd4 || take);
    assign head = data_q[rd_q];

    always_ff @(posedge clk) begin
        if (!rst_n || clear) begin
            rd_q <= '0; wr_q <= '0; count_q <= '0;
        end else begin
            if (give) wr_q <= wr_q + 2'd1;
            if (take) rd_q <= rd_q + 2'd1;
            count_q <= count_q + 3'(give) - 3'(take);
        end
        if (!rst_n) data_q <= '0;
        else if (give && !clear) data_q[wr_q] <= wdata;
    end

`ifdef FORMAL
    logic f_past = 1'b0;
    always_ff @(posedge clk) f_past <= rst_n;
    initial assume (!rst_n);

    // Follow one entry: f_ahead counts the entries in front of it.
    (* anyconst *) logic [WIDTH-1:0] f_word;
    (* anyseq *) logic f_pick;
    logic       f_live;
    logic [2:0] f_ahead;

    always_ff @(posedge clk) begin
        if (!rst_n || clear) f_live <= 1'b0;
        else begin
            if (!f_live && f_pick && give && wdata == f_word) begin
                f_live <= 1'b1;
                f_ahead <= count_q - 3'(take);
            end else if (f_live && take) begin
                if (f_ahead == 3'd0) f_live <= 1'b0;
                else f_ahead <= f_ahead - 3'd1;
            end
        end
    end

    always_comb if (rst_n) begin
        assert (count_q <= 3'd4);
        assert (2'(wr_q - rd_q) == count_q[1:0]);
        if (f_live) begin
            assert (f_ahead < count_q);
            assert (data_q[2'(rd_q + f_ahead[1:0])] == f_word);
            if (f_ahead == 3'd0) assert (head == f_word);
        end
    end

    always_ff @(posedge clk) if (f_past && rst_n) begin
        cover (count_q == 3'd4 && push && pop);
        cover (f_live && f_ahead == 3'd3);
        cover ($past(f_live && take && f_ahead == 3'd0));
    end
`endif
endmodule
