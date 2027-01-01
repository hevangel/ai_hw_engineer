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
endmodule
