// Data cache arrays: 8 Kbytes, 4 ways, 64 sets of 32 bytes, with linear tags
// (TRM 18524C sec. 2.3.2). Two read ports for the load/store units and one
// port for the memory unit, which owns the physical tags and all writes.
module k5_dcache
    import k5_pkg::*;
(
    input  logic        clk, rst_n,
    // Load/store ports
    input  logic [1:0][31:0] la,
    output logic [1:0]  hit,
    output ltag_t [1:0] ht,
    output logic [1:0][1:0] hway,
    output logic [1:0][63:0] hq,        // quadword at la
    // Memory unit
    input  logic [5:0]  mset,
    input  logic [1:0]  mway,
    output logic [255:0] mline,
    output ltag_t       mtag,
    input  logic        dwe,
    input  logic [31:0] dbe,
    input  logic [255:0] dwd,
    input  logic        twe,
    input  ltag_t       twd,
    input  logic        linv            // drop all linear tags
);
    logic [255:0] data [256];
    ltag_t tags [256];
    logic [255:0] tv;
    for (genvar p = 0; p < 2; p++) begin : port
        logic [3:0] h;
        ltag_t [3:0] t;
        for (genvar w = 0; w < 4; w++) begin : way
            assign t[w] = tags[{la[p][10:5], 2'(w)}];
            assign h[w] = tv[{la[p][10:5], 2'(w)}] && t[w].tag == la[p][31:11];
        end
        assign hit[p] = |h;
        assign hway[p] = h[1] ? 2'd1 : h[2] ? 2'd2 : h[3] ? 2'd3 : 2'd0;
        assign ht[p] = t[hway[p]];
        logic [255:0] l;
        assign l = data[{la[p][10:5], hway[p]}];
        assign hq[p] = l[{la[p][4:3], 6'b0} +: 64];
    end
    assign mline = data[{mset, mway}];
    always_comb begin mtag = tags[{mset, mway}]; mtag.v = tv[{mset, mway}]; end
    always_ff @(posedge clk) begin
        if (dwe) for (int i = 0; i < 32; i++) if (dbe[i]) data[{mset, mway}][8*i +: 8] <= dwd[8*i +: 8];
        if (twe) begin tags[{mset, mway}] <= twd; tv[{mset, mway}] <= twd.v; end
        if (linv || !rst_n) tv <= '0;
    end
endmodule
