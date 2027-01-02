// Reorder buffer (40 entries) and retirement register file. Results wait
// here until every older micro-op has finished; three retire per clock.
// A mispredicted branch cancels younger entries when it executes. The alias
// table is only reset when the branch retires, as in the P6.
module p6_rob
    import p6_pkg::*;
#(parameter int ROB_N = 40, parameter bit POWER_ON = 0) (
    input  logic          clk, rst_n, warm,
    input  logic [ROB_N-1:0] code_store,        // store data tags that may modify fetched code
    // Allocation, by the alias table
    input  uop_t [2:0]    q,
    input  logic [1:0]    al_n,
    output tag_t          tail,
    output logic [6:0]    room,
    // Operand reads
    input  logic [2:0]    s_ain, s_bin, s_fin,
    input  tag_t [2:0]    s_at, s_bt, s_ft,
    input  uop_t [2:0]    s_u,
    input  logic [2:0]    s_ash, s_bsh,
    output logic [2:0]    s_ar, s_br, s_fr,      // value present
    output logic [2:0][DW-1:0] s_a, s_b,
    output logic [2:0][5:0]    s_f,
    // Results: port 0, port 1, load; store address and data only finish
    input  wb_t [2:0]     wb,
    input  logic [1:0]    fin_v,
    input  tag_t [1:0]    fin_tag,
    input  logic [1:0]    fin_fault,
    // Retirement
    input  logic          hold,                  // an interrupt waits for this instruction boundary
    input  logic          shadow,                // only one instruction retires (after STI)
    output logic [31:0]   head_eip, branch_target,
    output logic          branch_taken, branch_miss, taken_miss, rep_exit,
    output logic          at_boundary,           // held, and the oldest micro-op starts an instruction
    input  logic          int_take,              // the interrupt is taken: cancel everything
    output logic [2:0]    rt_v,
    output tag_t [2:0]    rt_tag,
    output uop_t [2:0]    rt_u,
    output logic          boundary,              // the next micro-op starts an instruction
    output tag_t          head,
    // Recovery
    input  logic          nuke,                  // this load has to be repeated
    input  tag_t          nuke_tag,
    output logic          refetch,               // ... it is the oldest micro-op now
    output logic          restart,               // cancel entries younger than restart_tag
    output tag_t          restart_tag,
    output logic          clear,
    output logic          fault,                 // the oldest micro-op has an exception
    output logic          flush,                 // the last retired micro-op restarts fetching
    // The system unit, while the buffer is empty
    input  logic          sy_we,
    input  logic          sy_w16,                // the lower half only
    input  lreg_t         sy_r,
    input  logic [31:0]   sy_d,
    input  logic          sy_fwe,
    input  logic [5:0]    sy_f,
    output logic [31:0]   sy_eax, sy_ecx, sy_edx, sy_esi, sy_edi, sy_ebx, sy_ebp,
    output logic [31:0]   sy_esp, sy_t0, sy_t1,
    output logic [5:0]    sy_af,
    // x87 status of the retired micro-ops
    input  logic          fp_ne, ignne_n,
    input  logic [5:0]    fp_mask,
    output logic          fp_abort,
    input  logic          fsw_clex,              // FNCLEX
    input  logic          fsw_init,              // FNINIT
    // ... and x87 registers and the status word, while the buffer is empty
    input  logic [2:0]    sy_fsel,
    input  logic          sy_fpwe,
    input  logic [79:0]   sy_fpd,
    output logic [79:0]   sy_frd,
    input  logic          fsw_we,
    input  logic [10:0]   fsw_d,
    output logic [10:0]   fsw                    // {PE UE OE ZE DE IE, SF, C1, C3 C2 C0}
);
    typedef struct packed {
        logic          done, fault, bad, taken;
        logic [DW-1:0] d;
        logic [5:0]    f;
        logic [10:0]   fx;
    } ent_t;
    ent_t rob [ROB_N];
    uop_t rou [ROB_N];
    logic [31:0][DW-1:0] rrf;
    logic [5:0]  af;
    logic [6:0]  cnt;

    function automatic tag_t add(input tag_t t, input logic [6:0] n);
        logic [6:0] s;
        s = {1'b0, t} + n;
        return s >= 7'(ROB_N) ? 6'(s - 7'(ROB_N)) : s[5:0];
    endfunction
    function automatic logic [6:0] age(input tag_t t);
        return t >= head ? {1'b0, t} - {1'b0, head} : {1'b0, t} + 7'(ROB_N) - {1'b0, head};
    endfunction

    assign sy_frd = rrf[{2'b10, sy_fsel}];
    assign sy_ebx = rrf[3][31:0]; assign sy_ebp = rrf[5][31:0];
    assign sy_esi = rrf[6][31:0]; assign sy_edi = rrf[7][31:0];
    assign sy_eax = rrf[0][31:0]; assign sy_ecx = rrf[1][31:0]; assign sy_edx = rrf[2][31:0];
    assign sy_esp = rrf[4][31:0]; assign sy_t0 = rrf[8][31:0]; assign sy_t1 = rrf[9][31:0]; assign sy_af = af;
    assign tail = add(head, cnt);
    assign room = 7'(ROB_N) - cnt;

    // Results between execution and the buffer (stage ROB wb). In the clock of
    // a clear they belong to cancelled entries, whose places may be given out again
    wb_t [2:0] w; logic [1:0] w_fin, w_fault; tag_t [1:0] w_ftag;
    always_ff @(posedge clk) begin
        w <= wb; w_fin <= fin_v; w_ftag <= fin_tag; w_fault <= fin_fault;
        if (clear || !rst_n) begin for (int k = 0; k < 3; k++) w[k].v <= 0; w_fin <= 0; end
    end

    // ------------------------------------------------------------------
    // Operand reads: register file, finished entry, one on its way there or result bus
    always_comb for (int i = 0; i < 3; i++) begin
        logic [DW-1:0] x;
        s_ar[i] = 1; x = rrf[s_u[i].a.r];
        if (s_ain[i]) begin
            s_ar[i] = rob[s_at[i]].done; x = rob[s_at[i]].d;
            for (int k = 0; k < 3; k++) if (w[k].v && w[k].tag == s_at[i]) begin s_ar[i] = 1; x = w[k].d; end
            for (int k = 0; k < 3; k++) if (wb[k].v && wb[k].tag == s_at[i]) begin s_ar[i] = 1; x = wb[k].d; end
        end
        s_a[i] = opart(x, s_ash[i], s_u[i].a);
        s_br[i] = 1; x = rrf[s_u[i].b.r];
        if (s_bin[i]) begin
            s_br[i] = rob[s_bt[i]].done; x = rob[s_bt[i]].d;
            for (int k = 0; k < 3; k++) if (w[k].v && w[k].tag == s_bt[i]) begin s_br[i] = 1; x = w[k].d; end
            for (int k = 0; k < 3; k++) if (wb[k].v && wb[k].tag == s_bt[i]) begin s_br[i] = 1; x = wb[k].d; end
        end
        s_b[i] = s_u[i].bimm ? {{(DW-32){1'b0}}, s_u[i].imm} : opart(x, s_bsh[i], s_u[i].b);
        s_fr[i] = 1; s_f[i] = af;
        if (s_fin[i]) begin
            s_fr[i] = rob[s_ft[i]].done; s_f[i] = rob[s_ft[i]].f;
            for (int k = 0; k < 3; k++) if (w[k].v && w[k].tag == s_ft[i]) begin s_fr[i] = 1; s_f[i] = w[k].f; end
            for (int k = 0; k < 3; k++) if (wb[k].v && wb[k].tag == s_ft[i]) begin s_fr[i] = 1; s_f[i] = wb[k].f; end
        end
    end

    // ------------------------------------------------------------------
    // Retirement
    logic [1:0] rn;
    logic bnd;
    logic replay, replay_next;
    // Taken branches only retire in slot zero.
    // A correctly taken head can retire beside a younger fall-through
    // misprediction. CAh requires both properties on the same branch.
    assign taken_miss = branch_taken && rob[head].bad;
    assign branch_taken = rt_v[0] && rou[head].br && rob[head].taken;
    // EXZ and EXF redirect fetch but are internal string exits, so
    // they do not count as taken branches in the last-branch MSRs.
    assign rep_exit = rt_v[0] && !rou[head].br && rob[head].taken;
    assign branch_target = rob[head].d[31:0];
    assign head_eip = rou[head].eip;
    assign boundary = bnd;
    always_comb begin
        logic stop, fp_pending;
        tag_t t;
        fp_abort = 0;
        fp_pending = |(fsw[10:5] & ~fp_mask);
        branch_miss = 0;
        replay_next = replay;
        rt_v = 0; rn = 0; stop = 0; fault = 0; flush = 0; clear = 0; refetch = 0;
        for (int i = 0; i < 3; i++) begin
            tag_t j;
            logic [5:0] raised;
            t = add(head, 7'(i));
            raised = rob[t].fx[10:5] & ~fp_mask;
            rt_tag[i] = t; rt_u[i] = rou[t];
            j = add(t, 7'(rou[t].check_br));
            // Finish the writing instruction, including any trailing
            // register updates. Replay from the actual successor at head.
            if (i == 0 && replay && bnd && cnt != 0 && !hold) begin
                refetch = 1; clear = 1; stop = 1;
            end
            if (7'(i) >= cnt || !rob[t].done) stop = 1;
            if (!stop && rou[t].check_br != 0) begin
                if (7'(i) + 7'(rou[t].check_br) >= cnt || !rob[j].done) stop = 1;
                else if (rob[j].fault && !rob[t].fault) begin
                    stop = 1;
                    if (i == 0) begin fault = 1; clear = 1; rt_u[i] = rou[j]; end
                end
            end
            // Interrupts are taken between instructions
            if (hold && (i == 0 ? bnd : rt_u[i-1].last)) stop = 1;
            if (shadow && i != 0 && rt_u[i-1].last) stop = 1;
            // Taken branches retire in the first slot (OPT fig. 2-5)
            if (i != 0 && rob[t].taken) stop = 1;
            if (!stop && nuke && nuke_tag == t) begin
                stop = 1;
                if (i == 0) begin refetch = 1; clear = 1; end
            end
            if (!stop && rou[t].fp_wait && (fp_ne || ignne_n) && fp_pending) begin
                stop = 1;
                // V3 CR0.NE. Legacy service can release WAIT with IGNNE#.
                // Native #MF delivery is independent of the external pin.
                if (i == 0 && fp_ne) begin
                    fault = 1; clear = 1;
                    rt_u[i].port = P_NONE; rt_u[i].imm = 32'd16;
                end
            end
            if (!stop && rob[t].fault) begin
                stop = 1;
                if (i == 0) begin fault = 1; clear = 1; end
            end
            // IE, DE and ZE prevent completion. Unmasked range errors
            // suppress a memory conversion, but register arithmetic
            // commits the wrapped result. PE commits the rounded result
            // including any trailing store and pop. A younger waiting
            // instruction must see the pending error even in this group.
            if (!stop && rou[t].fp_record && rou[t].port == P_0 &&
                rou[t].op[6:5] == 2'b11) begin
                if (|raised[2:0] || (|raised[4:3] && rou[t].op[4:0] inside {FX_ST32, FX_ST64})) begin
                    stop = 1;
                    if (i == 0) begin fp_abort = 1; clear = 1; end
                end
                if (|raised) fp_pending = 1;
            end
            if (!stop) begin
                rt_v[i] = 1; rn = 2'(i) + 2'd1;
                if (code_store[t]) replay_next = 1;
                if (replay_next && rou[t].last) stop = 1;
                if (rou[t].flush) begin flush = 1; clear = 1; stop = 1; end
                if (rob[t].bad) begin branch_miss = rou[t].br; clear = 1; stop = 1; end
            end
        end
        if (int_take) clear = 1;
        if (fp_abort || fault || refetch || int_take) replay_next = 0;
    end

    // In a block of its own: `int_take` may depend on `at_boundary`
    assign at_boundary = hold && bnd && cnt != 0;

    // The oldest mispredicted branch of this clock that is still wanted. Entries
    // younger than an earlier one are gone: `cnt` ends behind it.
    always_comb begin
        restart = 0; restart_tag = head;
        for (int k = 0; k < 3; k++) if (wb[k].v && wb[k].bad && age(wb[k].tag) < cnt &&
            (!restart || age(wb[k].tag) < age(restart_tag))) begin
            restart = 1; restart_tag = wb[k].tag;
        end
        if (clear) restart = 0;
    end

    always_ff @(posedge clk) begin
        logic [6:0] c;
        replay <= rst_n && replay_next;
        for (int i = 0; i < 3; i++) if (2'(i) < al_n) begin
            rou[add(tail, 7'(i))] <= q[i];
            rob[add(tail, 7'(i))] <= '0;
            if (q[i].port == P_NONE) begin rob[add(tail, 7'(i))].done <= 1; rob[add(tail, 7'(i))].fault <= q[i].fault; end
        end
        for (int k = 0; k < 3; k++) if (w[k].v)
            rob[w[k].tag] <= '{done: 1'b1, fault: w[k].fault, bad: w[k].bad, taken: w[k].taken, d: w[k].d, f: w[k].f, fx: w[k].fx};
        for (int k = 0; k < 2; k++) if (w_fin[k]) begin rob[w_ftag[k]].done <= 1; rob[w_ftag[k]].fault <= w_fault[k]; end
        for (int i = 0; i < 3; i++) if (rt_v[i]) begin
            if (rt_u[i].d.v) begin
                if (rt_u[i].d.r[4:3] != 0) rrf[rt_u[i].d.r] <= rob[rt_tag[i]].d;
                else if (rt_u[i].d.hi) rrf[rt_u[i].d.r][15:8] <= rob[rt_tag[i]].d[7:0];
                else begin
                    rrf[rt_u[i].d.r][7:0] <= rob[rt_tag[i]].d[7:0];
                    if (rt_u[i].d.sz != 0) rrf[rt_u[i].d.r][15:8] <= rob[rt_tag[i]].d[15:8];
                    if (rt_u[i].d.sz == 2) rrf[rt_u[i].d.r][31:16] <= rob[rt_tag[i]].d[31:16];
                end
            end
            if (rt_u[i].fw[0]) af[0] <= rob[rt_tag[i]].f[0];
            if (rt_u[i].fw[1]) af[5:1] <= rob[rt_tag[i]].f[5:1];
            bnd <= rt_u[i].last;
        end
        if (sy_we) begin rrf[sy_r][15:0] <= sy_d[15:0]; if (!sy_w16) rrf[sy_r][31:16] <= sy_d[31:16]; end
        if (sy_fwe) af <= sy_f;
        if (sy_fpwe) rrf[{2'b10, sy_fsel}] <= sy_fpd;
        begin
            logic [10:0] s;
            s = fsw;
            for (int i = 0; i < 3; i++) if (rt_v[i] && rt_u[i].op[6:5] == 2'b11 && rt_u[i].port == P_0) begin
                s[10:4] = s[10:4] | rob[rt_tag[i]].fx[10:4];
                // FBSTP splits the converted BCD result into two stores.
                // Its high-word extraction must preserve the conversion's C1.
                if (rt_u[i].op[4:0] != FX_HIGH || rt_u[i].first)
                    s[3] = rob[rt_tag[i]].fx[3];
                if (rt_u[i].op[4:0] == FX_COM || rt_u[i].op[4:0] == FX_UCOM || rt_u[i].op[4:0] == FX_XAM) s[2:0] = rob[rt_tag[i]].fx[2:0];
            end
            if (fp_abort) begin
                s[10:4] |= rob[head].fx[10:4];
                s[3] = rob[head].fx[3];
            end
            if (fsw_clex) s[10:4] = 0;
            if (fsw_init) s = 0;
            if (fsw_we) s = fsw_d;
            fsw <= rst_n ? s : warm ? fsw : 11'b0;
        end
        c = cnt;
        if (restart) begin c = age(restart_tag) + 7'd1; end
        else c = c + 7'(al_n);
        head <= add(head, 7'(rn));
        cnt <= c - 7'(rn);
        if (clear) begin cnt <= 0; bnd <= 1; end
        if (!rst_n) begin head <= 0; cnt <= 0; bnd <= 1; af <= 0; rrf <= '0;
            if (warm) rrf[23:16] <= rrf[23:16]; // INIT retains the eight x87 registers
            if (POWER_ON) rrf[2][31:0] <= CPU_SIGNATURE;  // same signature as CPUID.1
        end
    end
`ifdef FORMAL_SEQ
    `include "p6_rob_seq.svh"
`endif
`ifdef FORMAL
    `include "p6_rob.svh"
`endif
endmodule
