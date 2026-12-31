// Future file and architectural file, for registers and flags (specification 8.3).
//
// The architectural file changes at retirement only. `restore` copies it into the future file in one clock.
module k7_ffile
    import k7_pkg::*;
(
    input  logic              clk, rst_n,
    input  logic [REGS-1:0][31:0] init,         // registers after reset
    input  reg_t [2:0][2:0]   rd,
    output src_t [2:0][2:0]   rs,
    output fsrc_t             fs,
    // A line is dispatched
    input  logic              disp,
    input  logic [4:0]        line,
    input  logic [2:0]        wr,
    input  reg_t [2:0]        wd,
    input  flags_t [2:0]      fw,
    // Results: 0 to 2 IEUs, 3 to 5 LEA, 6 and 7 loads
    input  res_t [7:0]        res,
    // A line retires
    input  logic [2:0]        ret, ret_dv,
    input  reg_t [2:0]        ret_d,
    input  logic [2:0][31:0]  ret_val,
    input  flags_t [2:0]      ret_fw, ret_f,
    input  logic              restore,
    output logic [REGS-1:0][31:0] arch,
    output flags_t            arch_f
);
    src_t [REGS-1:0] ff;
    fsrc_t           ff_f;

    // A result that arrives counts at once
    src_t [REGS-1:0] now;
    fsrc_t           now_f;
    always_comb begin
        now = ff; now_f = ff_f;
        for (int i = 0; i < 8; i++) if (res[i].v && !res[i].own) begin
            if (res[i].dv && res[i].d < 5'(REGS) && ff[res[i].d].pend && ff[res[i].d].tag == res[i].tag) begin
                now[res[i].d].pend = 1'b0;
                now[res[i].d].val  = res[i].data;
            end
            if (i < 3)
                for (int g = 0; g < 3; g++) if (ff_f.pend[g] && ff_f.tag[g] == res[i].tag) begin
                    now_f.pend[g] = 1'b0;
                    now_f.val = now_f.val & ~group_mask(3'(1 << g)) | res[i].f & group_mask(3'(1 << g));
                end
        end
        for (int k = 0; k < 3; k++)
            for (int i = 0; i < 3; i++) rs[k][i] = rd[k][i] < 5'(REGS) ? now[rd[k][i]] : '0;
        fs = now_f;
    end

    always_ff @(posedge clk) begin
        ff <= now; ff_f <= now_f;
        if (disp)
            for (int k = 0; k < 3; k++) begin
                if (wr[k] && wd[k] < 5'(REGS)) begin
                    ff[wd[k]].pend <= 1'b1; ff[wd[k]].tag <= '{line: line, place: 2'(k)};
                end
                for (int g = 0; g < 3; g++) if ((fw[k] & group_mask(3'(1 << g))) != '0) begin
                    ff_f.pend[g] <= 1'b1; ff_f.tag[g] <= '{line: line, place: 2'(k)};
                end
            end
        for (int k = 0; k < 3; k++) if (ret[k]) begin
            if (ret_dv[k] && ret_d[k] < 5'(REGS)) arch[ret_d[k]] <= ret_val[k];
            for (int b = 0; b < 6; b++) if (ret_fw[k][b]) arch_f[b] <= ret_f[k][b];
        end
        if (restore) begin
            for (int r = 0; r < REGS; r++) begin ff[r].pend <= 1'b0; ff[r].val <= arch[r]; end
            ff_f.pend <= '0; ff_f.val <= arch_f;
        end
        if (!rst_n) begin
            for (int r = 0; r < REGS; r++) begin ff[r].pend <= 1'b0; ff[r].val <= init[r]; end
            ff_f.pend <= '0; ff_f.val <= '0;
            arch <= init; arch_f <= '0;
        end
    end

`ifdef FORMAL
    // Part 0 proves the invariant. The others assume it and prove the rules
`ifndef F_PART
 `define F_PART 0
`endif
`define F_INV(x) if (`F_PART == 0) assert (x); else assume (x);
    // One arbitrary bit of one register, and one flag: what the reader gets is the value of the youngest writer, or its name
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_comb assume (rst_n == past);
    reg_t        f_r;
    logic [2:0]  f_b;                           // a flag
    logic [1:0]  f_g;                           // its group
    logic        g_wait, g_waitf;
    tag_t        g_tag, g_tagf;
    logic [4:0]  f_i;                           // the bit
    logic        g_val, n_val, g_arch, g_flag, n_flag, n_wait, n_waitf, g_archf;
    assign f_g = f_b == 3'd0 ? 2'd0 : f_b == 3'd5 ? 2'd2 : 2'd1;
    always_comb begin
        n_wait = g_wait; n_val = g_val; n_waitf = g_waitf; n_flag = g_flag;
        for (int i = 0; i < 8; i++) if (res[i].v && !res[i].own && g_wait && res[i].tag == g_tag && res[i].dv && res[i].d == f_r) begin
            n_wait = 1'b0; n_val = res[i].data[f_i];
        end
        for (int i = 0; i < 3; i++) if (res[i].v && !res[i].own && g_waitf && res[i].tag == g_tagf) begin
            n_waitf = 1'b0; n_flag = res[i].f[f_b];
        end
        // A value has one source (tb_core.sv checks what is assumed here); nothing is dispatched during the copy
        for (int i = 0; i < 8; i++) for (int j = 0; j < i; j++) assume (!(res[i].v && res[j].v && res[i].tag == res[j].tag && res[i].own == res[j].own));
        assume (!(disp && restore));
        for (int k = 0; k < 3; k++) assume (group_mask(groups(fw[k])) == fw[k]);
    end
    logic [31:0] f_zero;                        // the register after the reset
    assign f_zero = 32'(init >> {rd[0][0] < 5'(REGS) ? rd[0][0] : 5'd0, 5'd0});
    always_ff @(posedge clk) begin
        g_wait <= n_wait; g_val <= n_val; g_waitf <= n_waitf; g_flag <= n_flag;
        for (int k = 0; k < 3; k++) begin
            if (disp && wr[k] && wd[k] == f_r) begin g_wait <= 1'b1; g_tag <= '{line: line, place: 2'(k)}; end
            if (disp && fw[k][f_b]) begin g_waitf <= 1'b1; g_tagf <= '{line: line, place: 2'(k)}; end
            if (ret[k] && ret_dv[k] && ret_d[k] == f_r) g_arch <= ret_val[k][f_i];
            if (ret[k] && ret_fw[k][f_b]) g_archf <= ret_f[k][f_b];
        end
        if (restore) begin g_wait <= 1'b0; g_val <= g_arch; g_waitf <= 1'b0; g_flag <= g_archf; end
        if (!rst_n) begin
            f_i <= rd[1][0];
            f_r <= rd[0][0] < 5'(REGS) ? rd[0][0] : '0; f_b <= rd[0][1][2:0] < 3'd6 ? rd[0][1][2:0] : '0;
            {g_wait, g_waitf, g_flag, g_archf} <= '0;
            g_val <= f_zero[rd[1][0]]; g_arch <= f_zero[rd[1][0]];
        end
    end
    always_comb if (past) begin
        `F_INV(f_r < 5'(REGS) && f_b < 3'd6)
        `F_INV(ff[f_r].pend == g_wait && (g_wait ? ff[f_r].tag == g_tag : ff[f_r].val[f_i] == g_val))
        `F_INV(ff_f.pend[f_g] == g_waitf && (g_waitf ? ff_f.tag[f_g] == g_tagf : ff_f.val[f_b] == g_flag))
        `F_INV(arch[f_r][f_i] == g_arch && arch_f[f_b] == g_archf)
        if (`F_PART == 1) assert (fs.pend[f_g] == n_waitf && (n_waitf ? fs.tag[f_g] == g_tagf : fs.val[f_b] == n_flag));
        for (int k = 0; k < 3; k++) for (int o = 0; o < 3; o++) if (rd[k][o] == f_r && `F_PART == 2 + k)
            assert (rs[k][o].pend == n_wait && (n_wait ? rs[k][o].tag == g_tag : rs[k][o].val[f_i] == n_val));
    end
    (* keep *) logic cov;                       // a value that comes in the clock in which it is read, after a recovery
    logic f_restored;
    always_ff @(posedge clk) f_restored <= rst_n && (f_restored || restore);
    assign cov = past && f_restored && g_wait && !n_wait && rd[1][2] == f_r && n_val != g_arch;
`endif
endmodule
