// One of the nine operand buses of the scheduler: finds the youngest older
// operation that writes any needed byte of the register. If that one does not
// write all needed bytes, the operand waits until the register file has it.
module k6_operand
    import k6_pkg::*;
(
    input  logic [23:0]       older,     // entries older than the reader; 0 is the youngest
    input  logic [4:0]        src,
    input  logic [2:0]        bm,        // needed bytes; none for register t0 and immediates
    input  logic [23:0][4:0]  dst,
    input  logic [23:0][2:0]  dbm,
    input  logic [23:0]       have,      // the result exists in this clock
    input  logic [23:0]       near,      // it exists, or will without a new issue
    input  logic [23:0][31:0] val,
    input  logic [31:0]       regval,
    output logic              ready, stay,
    output logic [31:0]       data
);
    // The three do not share a block: `near` depends on what `ready` lets go
    logic [23:0] mine;
    always_comb
        for (int i = 0; i < 24; i++) mine[i] = older[i] && dst[i] == src && (dbm[i] & bm) != 3'd0;
    always_comb begin
        ready = 1'b1;
        for (int i = 23; i >= 0; i--) if (mine[i]) ready = have[i] && (bm & ~dbm[i]) == 3'd0;
    end
    always_comb begin
        stay = 1'b1;
        for (int i = 23; i >= 0; i--) if (mine[i]) stay = near[i];
    end
    always_comb begin
        data = regval;
        for (int i = 23; i >= 0; i--) if (mine[i]) data = val[i];
    end
endmodule
