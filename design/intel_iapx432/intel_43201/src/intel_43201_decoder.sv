// iAPX 43201 instruction decoder: takes the instruction stream field by field, at most one
// field a clock, and hands over one complete instruction at a time.
// Source: 171860-004 chapters 7 and 11; spec/spec.md sections 3 and 4.1.
//
// Parts of a record that the instruction does not use are 0.
module intel_43201_decoder (
`ifdef FORMAL
    output logic [3:0]   f_state_o,
    output logic [1:0]   f_ref_o,
    output logic [1:0]   f_refs_o,
`endif
    input  logic         clk,
    input  logic         rst_n,

    // Stream from intel_43201_fetch
    input  logic         restart_i,        // drop everything; the stream starts again at ip_i
    input  logic [15:0]  ip_i,
    input  logic [31:0]  window_i,         // next bit is bit 0; bits that are not there are 0
    input  logic [6:0]   avail_i,          // bits received
    input  logic         end_i,            // no more bits will come: end of the object
    input  logic         bus_error_i,      // no more bits will come: bus error
    output logic [4:0]   take_o,           // bits used in this clock

    // Decoded instruction, held until ready_i
    output logic         valid_o,
    input  logic         ready_i,
    output logic [15:0]  ip_o,             // its first bit
    output logic [8:0]   length_o,         // bits, at most 272
    // Exactly one of these is 1 if it cannot be executed; the other outputs do not count then
    output logic         undefined_o,      // undefined opcode
    output logic         fetch_fault_o,    // the object ends inside the instruction
    output logic         fetch_error_o,    // bus error inside the instruction

    output logic [7:0]   operator_o,       // number from intel_43201_tables
    // Operand 1 is in the lowest bits; codes in intel_43201_tables
    output logic [8:0]   size_o,
    output logic [8:0]   opnd_o,
    output logic         branch_o,
    output logic         absolute_o,
    output logic [15:0]  target_o,         // absolute, or signed distance from ip_o
    // Data references 1 to 3; reference 1 is in the lowest bits
    output logic [5:0]   mode_o,           // as in the instruction
    output logic [5:0]   sel_mode_o,
    output logic [23:0]  sel_as_o,
    output logic [47:0]  sel_disp_o,
    output logic [47:0]  direct_o,
    output logic [5:0]   base_kind_o,      // 0 none, 1 stack, 2 intrasegment, 3 general
    output logic [23:0]  base_as_o,
    output logic [47:0]  base_disp_o,
    output logic [5:0]   index_kind_o,
    output logic [23:0]  index_as_o,
    output logic [47:0]  index_disp_o
);

    typedef enum logic [3:0] {
        StClass, StFormat, StHead, StSel, StDirect, StBase, StIndex, StBranch, StOpcode, StDone
    } state_e;

    state_e      state_q, state_d, after_refs;
    logic        branch_next;
    logic [5:0]  cls_q;
    logic [1:0]  order_q, refs_q, ref_q;
    logic        long_q;
    logic        go, stop;
    logic [2:0]  phase;
    logic [1:0]  mode, sel_mode;
    logic        last_ref;

    logic [4:0]  need;
    logic [1:0]  f_order, f_refs;
    logic [8:0]  f_sizes, f_opnds;
    logic        f_branch;
    logic [5:0]  f_cls;
    logic [7:0]  f_number;
    logic [1:0]  f_ref_mode, f_sel_mode, f_kind;
    logic        f_long, f_absolute;
    logic [7:0]  f_as;
    logic [15:0] f_disp;

`ifdef FORMAL
    assign f_state_o = state_q;
    assign f_ref_o   = ref_q;
    assign f_refs_o  = refs_q;
`endif

    // Reference that is being read
    assign mode     = mode_o[2*ref_q +: 2];
    assign sel_mode = sel_mode_o[2*ref_q +: 2];
    assign last_ref = ref_q + 2'd1 == refs_q;

    always_comb begin
        unique case (state_q)
            StClass:         phase = 3'd0;
            StFormat:        phase = 3'd1;
            StHead:          phase = 3'd2;
            StSel:           phase = 3'd3;
            StDirect:        phase = 3'd4;
            StBase, StIndex: phase = 3'd5;
            StBranch:        phase = 3'd6;
            default:         phase = 3'd7;
        endcase
    end

    // Modes: 00 scalar, 01 record item, 10 static array, 11 dynamic array. Only the static
    // array can leave out its direct value, only the dynamic array never has one.
    intel_43201_field u_field (
        .phase_i(phase), .order_i(order_q), .cls_i(cls_q), .sel_mode_i(sel_mode),
        .direct_present_i(!mode[1] || long_q), .direct_long_i(long_q), .window_i(window_i),
        .need_o(need), .order_o(f_order), .sizes_o(f_sizes), .branch_o(f_branch), .cls_o(f_cls),
        .opnds_o(f_opnds), .refs_o(f_refs), .number_o(f_number),
        .ref_mode_o(f_ref_mode), .sel_mode_o(f_sel_mode), .long_o(f_long), .kind_o(f_kind), .as_o(f_as),
        .disp_o(f_disp), .absolute_o(f_absolute));

    assign valid_o = state_q == StDone;
    assign go      = !valid_o && {2'b00, need} <= avail_i;
    assign stop    = !valid_o && !go && (end_i || bus_error_i);
    assign take_o  = (go && !restart_i) ? need : 5'd0;

    // What follows the data references
    assign branch_next = (state_q == StClass) ? f_branch : branch_o;
    assign after_refs  = branch_next ? StBranch : StOpcode;

    always_comb begin
        state_d = state_q;
        unique case (state_q)
            StClass:  state_d = (f_order == 2'd0) ? after_refs : StFormat;
            StFormat: state_d = (f_refs == 2'd0) ? after_refs : StHead;
            StHead:   state_d = StSel;
            StSel:    state_d = StDirect;
            StDirect: begin
                if (mode[0])      state_d = StBase;
                else if (mode[1]) state_d = StIndex;
                else              state_d = last_ref ? after_refs : StHead;
            end
            StBase: begin
                if (mode[1]) state_d = StIndex;
                else         state_d = last_ref ? after_refs : StHead;
            end
            StIndex:  state_d = last_ref ? after_refs : StHead;
            StBranch: state_d = StOpcode;
            StOpcode: state_d = StDone;
            default:  state_d = StDone;
        endcase
        if (!go) state_d = state_q;
        if (stop) state_d = StDone;
        if (valid_o && ready_i) state_d = StClass;
        if (restart_i) state_d = StClass;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state_q <= StClass;
            ip_o    <= 16'd0;
        end else begin
            state_q <= state_d;
            if (restart_i) ip_o <= ip_i;
            else if (valid_o && ready_i) ip_o <= ip_o + {7'd0, length_o};
        end

        if (!rst_n || restart_i || (valid_o && ready_i)) begin
            length_o      <= 9'd0;
            undefined_o   <= 1'b0;
            fetch_fault_o <= 1'b0;
            fetch_error_o <= 1'b0;
            operator_o    <= 8'd0;
            branch_o      <= 1'b0;
            absolute_o    <= 1'b0;
            target_o      <= 16'd0;
            cls_q         <= 6'd0;
            order_q       <= 2'd0;
            refs_q        <= 2'd0;
            ref_q         <= 2'd0;
            long_q        <= 1'b0;
            size_o        <= '0;
            opnd_o        <= '0;
            mode_o        <= '0;
            sel_mode_o    <= '0;
            sel_as_o      <= '0;
            sel_disp_o    <= '0;
            direct_o      <= '0;
            base_kind_o   <= '0;
            base_as_o     <= '0;
            base_disp_o   <= '0;
            index_kind_o  <= '0;
            index_as_o    <= '0;
            index_disp_o  <= '0;
        end else if (stop) begin
            fetch_fault_o <= !bus_error_i;
            fetch_error_o <= bus_error_i;
        end else if (go) begin
            length_o <= length_o + {4'd0, need};
            unique case (state_q)
                StClass: begin
                    cls_q     <= f_cls;
                    order_q   <= f_order;
                    branch_o  <= f_branch;
                    size_o    <= f_sizes;
                end
                StFormat: begin
                    refs_q <= f_refs;
                    opnd_o <= f_opnds;
                end
                StHead: begin
                    mode_o[2*ref_q +: 2]     <= f_ref_mode;
                    sel_mode_o[2*ref_q +: 2] <= f_sel_mode;
                    long_q            <= f_long;
                end
                StSel: begin
                    sel_as_o[8*ref_q +: 8]   <= f_as;
                    sel_disp_o[16*ref_q +: 16] <= f_disp;
                end
                StDirect: direct_o[16*ref_q +: 16] <= f_disp;
                StBase: begin
                    base_kind_o[2*ref_q +: 2] <= f_kind;
                    base_as_o[8*ref_q +: 8]   <= f_as;
                    base_disp_o[16*ref_q +: 16] <= f_disp;
                end
                StIndex: begin
                    index_kind_o[2*ref_q +: 2] <= f_kind;
                    index_as_o[8*ref_q +: 8]   <= f_as;
                    index_disp_o[16*ref_q +: 16] <= f_disp;
                end
                StBranch: begin
                    absolute_o <= f_absolute;
                    target_o   <= f_disp;
                end
                default: begin
                    operator_o  <= f_number;
                    undefined_o <= f_number == 8'd0;
                end
            endcase
            if (state_d == StHead && state_q != StFormat) ref_q <= ref_q + 2'd1;
        end
    end

endmodule
