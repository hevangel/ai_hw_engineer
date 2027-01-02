// Register alias table and reorder-buffer-read stage. Three micro-ops per
// clock are renamed; each source comes from the retirement register file,
// from a finished entry of the reorder buffer or from a result bus.
//
// Integer registers have two aliases, one for the low part and one for
// AH-type parts. Reading more of a register than its last writer wrote waits
// until that writer has retired (FOG 6.8), unless the rest is known to be zero.
module p6_rat
    import p6_pkg::*;
#(parameter int ROB_N = 40) (
    input  logic          clk, rst_n,
    // From the micro-op queue
    input  uop_t [2:0]    q,
    input  logic [1:0]    q_n,
    output logic          resource_stall, partial_stall,
    output logic [1:0]    q_pop,
    // Allocation in the reorder buffer
    input  tag_t          tail,
    input  logic [6:0]    room,
    input  logic [4:0]    lb_room, sb_room,      // load and store buffer
    // Retirement
    input  logic [2:0]    rt_v,
    input  tag_t [2:0]    rt_tag,
    input  logic          restart,               // younger work is cancelled; renaming waits for `clear`
    input  logic          clear,                 // everything in the buffer has retired or is cancelled
    // Reorder-buffer-read stage: operands of the three micro-ops
    output logic [2:0]    s_v,
    output uop_t [2:0]    s_u,
    output tag_t [2:0]    s_tag,
    output logic [2:0]    s_ain, s_bin, s_fin,   // operand is in the reorder buffer
    output tag_t [2:0]    s_at, s_bt, s_ft,
    output logic [2:0]    s_ash, s_bsh,          // AH-type operand in bits 15-8 of the source
    output logic          s_ready,               // register file reads done
    input  logic          s_take
);
    typedef struct packed {
        logic       in;                          // newest value is in the reorder buffer
        tag_t       tag;
        logic [1:0] sz;
    } lo_t;
    typedef struct packed {
        logic       in;
        tag_t       tag;
        logic       full;                        // written by a word or dword result: bits 15-8
    } hi_t;
    lo_t  [31:0] lo, lon;
    hi_t  [7:0]  hi, hin;
    logic [7:0]  uz, uzn;                        // everything above the low byte is zero
    logic        cin, oin, cinn, oinn;           // flag groups
    tag_t        ct, ot, ctn, otn;
    logic        wait_clear;

    function automatic tag_t add(input tag_t t, input logic [1:0] n);
        logic [6:0] s;
        s = {1'b0, t} + 7'(n);
        return s >= 7'(ROB_N) ? 6'(s - 7'(ROB_N)) : s[5:0];
    endfunction

    typedef struct packed {logic ok, in, sh; tag_t tag;} src_t;
    function automatic src_t look(input opnd_t o, input lo_t [31:0] l, input hi_t [7:0] h, input logic [7:0] z);
        src_t s;
        logic isint;
        s = '0; s.ok = 1;
        isint = o.r[4:3] == 0;
        if (o.v) begin
            if (isint && o.hi) begin
                s.in = h[o.r[2:0]].in; s.tag = h[o.r[2:0]].tag;
                s.sh = !s.in || h[o.r[2:0]].full;
            end else begin
                s.in = l[o.r].in; s.tag = l[o.r].tag;
                if (isint && o.sz != 0) begin
                    if (l[o.r].in && l[o.r].sz < o.sz && !z[o.r[2:0]]) s.ok = 0;
                    if (h[o.r[2:0]].in && !h[o.r[2:0]].full) s.ok = 0;
                end
            end
        end
        return s;
    endfunction

    // Rename: micro-op i sees the table as the ones before it leave it
    src_t [2:0] ra, rb, rf;
    logic adv;
    always_comb begin
        logic stop;
        tag_t t;
        logic [2:0] g;
        logic [4:0] nl, ns;
        lon = lo; hin = hi; uzn = uz; cinn = cin; oinn = oin; ctn = ct; otn = ot;
        // Retirement first: a value that retires now is read from the register file
        for (int k = 0; k < 3; k++) if (rt_v[k]) begin
            for (int r = 0; r < 32; r++) if (lon[r].tag == rt_tag[k]) lon[r].in = 0;
            for (int r = 0; r < 8; r++) if (hin[r].tag == rt_tag[k]) hin[r].in = 0;
            if (ctn == rt_tag[k]) cinn = 0;
            if (otn == rt_tag[k]) oinn = 0;
        end
        // Attribute each blocked rename cycle to the first micro-op
        // that cannot advance. Recovery and serialization are excluded.
        resource_stall = !adv && q_n != 0 && !wait_clear && !restart && !clear;
        partial_stall = 0;
        q_pop = 0; stop = !adv || wait_clear || restart || clear;
        ra = '0; rb = '0; rf = '0; nl = 0; ns = 0;
        for (int i = 0; i < 3; i++) begin
            t = add(tail, 2'(i));
            g = q[i].d.r[2:0];
            ra[i] = look(q[i].a, lon, hin, uzn);
            rb[i] = look(q[i].b, lon, hin, uzn);
            rf[i] = '0; rf[i].ok = 1;
            case (q[i].fr)
                2'b01: begin rf[i].in = cinn; rf[i].tag = ctn; end
                2'b10: begin rf[i].in = oinn; rf[i].tag = otn; end
                2'b11: begin
                    rf[i].in = cinn; rf[i].tag = ctn;
                    // The groups were written by different micro-ops: wait until they have retired
                    if ((cinn || oinn) && !(cinn && oinn && ctn == otn)) rf[i].ok = 0;
                end
                default: ;
            endcase
            nl = nl + 5'(q[i].port == P_LD); ns = ns + 5'(q[i].port == P_STA);
            if (!stop && 2'(i) < q_n) begin
                if (room <= 7'(i) || nl > lb_room || ns > sb_room) resource_stall = 1;
                else if (!ra[i].ok || !rb[i].ok || !rf[i].ok) partial_stall = 1;
            end
            if (nl > lb_room || ns > sb_room) stop = 1;
            if (2'(i) >= q_n || room <= 7'(i) || !ra[i].ok || !rb[i].ok || !rf[i].ok) stop = 1;
            if (!stop) begin
                q_pop = 2'(i) + 2'd1;
                // System operations execute at the head and clear the ROB.
                // A younger load must not use pre-WRMSR memory attributes
                // or bus controls, even within this rename group.
                if (q[i].port == P_NONE && q[i].fault) stop = 1;
                if (q[i].d.v) begin
                    if (q[i].d.r[4:3] == 0 && q[i].d.hi) begin
                        hin[g] = '{in: 1'b1, tag: t, full: 1'b0};
                        uzn[g] = 0;
                    end else begin
                        lon[q[i].d.r] = '{in: 1'b1, tag: t, sz: q[i].d.sz};
                        if (q[i].d.r[4:3] == 0) begin
                            if (q[i].d.sz != 0) hin[g] = '{in: 1'b1, tag: t, full: 1'b1};
                            if (q[i].d.sz == 2) uzn[g] = q[i].zero;
                            else if (q[i].d.sz == 1) uzn[g] = 0;
                        end
                    end
                end
                if (q[i].fw[0]) begin cinn = 1; ctn = t; end
                if (q[i].fw[1]) begin oinn = 1; otn = t; end
            end
        end
    end

    // Register file ports: two different registers per clock (OPT fig. 2-4)
    logic [2:0] left, left_n;
    always_comb begin
        logic [32:0] need;
        need = '0;
        for (int i = 0; i < 3; i++) if (2'(i) < q_pop) begin
            if (q[i].a.v && !ra[i].in) need[{1'b0, q[i].a.r}] = 1;
            if (q[i].b.v && !rb[i].in) need[{1'b0, q[i].b.r}] = 1;
            if (q[i].fr != 0 && !rf[i].in) need[32] = 1;
        end
        left_n = 0;
        for (int r = 0; r < 33; r++) left_n = left_n + 3'(need[r]);
    end
    assign s_ready = left <= 2;
    assign adv = s_v == 0 || (s_take && s_ready);

    always_ff @(posedge clk) begin
        lo <= lon; hi <= hin; uz <= uzn; cin <= cinn; oin <= oinn; ct <= ctn; ot <= otn;
        // An operand of the waiting group may retire meanwhile. Its entry keeps the
        // value: no entry is allocated while a group waits here.
        if (!s_ready) left <= left - 3'd2;
        if (adv) begin
            left <= left_n;
            for (int i = 0; i < 3; i++) begin
                s_v[i] <= 2'(i) < q_pop;
                s_u[i] <= q[i]; s_tag[i] <= add(tail, 2'(i));
                s_ain[i] <= ra[i].in; s_at[i] <= ra[i].tag; s_ash[i] <= ra[i].sh;
                s_bin[i] <= rb[i].in; s_bt[i] <= rb[i].tag; s_bsh[i] <= rb[i].sh;
                s_fin[i] <= rf[i].in; s_ft[i] <= rf[i].tag;
            end
        end
        // The waiting group is younger than any branch that has executed
        if (restart || clear) begin s_v <= 0; left <= 0; end
        for (int i = 0; i < 3; i++)
            if (2'(i) < q_pop && q[i].port == P_NONE && q[i].fault) wait_clear <= 1;
        if (restart) wait_clear <= 1;
        if (clear) begin
            wait_clear <= 0; cin <= 0; oin <= 0; uz <= 0;
            for (int r = 0; r < 32; r++) lo[r].in <= 0;
            for (int r = 0; r < 8; r++) hi[r].in <= 0;
        end
        if (!rst_n) begin
            lo <= '0; hi <= '0; uz <= 0; cin <= 0; oin <= 0; ct <= 0; ot <= 0; s_v <= 0; left <= 0; wait_clear <= 0;
        end
    end
`ifdef FORMAL_SEQ
    `include "p6_rat_seq.svh"
`endif
`ifdef FORMAL
    `include "p6_rat.svh"
`endif
endmodule
