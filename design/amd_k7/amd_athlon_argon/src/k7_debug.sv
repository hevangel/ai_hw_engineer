// Breakpoints: accesses and the next instruction against DR0 to DR3 (specification 8.15).
module k7_debug
    import k7_pkg::*;
(
    input  logic             clk, rst_n,
    input  logic [7:0][31:0] dr,
    input  logic             de,                // CR4.DE: there are breakpoints of ports
    input  dacc_t [2:0]       acc,               // accesses of the AGUs
    input  logic             clear,             // the instruction is complete, or starts again
    input  logic [31:0]      code,              // linear address of the next instruction
    output logic [3:0]       met,               // by an access since `clear`; also without enable bits
    output logic [3:0]       here,              // one clock after `code`
    output logic [3:0]       on
);
    dacc_t [2:0]       a;
    logic [3:0]       now;
    logic [3:0][1:0]  rw;
    logic [3:0][2:0]  more;                     // bytes behind the first one. ASSUMPTION A106
    always_comb
        for (int i = 0; i < 4; i++) begin
            rw[i]   = dr[7][16 + 4 * i +: 2];
            on[i]   = dr[7][2 * i +: 2] != 2'd0;
            unique case (dr[7][18 + 4 * i +: 2])
                2'd0:    more[i] = 3'd0;
                2'd1:    more[i] = 3'd1;
                default: more[i] = 3'd3;
            endcase
            now[i] = 1'b0;
            for (int p = 0; p < 3; p++) begin
                logic [31:0] from, d, e;
                logic        kind;
                from = dr[i] & ~32'(more[i]);
                d    = a[p].lin - from;
                e    = from - a[p].lin;
                kind = a[p].io ? rw[i] == 2'd2 && de : a[p].seg != 3'd6 && (rw[i] == 2'd3 || (rw[i] == 2'd1 && a[p].wr));
                if (a[p].v && kind && (d <= 32'(more[i]) || e < (32'd1 << a[p].msz))) now[i] = 1'b1;
            end
        end
    always_ff @(posedge clk) begin
        a   <= acc;
        met <= met | now;
        for (int i = 0; i < 4; i++) here[i] <= rw[i] == 2'd0 && dr[i] == code;
        if (clear) met <= '0;
        if (!rst_n || clear) for (int p = 0; p < 3; p++) a[p].v <= 1'b0;
        if (!rst_n) met <= '0;
    end
`ifdef FORMAL
    logic f_on, past;
    initial f_on = 1'b0;
    initial past = 1'b0;
    always_ff @(posedge clk) begin f_on <= 1'b1; past <= rst_n; end
    // An access and a breakpoint meet exactly if they have a byte in common. Any byte, any access, any breakpoint
    logic [31:0] f_b;
    logic [1:0]  f_p, f_i;
    always_ff @(posedge clk) {f_b, f_p, f_i} <= {acc[0].lin, acc[1].lin[3:0]};       // arbitrary
    function automatic logic f_acc(dacc_t x);
        return 32'(f_b - x.lin) < (32'd1 << x.msz);
    endfunction
    function automatic logic f_kind(dacc_t x, logic [1:0] r);
        if (!x.v) return 1'b0;
        if (x.io) return r == 2'b10 && de;
        return x.seg != 3'd6 && (r == 2'b11 || (r == 2'b01 && x.wr));
    endfunction
    logic [1:0]  f_r;
    logic [2:0]  f_len;                         // 1, 2 or 4 bytes, aligned
    logic        f_bp;
    always_comb begin
        f_r   = dr[7][16 + 4 * f_i +: 2];
        f_len = dr[7][19 + 4 * f_i] ? 3'd4 : dr[7][18 + 4 * f_i] ? 3'd2 : 3'd1;
        f_bp  = (f_b & ~32'(f_len - 3'd1)) == (dr[f_i] & ~32'(f_len - 3'd1));
    end
    logic [3:0] f_was;
    always_ff @(posedge clk) f_was <= rst_n && !clear ? now : '0;
    always_comb begin
        assume (rst_n == f_on);
        for (int p = 0; p < 3; p++) assume (a[p].msz <= 3'd3);
        if (f_p != 2'd3 && f_bp && f_acc(a[f_p]) && f_kind(a[f_p], f_r)) assert (now[f_i]);
        // The other way: with one access, the byte where the later of both begins is in both
        if (now[f_i] && !a[1].v && !a[2].v && f_b == (32'(a[0].lin - (dr[f_i] & ~32'(f_len - 3'd1))) < 32'(f_len) ? a[0].lin : dr[f_i] & ~32'(f_len - 3'd1)))
            assert (f_bp && f_acc(a[0]) && f_kind(a[0], f_r));
        if (past) assert ((f_was & ~met) == '0);
    end
    (* keep *) logic cov;
    assign cov = past && met == 4'b1010;
`endif
endmodule
