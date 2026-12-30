// Everything that comes from the system: commands, probes and data, and the time at which data have to go out
// (specification 5.2 and 5.3).
//
// Transfers are counted from the first clock edge. Transfer number i of the data channel is looked at only after number i of
// the address channel, so it does not matter which one gets into the core clock first.
module k7_brx
    import k7_pkg::*;
#(
    parameter int DIN  = 4,                     // transfers from a data command to its data (NB p. 148)
    parameter int DOUT = 22                     // to data out
) (
    input  logic              clk, rst_n, clear,
    // Pins
    input  logic [14:2]       saddin_n,
    input  logic              saddinclk_n, sfillval_n, sdatainval_n, sdataoutval_n,
    input  logic [63:0]       sdata_n,
    input  logic [7:0]        scheck_n,
    input  logic [3:0]        sdatainclk_n,
    // Commands
    output logic              c_v,
    output logic [4:0]        c_op,
    output logic              c_rvb, c_rpb, c_ack,
    output logic [3:0]        c_id,
    // Probes, after all answers that come before them
    output logic              p_v,
    output probe_t            p,
    // Data of valid answers: `f_n` counts from 0 to 7. The last one ends the request
    output logic              f_v,
    output logic [2:0]        f_id, f_n,
    output logic [4:0]        f_op,
    output logic [63:0]       f_d,
    output logic [7:0]        f_c,
    input  logic              f_ready,
    // Data out: what goes out in this transfer
    input  logic              tick,
    output logic              o_v, o_last,
    output logic [3:0]        o_id,
    output logic [2:0]        o_q,
    output logic              idle,
    output logic              late              // the system's clock is so far behind that the data would come too late
);
    // ---- Receivers ----
    typedef struct packed {logic fv, iv, ov; xfer_t w;} ain_t;
    ain_t             a;
    logic             a_v, a_pop, d_v, d_pop;
    logic [3:0]       dv;
    logic [3:0][17:0] dq;
    logic [63:0]      d;
    logic [7:0]       dc;
    k7_fwdrx #(.W(16)) u_a (.fclk(saddinclk_n), .clear, .d(~{sfillval_n, sdatainval_n, sdataoutval_n, saddin_n}), .clk, .v(a_v), .q(a), .pop(a_pop));
    for (genvar g = 0; g < 4; g++) begin : group
        k7_fwdrx #(.W(18)) u_d (.fclk(sdatainclk_n[g]), .clear, .d(~{scheck_n[2 * g +: 2], sdata_n[16 * g +: 16]}), .clk, .v(dv[g]), .q(dq[g]), .pop(d_pop));
        assign {dc[2 * g +: 2], d[16 * g +: 16]} = dq[g];
    end
    assign d_v = dv == '1;

    // ---- Address channel ----
    typedef enum logic [2:0] {T1, D2, P2, P3, P4} fr_t;
    fr_t         fr;
    logic        locked;                        // bit time 0 is known
    logic [4:0]  ai, di, oi;                    // number of the next transfer: address, data, out
    logic        data1;                         // the transfer with the data command
    logic [4:0]  op;
    probe_t      pq;                            // comes in
    logic        pw;                            // the probe `p` waits for the data that came with its last transfer
    logic [4:0]  pi;
    always_comb begin
        a_pop = a_v && !(pw && fr == P4) && 5'(ai - di) < 5'd8;
        data1 = a_pop && ((fr == T1 && !a.w[14]) || fr == P3);
        op    = a.w[13:9];
        c_v   = data1; c_op = op; c_rvb = data1 && a.w[8]; c_rpb = data1 && a.w[7]; c_ack = data1 && a.w[6]; c_id = a.w[5:2];
        p_v   = pw && pi != di && 5'(di - pi) < 5'd16;                  // transfer number `pi` of the data has been looked at
    end
    function automatic logic brings(logic [4:0] o);
        return o[4] || o == 5'd1;               // ReadData in all forms, ReadDataError
    endfunction

    // ---- Which transfers carry data ----
    typedef struct packed {logic [4:0] op; logic [3:0] id;} dcmd_t;
    dcmd_t [3:0] iq, oq;                        // commands that are not finished; the oldest one in place 0
    logic  [2:0] ic, oc;
    logic  [2:0] in_, on_;                      // number of their next quadword
    typedef struct packed {logic v; logic [2:0] n; dcmd_t c;} beat_t;
    beat_t [15:0] is;                           // by the number of the transfer
    beat_t [31:0] os;
    logic  [15:0] fv;
    dcmd_t        now, i_h, o_h;
    logic         i_new, o_new, i_go, o_go;
    always_comb begin
        now   = '{op: op, id: c_id};
        i_new = data1 && brings(op);
        o_new = data1 && op[4:2] == 3'b010;
        i_h   = ic == '0 ? now : iq[0];
        o_h   = oc == '0 ? now : oq[0];
        i_go  = a_pop && a.iv && (ic != '0 || i_new);
        o_go  = a_pop && a.ov && (oc != '0 || o_new);
    end

    // ---- Data channel ----
    beat_t       b;
    logic        hold, skip;                    // the first quadword waits for the second one, with which it is valid or not
    logic        two;                           // the second one is still to be given
    logic [63:0] d0;
    logic [7:0]  c0;
    logic        fv0, good;
    always_comb begin
        b     = is[di[3:0]];
        good  = fv0 || fv[di[3:0]];
        f_op  = b.c.op; f_id = b.c.id[2:0]; f_n = b.n; f_d = d; f_c = dc; f_v = 1'b0;
        d_pop = d_v && di != ai;
        if (d_pop && b.v && b.n != '0 && !skip) begin
            f_v = b.n != 3'd1 || good;
            if (b.n == 3'd1 && good && !two) begin f_n = '0; f_d = d0; f_c = c0; d_pop = 1'b0; end      // first the first
            if (f_v && !f_ready) d_pop = 1'b0;
        end
        idle = !pw && (fr == T1 || fr == D2) && ic == '0 && oc == '0 && !hold && !skip;
        for (int i = 0; i < 16; i++) if (is[i].v) idle = 1'b0;
        for (int i = 0; i < 32; i++) if (os[i].v) idle = 1'b0;
    end

    // ---- Out ----
    always_comb begin
        o_v    = os[oi].v;
        o_id   = os[oi].c.id;
        o_q    = {os[oi].c.op[1:0], 1'b0} ^ os[oi].n;
        o_last = o_v && tick && os[oi].n == 3'd7;
    end

    always_ff @(posedge clk) begin
        if (a_pop) begin
            ai <= ai + 5'd1;
            fv[ai[3:0]] <= a.fv;
            unique case (fr)
                T1: if (locked || a.w != '0) begin
                    locked <= 1'b1;
                    fr <= a.w[14] ? P2 : D2;
                    pq.want <= a.w[13:12]; pq.next <= a.w[11:9]; pq.line[34:28] <= a.w[8:2]; pq.line[35] <= 1'b0;
                end
                D2: fr <= T1;
                P2: begin fr <= P3; {pq.line[27:22], pq.line[12:6]} <= a.w; end
                P3: fr <= P4;
                default: begin fr <= T1; p <= {pq.want, pq.next, pq.line[35:22], a.w[13:5], pq.line[12:6]}; pw <= 1'b1; pi <= ai; end
            endcase
            // Data in and out
            if (i_go) begin is[4'(ai + 5'(DIN))] <= '{v: 1'b1, n: in_, c: i_h}; in_ <= in_ + 3'd1; end
            if (o_go) begin os[5'(ai + 5'(DOUT))] <= '{v: 1'b1, n: on_, c: o_h}; on_ <= on_ + 3'd1; end
            if (i_go && in_ == 3'd7) begin iq <= iq >> $bits(dcmd_t); if (i_new) iq[2'(ic - 3'd1)] <= now; end
            else if (i_new) iq[ic[1:0]] <= now;
            if (o_go && on_ == 3'd7) begin oq <= oq >> $bits(dcmd_t); if (o_new) oq[2'(oc - 3'd1)] <= now; end
            else if (o_new) oq[oc[1:0]] <= now;
            ic <= ic + 3'(i_new) - 3'(i_go && in_ == 3'd7);
            oc <= oc + 3'(o_new) - 3'(o_go && on_ == 3'd7);
        end
        if (p_v) pw <= 1'b0;
        if (f_v && f_ready && f_n == '0) two <= 1'b1;
        if (d_pop) begin
            di <= di + 5'd1;
            is[di[3:0]].v <= 1'b0;
            two <= 1'b0;
            if (b.v) begin
                hold <= b.n == '0;
                if (b.n == '0) begin d0 <= d; c0 <= dc; fv0 <= fv[di[3:0]]; end
                if (b.n == 3'd1 && !good) skip <= 1'b1;                 // the request waits for another answer
                if (b.n == 3'd7) skip <= 1'b0;
            end
        end
        if (tick) begin
            oi <= oi + 5'd1;
            os[oi].v <= 1'b0;
        end
        late <= o_go && 5'(ai + 5'(DOUT) - oi) > 5'd28;
        if (!rst_n || clear) begin
            fr <= T1; locked <= 1'b0; ai <= '0; di <= '0; oi <= '0; pw <= 1'b0; ic <= '0; oc <= '0; in_ <= '0; on_ <= '0;
            hold <= 1'b0; skip <= 1'b0; two <= 1'b0; late <= 1'b0;
            for (int i = 0; i < 16; i++) is[i].v <= 1'b0;
            for (int i = 0; i < 32; i++) os[i].v <= 1'b0;
        end
    end
endmodule
