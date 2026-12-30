// iAPX 43201 field parser (combinational): how long is the next field of the instruction,
// and what does it say?
// Source: 171860-004 chapter 11; spec/spec.md section 3.
//
// Bits of window_i behind the end of the received stream must be 0. need_o then never
// depends on them as long as it is not larger than the number of received bits, because
// every field is a prefix code (proved in formal/intel_43201_field_props.sv).
module intel_43201_field (
    input  logic [2:0]  phase_i,
    input  logic [1:0]  order_i,           // class decoded before
    input  logic [5:0]  cls_i,
    input  logic [1:0]  sel_mode_i,        // access selection mode of this reference
    input  logic        direct_present_i,  // a direct displacement, index or base follows
    input  logic        direct_long_i,
    input  logic [31:0] window_i,          // next bit of the stream is bit 0

    output logic [4:0]  need_o,            // 0 to 28 bits
    // PhClass
    output logic [1:0]  order_o,
    output logic [8:0]  sizes_o,
    output logic        branch_o,
    output logic [5:0]  cls_o,
    // PhFormat
    output logic [8:0]  opnds_o,
    output logic [1:0]  refs_o,
    // PhOpcode
    output logic [7:0]  number_o,
    // PhHead
    output logic [1:0]  ref_mode_o,
    output logic [1:0]  sel_mode_o,
    output logic        long_o,
    // PhSel, PhInd; PhDirect and PhBranch use disp_o only
    output logic [1:0]  kind_o,            // indirect reference: 1 stack, 2 intrasegment, 3 general
    output logic [7:0]  as_o,
    output logic [15:0] disp_o,
    output logic        absolute_o         // PhBranch
);

    localparam logic [2:0] PhClass  = 3'd0;
    localparam logic [2:0] PhFormat = 3'd1;
    localparam logic [2:0] PhHead   = 3'd2;
    localparam logic [2:0] PhSel    = 3'd3;
    localparam logic [2:0] PhDirect = 3'd4;
    localparam logic [2:0] PhInd    = 3'd5;
    localparam logic [2:0] PhBranch = 3'd6;
    localparam logic [2:0] PhOpcode = 3'd7;

    // General part: two length bits, access selector of 4 or 8 bits, displacement of 7 or 16
    logic [31:0] g;
    logic [4:0]  g_need;
    logic [7:0]  g_as;
    logic [15:0] g_disp, g_rest;
    logic [5:0]  unused;
    logic [2:0]  class_bits, format_bits, opcode_bits;

    intel_43201_tables u_tables (
        .window_i(window_i[5:0]), .order_i(order_i), .cls_i(cls_i), .class_bits_o(class_bits),
        .order_o(order_o), .sizes_o(sizes_o), .branch_o(branch_o), .cls_o(cls_o),
        .format_bits_o(format_bits), .opnds_o(opnds_o), .refs_o(refs_o),
        .opcode_bits_o(opcode_bits), .number_o(number_o));

    always_comb begin
        g      = (phase_i == PhInd) ? {2'b00, window_i[31:2]} : window_i;
        g_as   = g[0] ? g[9:2] : {4'b0000, g[5:2]};
        g_rest = g[0] ? g[25:10] : g[21:6];
        g_disp = g[1] ? g_rest : {9'd0, g_rest[6:0]};
        g_need = 5'd2 + (g[0] ? 5'd8 : 5'd4) + (g[1] ? 5'd16 : 5'd7);
        unused = g[31:26];

        ref_mode_o = window_i[1:0];
        sel_mode_o = window_i[3:2];
        long_o     = window_i[4] && ref_mode_o != 2'b11;
        absolute_o = window_i[0];
        kind_o     = 2'd0;
        as_o       = 8'd0;
        disp_o     = 16'd0;
        need_o     = 5'd0;

        unique case (phase_i)
            PhClass:  need_o = {2'b00, class_bits};
            PhFormat: need_o = {2'b00, format_bits};
            PhHead:   need_o = (ref_mode_o == 2'b11) ? 5'd4 : 5'd5;
            PhSel: begin
                unique case (sel_mode_i)
                    2'b00: begin as_o = {4'd0, window_i[3:0]}; need_o = 5'd4; end
                    2'b10: begin as_o = window_i[7:0]; need_o = 5'd8; end
                    2'b01: ;               // popped from the operand stack
                    2'b11: begin as_o = g_as; disp_o = g_disp; need_o = g_need; end
                endcase
            end
            PhDirect: begin
                if (direct_present_i) begin
                    disp_o = direct_long_i ? window_i[15:0] : {9'd0, window_i[6:0]};
                    need_o = direct_long_i ? 5'd16 : 5'd7;
                end
            end
            PhInd: begin
                if (window_i[0]) begin
                    kind_o = 2'd1;
                    need_o = 5'd1;
                end else if (window_i[1]) begin
                    kind_o = 2'd2;
                    disp_o = window_i[2] ? window_i[18:3] : {9'd0, window_i[9:3]};
                    need_o = 5'd3 + (window_i[2] ? 5'd16 : 5'd7);
                end else begin
                    kind_o = 2'd3;
                    as_o   = g_as;
                    disp_o = g_disp;
                    need_o = 5'd2 + g_need;
                end
            end
            PhBranch: begin
                disp_o = window_i[0] ? window_i[16:1] : {{6{window_i[10]}}, window_i[10:1]};
                need_o = window_i[0] ? 5'd17 : 5'd11;
            end
            PhOpcode: need_o = {2'b00, opcode_bits};
        endcase
    end

endmodule
