// Lines that left the instruction and prefetch caches while instructions from
// them may still be in the byte queue or the reorder buffer. A store into such
// a line must also discard what is younger (data sheet 18522F sec. 8.4).
module k5_gone
    import k5_pkg::*;
#(
    parameter int N = 16,
    parameter int LIFE = 60             // more instructions than can be under way
) (
    input  logic        clk, rst_n,
    input  logic        ev,             // the instruction cache replaces this line
    input  logic [31:5] ev_pa,
    input  logic [1:0]  pc_v,           // prefetch lines
    input  logic [1:0][31:5] pc_pa,
    input  logic [1:0]  saved,          // the prefetch line of the last clock is in the instruction cache
    output logic [1:0]  pq_v,           // prefetch lines of the last clock
    output logic [1:0][31:5] pq_pa,
    input  logic [2:0]  t_n,            // instructions retired in this clock
    input  logic        clear,          // everything under way is discarded in this clock
    input  logic [1:0][31:5] look,
    output logic        hit
);
    typedef struct packed {logic v; logic [31:5] pa; logic [5:0] age;} ent_t;
    ent_t e [N];
    logic any;                          // more lines than entries: match everything
    logic [5:0] anyage;
    always_comb begin
        hit = any;
        for (int k = 0; k < 2; k++) begin
            for (int i = 0; i < N; i++) if (e[i].v && e[i].pa == look[k]) hit = 1;
            for (int i = 0; i < 2; i++) if (pq_v[i] && pq_pa[i] == look[k]) hit = 1;
        end
    end
    always_ff @(posedge clk) begin
        logic [2:0] nv;
        logic [2:0][31:5] np;
        logic full;
        logic [N-1:0] used;
        nv = {ev, 2'b00}; np = {ev_pa, pq_pa}; full = 0; used = '0;
        for (int i = 0; i < 2; i++) nv[i] = pq_v[i] && !(pc_v[i] && pc_pa[i] == pq_pa[i]) && !saved[i];
        pq_v <= pc_v; pq_pa <= pc_pa;
        for (int i = 0; i < N; i++) if (e[i].v) begin
            if (e[i].age >= 6'(LIFE)) e[i].v <= 0;
            e[i].age <= e[i].age + 6'(t_n);
        end
        if (any) begin
            if (anyage >= 6'(LIFE)) any <= 0;
            anyage <= anyage + 6'(t_n);
        end
        if (clear) begin
            for (int i = 0; i < N; i++) e[i].v <= 0;
            any <= 0;
        end
        for (int k = 0; k < 3; k++) if (nv[k]) begin
            full = 1;
            // A loop leaves the same lines again and again.
            for (int i = 0; i < N; i++) if (e[i].v && e[i].pa == np[k]) begin
                full = 0; e[i].v <= 1; e[i].age <= 0;
            end
            for (int i = 0; i < N; i++) if (full && !e[i].v && !used[i]) begin
                full = 0; used[i] = 1; e[i] <= '{1'b1, np[k], 6'd0};
            end
            if (full) begin any <= 1; anyage <= 0; end
        end
        if (!rst_n) begin
            for (int i = 0; i < N; i++) e[i].v <= 0;
            any <= 0; pq_v <= 0;
        end
    end
endmodule
