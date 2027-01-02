// Predecodes four cache lines and shows the decoder a window of them.
module tb_decode
    import k6_pkg::*;
#(
    parameter int GEN = 0           // 1 and 2: K6-2, Model 8/[7:0] and 8/[F:8]
) (
    input  logic              clk, rst_n, flush, ready,
    input  logic [127:0][7:0] mem,
    input  logic [6:0]        at,       // offset of the next byte
    input  logic [4:0]        avail,
    input  logic [31:0]       pc, limit,
    input  logic              cs_d, ss_b, df, single, fault, na, ud, err,
    output logic              valid, vector, branch, is_call,
    output logic [3:0]        used, ilen0, second,
    output logic [1:0]        count,
    output logic [2:0]        exc,
    output logic [31:0]       ipc, br_seq, br_target,
    output logic [3:0][37:0]  op,
    output logic [3:0][31:0]  val,
    output logic [127:0][4:0] pre
);
    pre_t [127:0]     p;
    logic [15:0][7:0] ib;
    pre_t [15:0]      ibp;
    op_t [3:0]        ops;
    exc_t             x;
    assign exc = x;
    assign pre = p;

    for (genvar q = 0; q < 16; q++) begin : quad
        logic [1:0][7:0] next;
        if (q % 4 == 3) assign next = 16'hffff;       // must not matter
        else assign next = mem[8*q+8 +: 2];
        k6_predecode #(.M8(GEN != 0)) u (.b(mem[8*q +: 8]), .next, .last(q % 4 == 3), .pre(p[8*q +: 8]));
    end

    always_comb
        for (int i = 0; i < 16; i++) begin
            logic [6:0] a;
            a = at + 7'(i);
            // Bytes that are not valid are garbage
            ib[a[3:0]]  = 5'(i) < avail ? mem[a] : 8'hf0 ^ 8'(i * 7);
            ibp[a[3:0]] = 5'(i) < avail ? p[a] : 5'h1f;
        end

    k6_decode #(.M8(GEN != 0)) dut (.fpu_quiet(!err), .clk, .rst_n, .ib, .ibp, .avail, .pc, .lpc(at[3:0]), .fetch_fault(fault), .cs_limit(limit), .cs_d,
        .ss_b, .eflags_df(df), .single, .fpu_na(na), .wait_na(1'b0), .fp_ins(), .v_fop(), .mmx_ud(ud), .fpu_err(err),
        .ras_top(32'h12345678), .ras_v(1'b1), .ret(), .ret_pc(), .flush, .ready, .valid, .ops, .second, .count, .used, .ilen0, .ipc,
        .branch, .is_call, .br_seq, .br_target, .vector, .exc(x), .v_two(), .v_op(), .v_modrm(),
        .v_rep(), .v_lock(), .v_env(), .v_seg());
    for (genvar i = 0; i < 4; i++) begin : out
        assign op[i]  = ops[i].op;
        assign val[i] = ops[i].val;
    end
endmodule
