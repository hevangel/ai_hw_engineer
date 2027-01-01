// Bench of the predecoder and the decode pipeline. The C++ side holds the code, its predecode bits and the fetch.
// Prints each line that leaves; the fields are named in decode_model.py.
module tb_decode
    import k7_pkg::*;
(
    input  logic              clk, rst_n, flush,
    input  logic              d32, ss32, em, ts, mp,
    // Predecoder
    input  logic              p_en, p_start,
    input  logic [2:0]        p_pos,
    input  logic [7:0][7:0]   p_b,
    output logic [7:0]        p_s, p_e, p_f,
    output logic [7:0][2:0]   p_kind,
    // Window
    input  logic              in_v,
    input  logic [2:0]        in_exc,
    input  logic [31:0]       in_eip, in_target,
    input  logic [3:0]        in_first, in_last,
    input  logic              in_taken,
    input  logic [15:0][7:0]  in_b,
    input  logic [15:0]       in_s, in_e, in_f,
    output logic              in_ready,
    // Line
    input  logic              print,
    input  logic              out_ready,
    output logic              out_v, redo, fault,
    output logic [31:0]       redo_eip, next_eip
);
    mode_t      mode;
    win_t       in;
    mop_t [2:0] out;
    info_t      info;
    bkind_t [7:0] kind;
    assign mode = '{d32: d32, ss32: ss32, em: em, ts: ts, mp: mp, pe: 1'b1, default: '0};
    assign in = '{exc: exc_t'(in_exc), cl: '0, eip: in_eip, first: in_first, last: in_last, taken: in_taken, target: in_target,
                  b: in_b, s: in_s, e: in_e, f: in_f};
    k7_predecode u_pre (.clk, .rst_n, .en(p_en), .start(p_start), .pos(p_pos), .d32, .b(p_b), .s(p_s), .e(p_e), .f(p_f),
                        .kind);
    for (genvar i = 0; i < 8; i++) assign p_kind[i] = kind[i];
    k7_decode #(.MICRO(1'b0)) u_dec (.clk, .rst_n, .flush, .mode, .in_v, .in, .in_ready, .out_v, .out, .info, .out_ready, .xc_v(1'b0), .xc(X_NONE),
                                     .xc_eip('0), .xc_code('0), .slow(1'b0), .again(1'b0), .ret_end(1'b0), .seq_v(1'b0), .seq_yes(1'b0), .seq_d('0), .exact(), .rf(1'b0), .halted(), .stopped(), .shutdown());

    int clock;
    assign redo = info.redo;
    assign redo_eip = info.redo_eip;
    always_comb begin
        next_eip = info.eip[0]; fault = 1'b0;
        for (int i = 0; i < 3; i++)
            if (out[i].v) begin
                next_eip = info.taken[i] ? info.target : info.eip[i] + 32'(info.len[i]);
                fault = fault || out[i].exc inside {X_LIMIT, X_PAGE};
            end
    end
    always_ff @(posedge clk) begin
        clock <= flush ? 0 : clock + 1;
        if (print && out_v && out_ready) begin
            $write("%0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d", clock, info.vec, info.entry, info.rep, info.opc, info.modrm,
                   info.imm2, info.redo, info.redo_eip, info.taken, info.target);
            for (int i = 0; i < 3; i++) if (out[i].v) begin
                automatic mop_t m = out[i];
                $write(" | %0d %0d %0d %0d %0d %0d %0d %0d", info.eip[i], info.len[i], m.exc, m.nop, m.fp, m.op, m.sz, m.ssz);
                $write(" %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d", m.dv, m.av, m.bv, m.d, m.a, m.b, m.dh, m.ah, m.bh,
                       m.bi, m.ma, m.mb);
                $write(" %0d %0d %0d %0d %0d %0d %0d %0d", m.cc, m.fr, m.fw, m.agu, m.ld, m.st, m.push, m.lock);
                $write(" %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d", m.seg, m.basev, m.idxv, m.base, m.idx, m.scale, m.a32,
                       m.msz, m.disp, m.imm);
                $write(" %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d", m.fc, m.fop, m.pipe, m.fdv, m.fav, m.fbv, m.fd,
                       m.fa, m.fb, m.fpush, m.fpop, m.fsw);
            end
            $write("\n");
        end
    end
endmodule
