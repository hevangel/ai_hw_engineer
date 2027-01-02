// Formal verification harness for rt620_rt625_muldiv
// Verifies handshake completion, multiply edge cases, div-by-zero, and exact
// SPARC V8 64/32 division saturation/clamping rules via symbolic case selection.
module rt620_rt625_formal_muldiv (
    input logic clk
);
    (* anyconst *) logic [3:0] case_sel;

    logic        rst_n;
    logic        start;
    logic        is_div;
    logic        is_signed;
    logic [31:0] op_a, op_b, y_in;
    logic        busy, done;
    logic [31:0] res_lo, res_hi;
    logic        div_ovf, div_zero;

    logic [31:0] exp_lo, exp_hi;
    logic        exp_ovf, exp_zero;
    logic [6:0]  exp_lat;

    always_comb begin
        assume(case_sel < 4'd11);
        is_div    = 1'b0;
        is_signed = 1'b0;
        op_a      = 32'd0;
        op_b      = 32'd0;
        y_in      = 32'd0;
        exp_lo    = 32'd0;
        exp_hi    = 32'd0;
        exp_ovf   = 1'b0;
        exp_zero  = 1'b0;
        exp_lat   = 7'd34;

        case (case_sel)
            4'd0: begin // UMUL 0xFFFFFFFF * 0xFFFFFFFF
                op_a = 32'hFFFF_FFFF; op_b = 32'hFFFF_FFFF;
                exp_hi = 32'hFFFF_FFFE; exp_lo = 32'h0000_0001; exp_lat = 7'd34;
            end
            4'd1: begin // SMUL INT32_MIN * -1
                is_signed = 1'b1; op_a = 32'h8000_0000; op_b = 32'hFFFF_FFFF;
                exp_hi = 32'h0000_0000; exp_lo = 32'h8000_0000; exp_lat = 7'd34;
            end
            4'd2: begin // SMUL INT32_MIN * 1
                is_signed = 1'b1; op_a = 32'h8000_0000; op_b = 32'd1;
                exp_hi = 32'hFFFF_FFFF; exp_lo = 32'h8000_0000; exp_lat = 7'd34;
            end
            4'd3: begin // SMUL INT32_MIN * INT32_MIN
                is_signed = 1'b1; op_a = 32'h8000_0000; op_b = 32'h8000_0000;
                exp_hi = 32'h4000_0000; exp_lo = 32'h0000_0000; exp_lat = 7'd34;
            end
            4'd4: begin // SMUL -1 * 0
                is_signed = 1'b1; op_a = 32'hFFFF_FFFF; op_b = 32'd0;
                exp_hi = 32'd0; exp_lo = 32'd0; exp_lat = 7'd34;
            end
            4'd5: begin // UDIV by zero
                is_div = 1'b1; op_a = 32'd123; op_b = 32'd0;
                exp_zero = 1'b1; exp_lat = 7'd1;
            end
            4'd6: begin // UDIV UINT64_MAX / 1 -> clamp FFFFFFFF, ovf=1
                is_div = 1'b1; y_in = 32'hFFFF_FFFF; op_a = 32'hFFFF_FFFF; op_b = 32'd1;
                exp_lo = 32'hFFFF_FFFF; exp_ovf = 1'b1; exp_lat = 7'd66;
            end
            4'd7: begin // SDIV INT64_MIN / -1 -> clamp 7FFFFFFF, ovf=1
                is_div = 1'b1; is_signed = 1'b1; y_in = 32'h8000_0000; op_a = 32'd0; op_b = 32'hFFFF_FFFF;
                exp_lo = 32'h7FFF_FFFF; exp_ovf = 1'b1; exp_lat = 7'd66;
            end
            4'd8: begin // SDIV INT64_MIN / 1 -> clamp 80000000, ovf=1
                is_div = 1'b1; is_signed = 1'b1; y_in = 32'h8000_0000; op_a = 32'd0; op_b = 32'd1;
                exp_lo = 32'h8000_0000; exp_ovf = 1'b1; exp_lat = 7'd66;
            end
            4'd9: begin // SDIV (-2^31) / 1 -> exact 80000000, ovf=0
                is_div = 1'b1; is_signed = 1'b1; y_in = 32'hFFFF_FFFF; op_a = 32'h8000_0000; op_b = 32'd1;
                exp_lo = 32'h8000_0000; exp_ovf = 1'b0; exp_lat = 7'd66;
            end
            default: begin // UDIV 0x1_0000_0000 / 2 -> exact 0x8000_0000, ovf=0
                is_div = 1'b1; y_in = 32'd1; op_a = 32'd0; op_b = 32'd2;
                exp_lo = 32'h8000_0000; exp_ovf = 1'b0; exp_lat = 7'd66;
            end
        endcase
    end

    rt620_rt625_muldiv dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .start     (start),
        .is_div    (is_div),
        .is_signed (is_signed),
        .op_a      (op_a),
        .op_b      (op_b),
        .y_in      (y_in),
        .busy      (busy),
        .done      (done),
        .res_lo    (res_lo),
        .res_hi    (res_hi),
        .div_ovf   (div_ovf),
        .div_zero  (div_zero)
    );

    reg [6:0] cyc = 7'd0;
    assign rst_n = (cyc >= 7'd2);
    assign start = (cyc == 7'd2);

    always @(posedge clk) begin
        cyc <= cyc + 7'd1;
        if (cyc >= 7'd3) begin
            if (cyc == (7'd2 + exp_lat)) begin
                assert(done);
                assert(!busy);
                assert(div_zero == exp_zero);
                if (!exp_zero) begin
                    assert(res_lo == exp_lo);
                    assert(div_ovf == exp_ovf);
                    if (!is_div) assert(res_hi == exp_hi);
                end
                cover(case_sel == 4'd0);
                cover(case_sel == 4'd7);
                cover(case_sel == 4'd9);
            end else begin
                assert(!done);
            end
        end
    end
endmodule
