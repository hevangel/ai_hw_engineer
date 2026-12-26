// The field parser never looks at bits behind the field: two streams that agree in the
// first need bits give the same result. Together with "take only if need <= received" in
// the decoder this proves that the division of the stream into words does not matter.
module intel_43201_field_props (
    input logic [2:0]  phase,
    input logic [1:0]  order,
    input logic [5:0]  cls,
    input logic [1:0]  sel_mode,
    input logic        present,
    input logic        long,
    input logic [31:0] a,
    input logic [31:0] b
);
    logic [4:0]  need_a, need_b;
    logic [1:0]  order_a, order_b, refs_a, refs_b;
    logic [8:0]  sizes_a, sizes_b, opnds_a, opnds_b;
    logic        branch_a, branch_b;
    logic [5:0]  cls_a, cls_b;
    logic [7:0]  number_a, number_b;
    logic [1:0]  mode_a, mode_b, sel_a, sel_b, kind_a, kind_b;
    logic        long_a, long_b, abs_a, abs_b;
    logic [7:0]  as_a, as_b;
    logic [15:0] disp_a, disp_b;
    logic [31:0] seen;

    intel_43201_field dut_a (
        .phase_i(phase), .order_i(order), .cls_i(cls), .sel_mode_i(sel_mode), .direct_present_i(present),
        .direct_long_i(long), .window_i(a), .need_o(need_a), .order_o(order_a), .sizes_o(sizes_a),
        .branch_o(branch_a), .cls_o(cls_a), .opnds_o(opnds_a), .refs_o(refs_a), .number_o(number_a), .ref_mode_o(mode_a), .sel_mode_o(sel_a), .long_o(long_a), .kind_o(kind_a),
        .as_o(as_a), .disp_o(disp_a), .absolute_o(abs_a));
    intel_43201_field dut_b (
        .phase_i(phase), .order_i(order), .cls_i(cls), .sel_mode_i(sel_mode), .direct_present_i(present),
        .direct_long_i(long), .window_i(b), .need_o(need_b), .order_o(order_b), .sizes_o(sizes_b),
        .branch_o(branch_b), .cls_o(cls_b), .opnds_o(opnds_b), .refs_o(refs_b), .number_o(number_b), .ref_mode_o(mode_b), .sel_mode_o(sel_b), .long_o(long_b), .kind_o(kind_b),
        .as_o(as_b), .disp_o(disp_b), .absolute_o(abs_b));

    assign seen = (32'd1 << need_a) - 32'd1;

    always_comb begin
        // Enough for the 32-bit refill of the fetch unit, with a 64-bit buffer
        assert (need_a <= 5'd28);
        if (((a ^ b) & seen) == 32'd0) begin
            assert (need_a == need_b);
            assert (as_a == as_b && disp_a == disp_b && kind_a == kind_b);
            if (phase == 3'd0) assert ({order_a, sizes_a, branch_a, cls_a} == {order_b, sizes_b, branch_b, cls_b});
            if (phase == 3'd1) assert ({opnds_a, refs_a} == {opnds_b, refs_b});
            if (phase == 3'd2) assert (mode_a == mode_b && sel_a == sel_b && long_a == long_b);
            if (phase == 3'd6) assert (abs_a == abs_b);
            if (phase == 3'd7) assert (number_a == number_b);
        end
        // Every class code is defined
        if (phase == 3'd0) assert (cls_a != 6'd63);
        cover (phase == 3'd5 && need_a == 5'd28);
        cover (phase == 3'd0 && need_a == 5'd4 && a != b && ((a ^ b) & seen) == 32'd0);
        cover (phase == 3'd7 && number_a == 8'd0 && need_a == 5'd5 && cls == 6'd5);
        cover (phase == 3'd1 && order == 2'd3 && opnds_a[5:3] == 3'd5);
        cover (phase == 3'd6 && need_a == 5'd17);
    end
endmodule
