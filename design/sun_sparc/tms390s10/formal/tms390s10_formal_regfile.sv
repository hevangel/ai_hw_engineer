// Formal verification harness for tms390s10_regfile (NWINDOWS=7)
// Proves %g0==0 always, o<->i aliasing across all 7 windows incl. 6<->0 wrap,
// and local register isolation.
module tms390s10_formal_regfile (
    input logic        clk,
    input logic        we,
    input logic [4:0]  w_cwp,
    input logic [4:0]  w_reg,
    input logic [31:0] wdata,
    input logic [4:0]  r_cwp,
    input logic [4:0]  r1,
    input logic [4:0]  r2,
    input logic [4:0]  r3
);
    localparam int NW = 7;

    logic [31:0] rdata1, rdata2, rdata3;

    // Symbolic window/register pair for aliasing check
    (* anyconst *) logic [2:0]  win_a;
    (* anyconst *) logic [2:0]  idx_k; // 0..7
    logic [4:0] win_next;
    logic [4:0] alias_r_cwp;
    logic [4:0] alias_r1, alias_r2, alias_r3;
    logic       check_phase;

    assign win_next = (win_a == 3'd6) ? 5'd0 : {2'b00, win_a + 3'd1};

    tms390s10_regfile #(.NWINDOWS(NW)) dut (
        .clk    (clk),
        .r_cwp  (alias_r_cwp),
        .r1     (alias_r1),
        .r2     (alias_r2),
        .r3     (alias_r3),
        .rdata1 (rdata1),
        .rdata2 (rdata2),
        .rdata3 (rdata3),
        .we     (we),
        .w_cwp  (w_cwp),
        .w_reg  (w_reg),
        .wdata  (wdata)
    );

    reg f_past_valid = 1'b0;
    reg [31:0] shadow_g0 = 32'd0;
    reg        wrote_o = 1'b0;
    reg [31:0] saved_o = 32'd0;
    reg        wrote_l = 1'b0;
    reg [31:0] saved_l = 32'd0;
    reg [2:0]  cycle = 3'd0;

    always_comb begin
        assume(win_a < 3'd7);
        assume(w_cwp < 5'd7);
        assume(r_cwp < 5'd7);

        if (cycle == 3'd1) begin
            // Check %i[k] of win_a equals %o[k] of (win_a+1) mod 7
            alias_r_cwp = {2'b00, win_a};
            alias_r1    = 5'd24 + {2'b00, idx_k};
            alias_r2    = 5'd0;
            alias_r3    = 5'd16 + {2'b00, idx_k};
        end else if (cycle == 3'd2) begin
            // Check %o[k] of win_next
            alias_r_cwp = win_next;
            alias_r1    = 5'd8 + {2'b00, idx_k};
            alias_r2    = 5'd0;
            alias_r3    = 5'd16 + {2'b00, idx_k};
        end else begin
            alias_r_cwp = r_cwp;
            alias_r1    = r1;
            alias_r2    = r2;
            alias_r3    = r3;
        end
    end

    always @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (cycle < 3'd4) cycle <= cycle + 3'd1;

        // %g0 is always 0 regardless of writes
        if (alias_r1 == 5'd0) assert(rdata1 == 32'd0);
        if (alias_r2 == 5'd0) assert(rdata2 == 32'd0);
        if (alias_r3 == 5'd0) assert(rdata3 == 32'd0);

        if (cycle == 3'd0) begin
            assume(we && w_cwp == {2'b00, win_a} && w_reg == (5'd24 + {2'b00, idx_k}));
            wrote_o <= 1'b1;
            saved_o <= wdata;
        end else if (cycle == 3'd1) begin
            // Writing win_a.%i[k] is immediately visible on win_a.%i[k]
            assert(rdata1 == saved_o);
            // Write win_next.%l[k] and verify win_a.%l[k] is untouched
            assume(we && w_cwp == win_next && w_reg == (5'd16 + {2'b00, idx_k}));
            wrote_l <= 1'b1;
            saved_l <= rdata3;
        end else if (cycle == 3'd2) begin
            // win_next.%o[k] aliases win_a.%i[k] (including wrap 6 -> 0!)
            assert(rdata1 == saved_o);
            assert(rdata2 == 32'd0);
            // Allow idle or %g0 write only, so win_a.%i[k] and win_a.%l[k] remain intact for cycle 3
            assume(!we || (w_reg == 5'd0));
        end else if (cycle == 3'd3) begin
            // Verify writing win_next.%l[k] didn't disturb win_a.%i[k]
            assume(r_cwp == {2'b00, win_a} && r1 == (5'd24 + {2'b00, idx_k}) && r3 == (5'd16 + {2'b00, idx_k}));
            assume(!we || (w_reg == 5'd0));
            assert(rdata1 == saved_o);
            assert(rdata3 == saved_l);
            cover(win_a == 3'd6 && saved_o != 32'd0);
        end
    end
endmodule
