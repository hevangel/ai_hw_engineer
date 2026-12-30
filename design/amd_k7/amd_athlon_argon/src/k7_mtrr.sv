// Memory types: the registers MTRR, PAT, SYSCFG and TOP_MEM, and the type of a page (specification 9.6).
//
// WRMSR and RDMSR come with the microcode of step 7; until then the registers are only written through `we`.
module k7_mtrr
    import k7_pkg::*;
#(
    parameter int N = 2                         // questions per clock
) (
    input  logic                clk, rst_n,
    input  logic                cd,             // CR0.CD
    // Registers
    input  logic                we,
    input  logic [31:0]         a,
    input  logic [63:0]         d,
    output logic [63:0]         q,
    output logic                known, bad,     // the register exists; `d` must not be written to it
    output logic                changed,        // the TLBs have to be flushed
    // The type of a page
    input  page_t [N-1:0]       page,
    input  logic [N-1:0][2:0]   pat,            // PAT, PCD, PWT
    input  logic                flat,           // no paging: only the MTRRs count
    input  logic [N-1:0]        four,           // `whole` is for 4 MB, not for 2 MB
    output mem_t [N-1:0]        mem,
    output logic [N-1:0]        whole           // no range ends inside the large page (TOP_MEM can not)
);
    typedef logic [2:0] mt_t;                   // as in the registers; 7 is UC- in the PAT
    logic [7:0][35:12]     base, mask;
    mt_t [7:0]             vt;
    logic [7:0]            vv;
    logic                  e, fe;
    mt_t                   dt;
    logic [87:0][4:0]      fix;                 // RdMem, WrMem, type
    mt_t [7:0]             pa;
    logic                  fix_en, mod_en, var_en;
    logic [35:23]          tom;

    function automatic logic ok_type(logic [7:0] x);
        return x inside {8'd0, 8'd1, 8'd4, 8'd5, 8'd6};
    endfunction

    // ---- Registers ----
    logic       is_var, is_fix;
    logic [2:0] vi;
    logic [6:0] fi;                             // the first of eight ranges
    always_comb begin
        is_var = a[31:4] == 28'h20; vi = a[3:1];
        is_fix = 1'b1; fi = '0;
        unique case (a)
            32'h250: fi = 7'd0;
            32'h258: fi = 7'd8;
            32'h259: fi = 7'd16;
            default: begin is_fix = a[31:3] == 29'h4d; fi = 7'd24 + {1'b0, a[2:0], 3'd0}; end
        endcase
        known = 1'b1; bad = 1'b0; q = '0;
        if (is_var) begin
            q   = a[0] ? {28'd0, mask[vi], vv[vi], 11'd0} : {28'd0, base[vi], 9'd0, vt[vi]};
            bad = d[63:36] != '0 || (a[0] ? d[10:0] != '0 : d[11:8] != '0 || !ok_type(d[7:0]));
        end else if (is_fix) begin
            for (int i = 0; i < 8; i++) begin
                q[8 * i +: 8] = {3'd0, fix[fi + 7'(i)]};
                if (!mod_en) q[8 * i + 3 +: 2] = '0;
                if (!ok_type(d[8 * i +: 8] & 8'he7)) bad = 1'b1;
            end
        end else unique case (a)
            32'h0fe: begin q = 64'h508; bad = 1'b1; end
            32'h2ff: begin q = {52'd0, e, fe, 7'd0, dt}; bad = d[63:12] != '0 || d[9:8] != '0 || !ok_type(d[7:0]); end
            32'h277: for (int i = 0; i < 8; i++) begin
                q[8 * i +: 8] = {5'd0, pa[i]};
                if (!ok_type(d[8 * i +: 8]) && d[8 * i +: 8] != 8'd7) bad = 1'b1;
            end
            // ASSUMPTION A40
            32'hc0010010: begin q = {43'd0, var_en, mod_en, fix_en, 18'd0}; bad = {d[63:21], d[17:0]} != '0; end
            32'hc001001a: begin q = {28'd0, tom, 23'd0}; bad = {d[63:36], d[22:0]} != '0; end
            default: known = 1'b0;
        endcase
        changed = we && known && !bad;
    end
    always_ff @(posedge clk) begin
        if (changed) begin
            if (is_var) begin
                if (a[0]) begin mask[vi] <= d[35:12]; vv[vi] <= d[11]; end
                else begin base[vi] <= d[35:12]; vt[vi] <= d[2:0]; end
            end
            if (is_fix) for (int i = 0; i < 8; i++) begin
                fix[fi + 7'(i)][2:0] <= d[8 * i +: 3];
                if (mod_en) fix[fi + 7'(i)][4:3] <= d[8 * i + 3 +: 2];
            end
            if (a == 32'h2ff) begin e <= d[11]; fe <= d[10]; dt <= d[2:0]; end
            if (a == 32'h277) for (int i = 0; i < 8; i++) pa[i] <= d[8 * i +: 3];
            if (a == 32'hc0010010) {var_en, mod_en, fix_en} <= d[20:18];
            if (a == 32'hc001001a) tom <= d[35:23];
        end
        if (!rst_n) begin
            vv <= '0; base <= '0; mask <= '0; vt <= '0; e <= 1'b0; fe <= 1'b0; dt <= '0; fix <= '0; fix_en <= 1'b0; mod_en <= 1'b0; var_en <= 1'b0; tom <= '0;
            pa <= {3'd0, 3'd7, 3'd4, 3'd6, 3'd0, 3'd7, 3'd4, 3'd6};     // ASSUMPTION A41
        end
    end

    // ---- Types ----
    // OPT table 15. What is not listed is CD; UC of the page counts as CD, too, since the caches may have the line
    function automatic mtype_t both(mt_t p, mt_t m);
        unique case (p)
            3'd7:    return m == 3'd0 ? T_UC : T_CD;
            3'd1:    return T_WC;
            3'd4:    return m == 3'd0 ? T_UC : m inside {3'd4, 3'd6} ? T_WT : T_CD;
            3'd5:    return m == 3'd0 ? T_UC : m inside {3'd5, 3'd6} ? T_WP : T_CD;
            3'd6:    return mtype_t'(m);
            default: return m == 3'd0 ? T_UC : T_CD;                    // strong UC of the page: as UC-
        endcase
    endfunction
    // OPT table 16
    function automatic mem_t final_(mtype_t t, logic rd, logic wr, logic off);
        mem_t m;
        m = '{t: t, rd: rd, wr: wr};
        if (off) m.t = T_CD;                                            // forceCD
        else if (rd != wr) begin
            if (t inside {T_WB, T_WT} || (t == T_WP && !rd)) m.t = T_CD;
        end else if (!rd && t == T_WB) m.t = T_WT;                      // ASSUMPTION A41: this group is for devices
        return m;
    endfunction

    always_comb
        for (int n = 0; n < N; n++) begin
            logic        uc, wt, wb, other, any, low, rd, wr;
            mt_t         m;
            logic [6:0]  f;
            logic [35:12] part;
            part = four[n] ? 24'h3ff : 24'h1ff;
            low  = page[n][35:20] == '0;
            {uc, wt, wb, other} = '0;
            whole[n] = !(low || (page[n] & ~part) == '0);
            for (int i = 0; i < 8; i++) begin
                if (vv[i] && ((page[n] ^ base[i]) & mask[i]) == '0)
                    unique case (vt[i])
                        3'd0:    uc = 1'b1;
                        3'd4:    wt = 1'b1;
                        3'd6:    wb = 1'b1;
                        default: other = 1'b1;
                    endcase
                if (vv[i] && ((page[n] ^ base[i]) & mask[i] & ~part) == '0 && (mask[i] & part) != '0) whole[n] = 1'b0;
            end
            any = uc || wt || wb || other;
            // Only one type besides UC, or WT and WB. ASSUMPTION A41: anything else is UC
            m = wt ? 3'd4 : 3'd6;
            if (other) begin
                m = 3'd0;
                for (int i = 0; i < 8; i++) if (vv[i] && ((page[n] ^ base[i]) & mask[i]) == '0) m = m | vt[i];
                for (int i = 0; i < 8; i++) if (vv[i] && ((page[n] ^ base[i]) & mask[i]) == '0 && vt[i] != m) uc = 1'b1;
            end
            if (uc) m = 3'd0;
            if (!any) m = dt;
            f = page[n][19] == 1'b0 ? {4'd0, page[n][18:16]} : !page[n][18] ? {3'd1, page[n][17:14]} - 7'd8 : 7'd24 + {1'b0, page[n][17:12]};
            if (low && fe) m = fix[f][2:0];
            if (!e) m = 3'd0;
            // Memory or device. ASSUMPTION A40
            {rd, wr} = {2{low ? page[n][19:12] < 8'ha0 : var_en && page[n][35:23] < tom}};
            if (low && e && fe && fix_en) {rd, wr} = fix[f][4:3];
            mem[n] = final_(both(flat ? 3'd6 : pa[pat[n]], m), rd, wr, cd);
        end
endmodule
