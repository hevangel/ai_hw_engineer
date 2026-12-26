// Microcode sequencer of the K6 (US 6,336,178). The decoders give an instruction
// away with their first group; the groups after it come from the ROM, one per
// clock, until one says that it is the last. Register numbers, sizes and the
// segment that a group leaves open are filled in from the instruction.
module k6_useq
    import k6_pkg::*;
(
    input  logic        clk, rst_n,
    // An instruction for the ROM enters the scheduler with its first group
    input  logic        start,
    input  logic [11:0] entry,
    input  emenv_t      env_in,
    input  logic        ss_b,
    // The scheduler starts it at another address, or an x86 instruction elsewhere
    input  logic        restart, restart_u,
    input  logic [11:0] restart_ua,
    input  emenv_t      restart_env,
    // Groups
    output logic        busy,               // the decoders have to wait
    output logic        valid,
    input  logic        ready,
    output op_t [3:0]   ops,
    output logic        last, again,        // again: the instruction is not finished, but will start anew
    output logic [11:0] alt,                // the way that was not predicted
    output emenv_t      env
);
    logic [11:0] ua, ua_next;               // the group that the ROM shows
    uquad_t      u;
    logic        take;
    assign take  = busy && ready && !restart;
    assign valid = busy;
    assign last  = u.act == A_ERET;
    assign again = u.next[0];

    always_comb begin
        alt = 12'd0;
        for (int i = 0; i < 4; i++) if (u.ops[i][37:33] == {ID_SPEC, 2'b00}) alt = u.ops[i][11:0];
        ua_next = ua;
        if (!rst_n) ua_next = 12'd0;            // the routine of RESET
        else if (restart) ua_next = restart_ua;
        else if (start) ua_next = entry;
        else if (take) ua_next = u.act == A_SRET ? env.ret : u.next;
    end
    k6_urom rom (.clk, .addr(ua_next), .q(u));

    always_ff @(posedge clk) begin
        ua <= ua_next;
        if (!rst_n) env <= '0;
        else if (restart) env <= restart_env;
        else if (start) env <= env_in;
        else if (take && u.act == A_BSR) env.ret <= alt;
        if (!rst_n) busy <= 1'b1;
        else if (restart) busy <= restart_u;
        else if (start) busy <= 1'b1;
        else if (take && last) busy <= 1'b0;
    end

    // ---- Substitution ----
    function automatic logic [4:0] sub_reg(logic [4:0] r);
        return r[4:2] == 3'b110 ? {2'b00, env.rg} : r[4:2] == 3'b111 ? {2'b00, env.rm} : r;
    endfunction
    logic [1:0] d, a, s;                    // sizes
    assign d = env.d32 ? B4 : B2;
    assign a = env.a32 ? B4 : B2;
    assign s = ss_b ? B4 : B2;
    logic [31:0] big;                       // the operation before gives a large displacement
    always_comb begin
        big = 32'd0;
        for (int i = 0; i < 4; i++) begin
            logic [37:0] o;
            o = u.ops[i];
            ops[i].val = 32'd0;
            unique case (o[37:36])
                ID_REG: begin
                    if (o[24]) o[23:22] = o[23] ? s : o[22] ? a : d;
                    o[24]    = 1'b0;
                    o[21:17] = sub_reg(o[21:17]);
                    o[16:12] = sub_reg(o[16:12]);
                    if (!o[8]) o[4:0] = sub_reg(o[4:0]);
                end
                ID_LDST: begin
                    unique case (o[25:24])
                        2'd0: o[25:24] = a;
                        2'd1: o[25:24] = s;
                        2'd2: o[25:24] = B4;
                        2'd3: o[25:24] = d;
                    endcase
                    if (!(o[35:32] inside {M_LDF, M_LDM, M_STF, M_STM}) && !is_raw(o) && o[23:22] == 2'd3) o[23:22] = d;
                    o[21:17] = sub_reg(o[21:17]);
                    if (o[29:28] == 2'b11) o[29:26] = env.seg;
                    if (o[35:32] == M_LDST && env.lock) o[35:32] = M_LDSTL;
                    if (o[16]) ops[i].val = big;
                end
                ID_LIMM: begin
                    big = {o[35:20], o[15:0]};
                    ops[i].val = big;
                end
                default: if (o[35]) begin
                    ops[i].val = {{15{o[16]}}, o[16:0]};
                    if (o[34:33] == 2'b10) begin                // LDK, LDKD: counted in operands
                        if (o[32] && env.d32) ops[i].val = {{14{o[16]}}, o[16:0], 1'b0} | 32'(o[0]);
                        if (o[23:22] == 2'd3) o[23:22] = d;
                        o[21:17] = sub_reg(o[21:17]);
                    end
                end
            endcase
            ops[i].op = o;
        end
    end
endmodule
