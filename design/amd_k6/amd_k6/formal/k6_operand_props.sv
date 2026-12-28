// The operand bus delivers, for each needed byte, the value of the youngest older
// operation that writes it, or the register file if there is none. This top
// describes that byte by byte and compares, for any contents of the scheduler.
module k6_operand_props
    import k6_pkg::*;
(
    input logic              clk,
    input logic [4:0]        at,         // position of the reader
    input logic [4:0]        src,
    input logic [2:0]        bm,
    input logic [23:0][4:0]  dst,
    input logic [23:0][2:0]  dbm,
    input logic [23:0]       have, near,
    input logic [23:0][31:0] val,
    input logic [31:0]       regval
);
    logic        ready, stay;
    logic [31:0] data;
    logic [23:0] older;
    always_comb
        for (int i = 0; i < 24; i++) older[i] = i > int'(at);
    k6_operand dut (.*);

    logic [2:0]       from_reg, there;
    logic [2:0][4:0]  who;
    logic [2:0][15:0] want, got;
    always_comb
        for (int b = 0; b < 3; b++) begin
            logic [31:0] v;
            from_reg[b] = 1'b1;
            who[b]      = 5'd31;
            for (int i = 0; i < 24; i++)
                if (from_reg[b] && i > int'(at) && dst[i] == src && dbm[i][b]) begin
                    from_reg[b] = 1'b0;
                    who[b]      = 5'(i);
                end
            v        = from_reg[b] ? regval : val[who[b]];
            there[b] = from_reg[b] || have[who[b]];
            want[b]  = b == 2 ? v[31:16] : b == 1 ? {8'd0, v[15:8]} : {8'd0, v[7:0]};
            got[b]   = b == 2 ? data[31:16] : b == 1 ? {8'd0, data[15:8]} : {8'd0, data[7:0]};
        end

    always_ff @(posedge clk) begin
        for (int b = 0; b < 3; b++) if (ready && bm[b]) begin
            assert (there[b]);
            assert (want[b] == got[b]);
        end
        // It does not wait without a reason
        if (bm == 3'b111 && from_reg == 3'b111) assert (ready);
        if (bm != 3'd0 && who[0] == who[1] && who[1] == who[2] && there == 3'b111) assert (ready);
    end
    (* keep *) logic cov;                           // must be reachable
    assign cov = ready && bm == 3'b011 && from_reg == 3'b100 && at == 5'd2 && who[0] == 5'd20;
endmodule
