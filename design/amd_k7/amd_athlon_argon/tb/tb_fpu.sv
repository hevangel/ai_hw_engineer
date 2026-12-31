// Stands for the floating-point unit in the benches: MOVD and MOVQ between memory and eight registers, nothing else.
//
// It is there for the 64-bit side of the load/store unit. Every MacroOp in flight has a place here; a store takes its value
// from the youngest older load of its register, or from the registers of retired MacroOps.
module tb_fpu
    import k7_pkg::*;
(
    input  logic             clk, rst_n,
    input  logic             disp,
    input  logic [4:0]       line,
    input  mop_t [2:0]       mop,
    input  res_t [1:0]       ldr,
    input  logic [1:0][63:0] ldq,
    input  logic [1:0]       ld_miss,           // one clock behind `ldr`: no data
    input  kill_t            kill,
    input  logic [2:0]       ret,
    input  logic [4:0]       ret_line,
    input  logic             hold,              // send no data in this clock
    output lsf_t             lsf
);
    typedef struct packed {
        logic        ld, st, has, sent, wait_;  // wait_: for the load `src`
        logic [2:0]  r;
        tag_t        src;
        logic [63:0] d;
    } ent_f;
    ent_f        q [128];
    logic [63:0] file [8];
    logic [1:0]        r;
    tag_t [1:0]        r_tag;
    logic [1:0][63:0]  r_d;

    logic [7:0]       m_v;                      // the youngest load of each register in flight
    tag_t [7:0]       m;
    logic [6:0]       pick;
    logic             found;
    always_comb begin
        m_v = '0; m = '0; found = 1'b0; pick = '0;
        for (int i = 0; i < 128; i++) begin
            if (q[i].ld && !killed(7'(i), kill) && (!m_v[q[i].r] || age(7'(i), kill.head) > age(m[q[i].r], kill.head))) begin
                m_v[q[i].r] = 1'b1; m[q[i].r] = 7'(i);
            end
            if (q[i].st && q[i].has && !q[i].sent && !killed(7'(i), kill) && (!found || age(7'(i), kill.head) < age(pick, kill.head))) begin
                found = 1'b1; pick = 7'(i);
            end
        end
        lsf = '{v: found && !hold, tag: pick, data: q[pick].d};
    end
    always_ff @(posedge clk) begin
        for (int i = 0; i < 128; i++) begin
            if (q[i].st && q[i].wait_ && q[q[i].src].has) begin q[i].has <= 1'b1; q[i].wait_ <= 1'b0; q[i].d <= q[q[i].src].d; end
            if (killed(7'(i), kill)) q[i] <= '0;
        end
        if (lsf.v) q[pick].sent <= 1'b1;
        r <= {ldr[1].v, ldr[0].v}; r_tag <= {ldr[1].tag, ldr[0].tag}; r_d <= ldq;
        for (int n = 0; n < 2; n++) if (r[n] && !ld_miss[n] && q[r_tag[n]].ld && !killed(r_tag[n], kill)) begin
            q[r_tag[n]].has <= 1'b1; q[r_tag[n]].d <= r_d[n];
        end
        for (int k = 0; k < 3; k++) if (ret[k]) begin
            if (q[{ret_line, 2'(k)}].ld) file[q[{ret_line, 2'(k)}].r] <= q[{ret_line, 2'(k)}].d;
            q[{ret_line, 2'(k)}] <= '0;
        end
        if (disp) for (int k = 0; k < 3; k++) begin
            ent_f e;
            e = '0;
            if (mop[k].v && mop[k].fp && mop[k].exc == X_NONE) begin
                e.ld = mop[k].ld; e.st = mop[k].st; e.r = mop[k].st ? mop[k].fb[2:0] : mop[k].fd[2:0];
                e.wait_ = m_v[e.r]; e.src = m[e.r];
                e.has = e.st && !m_v[e.r]; e.d = file[e.r];
                for (int j = 0; j < 3; j++) if (ret[j] && q[{ret_line, 2'(j)}].ld && q[{ret_line, 2'(j)}].r == e.r && m[e.r] == {ret_line, 2'(j)}) begin
                    e.has = e.st; e.wait_ = 1'b0; e.d = q[{ret_line, 2'(j)}].d;                       // it retires now
                end
                for (int j = 0; j < k; j++) if (mop[j].v && mop[j].fp && mop[j].ld && mop[j].fd[2:0] == e.r) begin
                    e.has = 1'b0; e.wait_ = 1'b1; e.src = '{line: line, place: 2'(j)};
                end
                if (e.ld) {e.has, e.wait_} = '0;
            end
            q[{line, 2'(k)}] <= e;
        end
        if (!rst_n) for (int i = 0; i < 128; i++) q[i] <= '0;
        if (!rst_n) for (int i = 0; i < 8; i++) file[i] <= '0;
    end
endmodule
