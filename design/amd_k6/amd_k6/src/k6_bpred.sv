// Branch prediction of the K6 (DS 2.7, US 5,926,642): the history table of 8192
// two-bit counters with the history of the last nine conditional branches, and
// the return address stack. Targets of branches are computed by the decoders.
// What is predicted here changes clocks only, never a result.
module k6_bpred
    import k6_pkg::*;
(
    input  logic        clk, rst_n,
    // Look-up for the conditional branch in the decoder. ASSUMPTION A109: the four
    // address bits are those of the address behind the branch
    input  logic [3:0]  at,
    output bpi_t        info,           // what the branch takes with it
    input  logic        cond,           // it leaves the decoder
    input  logic        dir,            // as predicted as taken
    // It is resolved
    input  logic        done, wrong,
    input  bpi_t        from,
    // Return addresses
    input  logic        push, pop,      // a near CALL or RET leaves the decoder
    input  logic [31:0] push_a,
    output logic [31:0] top,
    output logic        top_v           // something has been pushed there
);
    // ASSUMPTION A110: the counters are not reset
    logic [1:0]  bht [8192];
    logic [8:0]  ghr;                   // youngest in bit 0
    logic [31:0] ras [16];
    logic [15:0] ras_v;
    logic [3:0]  sp;                    // the next free entry

    logic        actual;                // the direction of the resolved branch
    assign actual = from.dir ^ wrong;

    // ASSUMPTION A103: only what the decoders tell as `cond` enters the history, not CALL, JMP or RET
    always_comb begin
        info.v   = 1'b0;                // the core sets it for a conditional branch
        info.dir = 1'b0;
        info.idx = {at, ghr};
        info.cnt = bht[info.idx];
        info.sp  = sp;
    end
    // ASSUMPTION A104: far transfers, interrupts and IRET leave the stack alone
    assign top   = ras[sp - 4'd1];
    assign top_v = ras_v[sp - 4'd1];

    // PAT: 2 and 3 predict taken (C22)
    always_ff @(posedge clk)
        if (done && from.v)
            bht[from.idx] <= actual ? (from.cnt == 2'd3 ? 2'd3 : from.cnt + 2'd1) :
                (from.cnt == 2'd0 ? 2'd0 : from.cnt - 2'd1);

    always_ff @(posedge clk) begin
        if (done && wrong) begin                 // what has been decoded since did not happen
            if (from.v) ghr <= {from.idx[7:0], actual};
            sp <= from.sp;
        end else begin
            if (cond) ghr <= {ghr[7:0], dir};
            if (push) begin
                ras[sp]   <= push_a;
                ras_v[sp] <= 1'b1;
                sp        <= sp + 4'd1;
            end else if (pop) sp <= sp - 4'd1;
        end
        if (!rst_n) begin
            ghr   <= '0;
            sp    <= '0;
            ras_v <= '0;
        end
    end
endmodule
