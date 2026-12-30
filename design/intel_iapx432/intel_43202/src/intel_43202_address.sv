// iAPX 43202 address unit: from an access selector and a displacement to a physical
// address, with every check of the access descriptor and the object descriptors.
// Sources: 171860-004 pp.3-6 to 3-12, 6-1 to 6-3, 7-27, 7-28, 9-5 to 9-26, 12-9 to 12-16;
// spec/spec.md, section 3.3. B numbers refer to the ledger there.
//
// One operation at a time, one bus access at a time. An access starts only after its
// checks. The unit holds the sixteen object registers S0 to S15, the operand addresses, SLOT
// and both object caches. ASSUMPTION: accesses, order and cache rules, B29, B30, B33, B34.
module intel_43202_address #(
    parameter int unsigned OBJECT_ENTRIES = 8,
    parameter int unsigned TABLE_ENTRIES  = 4
) (
`ifdef FORMAL
    output logic [4:0]   f_state_o, f_next_o,
    output logic         f_wait_o,
    output logic [3:0]   f_op_o,
    output logic [1:0]   f_part_o, f_operand_o, f_mode_o,
    output logic         f_change_o, f_half_o,
    output logic [15:0]  f_selector_o,
    output logic [25:0]  f_addr_o,
    output logic [2:0]   f_length_o, f_fin_length_o,
    output logic         f_fin_write_o, f_fin_other_o,
    output logic [145:0] f_reg_o,          // the register that the present state uses
    output logic         f_reg_valid_o,
    output logic [66:0]  f_last_o,
    output logic [31:0]  f_ad_o,
    output logic [23:0]  f_table_o,
    output logic [15:0]  f_table_length_o,
    output logic [11:0]  f_seg_o,
    output logic [23:0]  f_mark_addr_o,
    output logic [15:0]  f_mark_bits_o,
    output logic [3:0]   f_rec_valid_o, f_rec_read_o, f_rec_write_o,
    output logic [95:0]  f_rec_addr_o,
    output logic [11:0]  f_rec_length_o,
    output logic         f_slot_valid_o, f_slot_write_o,
    output logic [23:0]  f_slot_addr_o,
`endif
    input  logic         clk,
    input  logic         rst_n,

    // Operations. Each accepted one ends with one done_o.
    input  logic         op_valid_i,
    output logic         op_ready_o,
    input  logic [3:0]   op_i,             // Op* below
    input  logic [3:0]   reg_i,            // object register
    input  logic [1:0]   operand_i,
    input  logic [1:0]   part_i,           // 0 data, 1 access, 2 SLOT, 3 interconnect
    input  logic [2:0]   length_i,         // 0 to 4: 1, 2, 4, 8, 10 bytes
    input  logic [1:0]   mode_i,           // OpForm: 0 read, 1 write, 2 both. OpFlush: caches.
                                           // OpLoad, OpStore: 1 instructions, 2 operand stack
    input  logic         half_i,           // half of a read-modify-write
    input  logic         change_i,         // OpSelect: the descriptor is to be changed
    input  logic         test_i,           // OpResolve: the object must have type_i
    input  logic [4:0]   type_i,
    input  logic         base_i,           // OpResolve: go through a refinement
    input  logic         ict_i,            // OpResolve: must be an interconnect object
    input  logic [15:0]  selector_i,       // also handed on with a fault
    input  logic [15:0]  disp_i,           // displacement; index of a descriptor; length - 1
    input  logic [31:0]  ad_i,             // access descriptor; base address for OpBase
    input  logic [79:0]  data_i,

    output logic         done_o,
    output logic [79:0]  data_o,
    output logic         fault_o,
    output logic [15:0]  fault_code_o,
    output logic [15:0]  fault_selector_o, // for the fault data area
    output logic [15:0]  fault_disp_o,

    // Lengths in bytes: data parts of the context (S0) and the instruction object (S6)
    output logic [16:0]  context_length_o,
    output logic [16:0]  code_length_o,

    // To intel_43202_bus
    output logic         req_valid_o,
    input  logic         req_ready_i,
    output logic         req_other_o,
    output logic         req_write_o,
    output logic         req_rmw_o,
    output logic [2:0]   req_length_o,
    output logic [1:0]   req_modifier_o,
    output logic [23:0]  req_addr_o,
    output logic [79:0]  req_data_o,
    input  logic         rsp_valid_i,
    input  logic         rsp_error_i,
    input  logic [79:0]  rsp_data_i
);
    // Operations
    localparam logic [3:0] OpForm    = 4'd0;  // operand address := selector, displacement
    localparam logic [3:0] OpGet     = 4'd1;  // read operand
    localparam logic [3:0] OpPut     = 4'd2;  // write operand
    localparam logic [3:0] OpSelect  = 4'd3;  // SLOT := place of a descriptor; data := it
    localparam logic [3:0] OpResolve = 4'd4;  // register := object of a descriptor
    localparam logic [3:0] OpLoad    = 4'd5;  // read through a register
    localparam logic [3:0] OpStore   = 4'd6;  // write through a register
    localparam logic [3:0] OpCopied  = 4'd7;  // set Copied of the object of a descriptor
    localparam logic [3:0] OpFlush   = 4'd8;  // mode_i bit 0: data object, 1: object table
    localparam logic [3:0] OpClear   = 4'd9;  // register := no object
    localparam logic [3:0] OpBase    = 4'd10; // register := data part at a physical address
    localparam logic [3:0] OpLevel   = 4'd11; // data := part_i 0: level of the register's object,
                                              // 1: of its base object, 2: bytes of its data part
                                              // 12: level of the object that holds SLOT
    localparam logic [3:0] OpEntry   = 4'd13; // register := the object descriptor itself, 16 bytes
    localparam logic [3:0] OpMove    = 4'd14; // register := register disp_i[3:0], or no object

    localparam logic [4:0] StIdle    = 5'd0;
    localparam logic [4:0] StEnv     = 5'd1;  // check the environment
    localparam logic [4:0] StAdRead  = 5'd2;
    localparam logic [4:0] StAd      = 5'd3;  // check the descriptor, search the object cache
    localparam logic [4:0] StTable   = 5'd4;  // search the object table cache
    localparam logic [4:0] StTabLow  = 5'd5;
    localparam logic [4:0] StTabHigh = 5'd6;
    localparam logic [4:0] StTabTest = 5'd7;
    localparam logic [4:0] StTabLoad = 5'd8;
    localparam logic [4:0] StEntry   = 5'd9;
    localparam logic [4:0] StOdLow   = 5'd10;
    localparam logic [4:0] StOdHigh  = 5'd11;
    localparam logic [4:0] StOdTest  = 5'd12;
    localparam logic [4:0] StObject  = 5'd13; // object complete
    localparam logic [4:0] StOperand = 5'd14;
    localparam logic [4:0] StRecord  = 5'd15;
    localparam logic [4:0] StPart    = 5'd16;
    localparam logic [4:0] StFinal   = 5'd17; // the access itself
    localparam logic [4:0] StMarkRd  = 5'd18; // set bits of a descriptor
    localparam logic [4:0] StMarkWr  = 5'd19;
    localparam logic [4:0] StDone    = 5'd20;
    localparam logic [4:0] StMove    = 5'd21;

    // Fault codes [pp.12-9 to 12-16]
    localparam logic [15:0] AdInvalid = 16'h0200, OdInvalid = 16'h0201, OddBase = 16'h0205;
    localparam logic [15:0] OddDisp   = 16'h0206, BusError  = 16'h0600;
    localparam logic [15:0] Entry     = 16'h0040, ObjType   = 16'h8040, InTable = 16'h4000;
    localparam logic [15:0] Overflow  = 16'h0080, Memory    = 16'h00A0;
    localparam logic [15:0] NoRead    = 16'h00C0, NoWrite   = 16'h00E0;
    localparam logic [15:0] Access    = 16'h2000; // access environment
    localparam logic [15:0] ApPart    = 16'h3000, IctPart   = 16'hB000, Stack = 16'h3800;
    localparam logic [15:0] Directory = 16'h000D, Objects   = 16'h000E, Tables  = 16'h000F;

    // An object register. Lengths are bytes - 1.
    typedef struct packed {
        logic        ict;                  // interconnect object
        logic        allocated;
        logic        refined;
        logic        usable;               // processor type all or GDP
        logic        has_data;
        logic        has_access;
        logic        may_read;
        logic        may_write;
        logic [15:0] level;
        logic [15:0] base_level;           // of the base object of a refinement
        logic [15:0] access_length;
        logic [24:0] access;               // fence of the access part, signed
        logic [15:0] data_length;
        logic [23:0] entry;                // address of the (base) object's descriptor
        logic [24:0] data;
    } object_t;
    localparam int unsigned ObjectW = 146;

    // Of some sums only the carry matters, and of some words only some bits.
    /* verilator lint_off UNUSEDSIGNAL */
    logic [4:0]  state_q, mark_next_q;
    logic        wait_q;                   // the access of this state is under way

    // The operation
    logic [3:0]  op_q, reg_q;
    logic [1:0]  operand_q, part_q, mode_q;
    logic [2:0]  length_q;
    logic        half_q, change_q, test_q, base_q, ict_q;
    logic [4:0]  type_q;
    logic [15:0] selector_q, disp_q;
    logic [79:0] wdata_q, rdata_q;

    // Registers S0 to S15, operands, SLOT
    logic [15:0]        valid_q;
    logic [ObjectW-1:0] s_q [16];
    logic [3:0]         s_no;
    object_t            s, built_q;
    logic               built_accessed_q, built_altered_q;
    logic [15:0]        accessed_q, altered_q;
    logic               s_valid;
    logic [3:0]         rec_valid_q, rec_read_q, rec_write_q;
    logic [23:0]        rec_addr_q   [4];
    logic [2:0]         rec_length_q [4];
    logic               slot_valid_q, slot_write_q, slot_env_q;
    logic [23:0]        slot_addr_q;
    logic [15:0]        slot_level_q;

    // Translation
    logic [31:0]  ad_q;
    logic [11:0]  dir_q, seg_q;            // entry looked for: the descriptor's or the bypass
    logic         second_q;                // the base object of a refinement
    logic [23:0]  table_q;
    logic [15:0]  table_length_q;
    logic [25:0]  addr_q;
    logic [63:0]  low_q;
    logic [63:0]  ref_q;                   // refinement: offsets and lengths
    logic         ref_data_q, ref_access_q, ref_usable_q;
    logic [71:0]  od;
    logic [63:0]  high_q;
    logic [23:0]  od_addr;                 // of the descriptor in low_q and high_q
    logic [15:0]  ref_level_q;
    logic [4:0]   type_built_q;
    logic [24:0]  copied_addr;             // of the double-byte with the Copied bit; OpEntry: last byte

    // Final access and marking
    logic         fin_write_q, fin_other_q;
    logic [2:0]   fin_length_q;
    logic [1:0]   fin_modifier_q;
    logic [23:0]  mark_addr_q;
    logic [15:0]  mark_bits_q, mark_old_q;
    logic         mark_reg_q, mark_object_q; // what remembers the new bits

    logic         fault_q;
    logic [15:0]  fault_code_q, fault_selector_q, fault_disp_q;

    // ------------------------------------------------------------ caches
    localparam int unsigned ObjW = 67;     // data_length, entry, data, altered, accessed
    logic            obj_hit, obj_use, obj_load, tab_hit, tab_use, tab_load;
    logic [ObjW-1:0] obj_found, obj_last;
    logic [39:0]     tab_found, tab_last;
    logic [1:0]      obj_set;
    logic            flush_objects, flush_tables;
    logic [15:0]     last_length;
    logic [23:0]     last_entry;
    logic [24:0]     last_data;
    logic            last_altered, last_accessed;

    intel_43202_cache #(.ENTRIES(OBJECT_ENTRIES), .KEY_W(24), .DATA_W(ObjW)) u_objects (
        .clk, .rst_n, .flush_i(flush_objects), .key_i({ad_q[31:20], ad_q[15:4]}),
        .hit_o(obj_hit), .data_o(obj_found), .use_i(obj_use), .load_i(obj_load),
        .data_i({built_q.data_length, built_q.entry, built_q.data, built_altered_q, built_accessed_q}),
        .last_o(obj_last), .set_i(obj_set));
    intel_43202_cache #(.ENTRIES(TABLE_ENTRIES), .KEY_W(12), .DATA_W(40)) u_tables (
        .clk, .rst_n, .flush_i(flush_tables), .key_i(dir_q),
        .hit_o(tab_hit), .data_o(tab_found), .use_i(tab_use), .load_i(tab_load),
        .data_i({low_q[47:32], low_q[31:8]}), .last_o(tab_last), .set_i(2'b00));

    assign {last_length, last_entry, last_data, last_altered, last_accessed} = obj_last;

    // ------------------------------------------------------- registers
    always_comb begin
        unique case (state_q)
            StEnv, StAdRead: s_no = {2'b00, selector_q[1:0]};
            StTable, StTabLow, StTabHigh: s_no = 4'd7;
            StMarkRd, StMarkWr: s_no = op_q == OpSelect || op_q == OpForm ? {2'b00, selector_q[1:0]} : reg_q;
            StMove:  s_no = disp_q[3:0];
            default: s_no = reg_q;
        endcase
    end
    assign s       = s_q[s_no];
    object_t s_context, s_code;
    assign s_context        = s_q[0];
    assign s_code           = s_q[6];
    assign context_length_o = valid_q[0] && s_context.has_data ? {1'b0, s_context.data_length} + 17'd1 : 17'd0;
    assign code_length_o    = valid_q[6] && s_code.has_data    ? {1'b0, s_code.data_length}    + 17'd1 : 17'd0;
    assign s_valid = valid_q[s_no];

    // -------------------------------------------- lengths and addresses
    function automatic logic [3:0] last_byte(input logic [2:0] length);
        unique case (length)
            3'd0:    last_byte = 4'd0;
            3'd1:    last_byte = 4'd1;
            3'd2:    last_byte = 4'd3;
            3'd3:    last_byte = 4'd7;
            default: last_byte = 4'd9;
        endcase
    endfunction

    logic        in_access;                // access part, else data part
    logic [2:0]  length;
    logic [15:0] index;
    logic [16:0] end_offset;               // last byte within the part
    logic [25:0] first, last;              // physical, signed
    logic        beyond, outside;          // the part, the 24 bits of an address
    logic [15:0] write_bit;
    assign in_access  = state_q == StEnv || part_q == 2'd1;
    assign index      = state_q == StEnv ? {2'b00, selector_q[15:2]} : disp_q;
    always_comb begin
        if (state_q == StPart && (part_q == 2'd1 || part_q == 2'd2)) length = 3'd2;
        else if (state_q == StPart && part_q == 2'd3)                length = 3'd1;
        else                                                         length = length_q;
    end
    // An index above 14 bits lies beyond every access part.
    assign end_offset = in_access && state_q != StOperand ? {|index[15:14], index[13:0], 2'b11}
                                                          : {1'b0, disp_q} + {13'd0, last_byte(length)};
    always_comb begin
        if (state_q == StOperand) begin
            first  = {1'b0, last_data} + {10'd0, disp_q};
            last   = first + {22'd0, last_byte(length)};
            beyond = end_offset > {1'b0, last_length};
        end else if (in_access) begin
            first  = {s.access[24], s.access} - {8'd0, index, 2'b00} - 26'd4;
            last   = first + 26'd3;
            beyond = !s.has_access || end_offset > {1'b0, s.access_length};
        end else begin
            first  = {1'b0, s.data} + {10'd0, disp_q};
            last   = first + {22'd0, last_byte(length)};
            beyond = end_offset > {1'b0, s.data_length};
        end
    end
    assign outside   = first[25:24] != 2'b00 || last[25:24] != 2'b00;

    logic changing;                        // of OpLoad, OpStore
    assign changing  = op_q == OpStore || half_q;
    assign write_bit = changing ? 16'h4000 : 16'h0000;

    // Segment names of the registers [pp.12-14, 12-15]. ASSUMPTION B31: the others count
    // as reached by an access selector.
    logic [15:0] part_name;
    always_comb begin
        unique case (reg_q)
            4'd0:    part_name = part_q == 2'd1 ? ApPart : 16'h000C;
            4'd4:    part_name = (part_q == 2'd1 ? ApPart : 16'h0000) | 16'h0007;
            4'd5:    part_name = (part_q == 2'd1 ? ApPart : 16'h0000) | 16'h0005;
            4'd6:    part_name = (part_q == 2'd1 ? ApPart : 16'h0000) | 16'h0008;
            4'd7:    part_name = (part_q == 2'd1 ? ApPart : 16'h0000) | Directory;
            default: part_name = Access;
        endcase
        if (part_q == 2'd3)                   part_name = IctPart;
        if (part_q == 2'd0 && mode_q == 2'd2) part_name = Stack;
    end

    // --------------------------------------- the descriptor that was read
    logic        od_valid, od_operand, od_storage, od_refinement;
    logic [15:0] ref_data_length, ref_data_offset, ref_access_length, ref_access_offset;
    logic [16:0] ref_data_end, ref_access_end;
    logic        ref_beyond_data, ref_beyond_access, od_has_access;
    assign od                = {high_q[7:0], low_q};
    assign od_addr           = addr_q[23:0] - 24'd8;
    assign copied_addr       = {1'b0, table_q} + {9'd0, seg_q, op_q == OpEntry ? 4'hF : 4'h9};
    assign od_operand        = op_q == OpForm;
    assign od_valid          = od[2];
    assign od_storage        = od[1:0] == 2'b11;
    assign od_refinement     = od[1:0] == 2'b10;
    assign od_has_access     = od[63:48] > 16'd2;
    assign {ref_data_length, ref_data_offset} = ref_q[31:0];
    assign {ref_access_length, ref_access_offset} = ref_q[63:32];
    assign ref_data_end      = {1'b0, ref_data_offset} + {1'b0, ref_data_length};
    assign ref_access_end    = {1'b0, ref_access_offset} + {1'b0, ref_access_length};
    assign ref_beyond_data   = ref_data_q && (!od[3] || ref_data_end > {1'b0, od[47:32]});
    assign ref_beyond_access = ref_access_q && (!od_has_access || ref_access_end > {1'b0, od[63:48]});

    // ----------------------------------------------------- the bus access
    logic        reads;                    // this state makes an access
    logic        table_state, od_state;
    logic [25:0] read_last;
    logic        read_outside;
    logic        ended;                    // the access ended well
    assign table_state  = state_q == StTabLow || state_q == StTabHigh;
    assign od_state     = state_q == StOdLow || state_q == StOdHigh;
    assign read_last    = addr_q + 26'd7;
    assign read_outside = (table_state || od_state) && read_last[25:24] != 2'b00;
    assign reads        = state_q == StAdRead || table_state || od_state || state_q == StFinal
                       || state_q == StMarkRd || state_q == StMarkWr;
    assign ended        = wait_q && rsp_valid_i && !rsp_error_i;

    assign req_valid_o  = reads && !wait_q && !read_outside;
    always_comb begin
        req_other_o    = 1'b0;
        req_write_o    = 1'b0;
        req_rmw_o      = 1'b0;
        req_length_o   = 3'd4;             // 8 bytes
        req_modifier_o = 2'd3;
        req_addr_o     = addr_q[23:0];
        req_data_o     = wdata_q;
        unique case (state_q)
            StAdRead: begin
                req_length_o   = 3'd2;
                req_modifier_o = selector_q[1:0] == 2'd0 ? 2'd2 : 2'd3;
            end
            StFinal: begin
                req_other_o    = fin_other_q;
                req_write_o    = fin_write_q;
                req_rmw_o      = half_q;
                req_length_o   = fin_length_q[2] ? 3'd5 : fin_length_q == 3'd3 ? 3'd4 : fin_length_q;
                req_modifier_o = fin_modifier_q;
            end
            StMarkRd, StMarkWr: begin
                req_write_o    = state_q == StMarkWr;
                req_rmw_o      = 1'b1;
                req_length_o   = 3'd1;
                req_addr_o     = mark_addr_q;
                req_data_o     = {64'd0, mark_old_q | mark_bits_q};
            end
            default: ;
        endcase
    end

    // ------------------------------------------------------------ faults
    // All checks of a state, in the order of section 3.3 of the specification.
    logic        bad;
    logic [15:0] code, sel, disp;
    always_comb begin
        bad  = 1'b0;
        code = 16'h0000;
        sel  = selector_q;
        disp = disp_q;
        unique case (state_q)
            StEnv: begin
                bad = 1'b1;
                if (!s_valid)                                              code = AdInvalid;
                else if (s_no != 4'd0 && !s.may_read)                      code = Access | NoRead;
                else if (s_no != 4'd0 && change_q && !s.may_write)         code = 16'h4000 | Access | NoWrite;
                else if (!s.allocated || s.ict)                            code = OdInvalid;
                else if (!s.usable)                                        code = ObjType;
                else begin
                    code = (change_q ? 16'h4000 : 16'h0000) | (s_no == 4'd0 ? ApPart : Access)
                         | (beyond ? Overflow : Memory);
                    bad  = beyond || outside;
                end
            end
            StAd: begin
                bad = op_q != OpCopied;
                if (!ad_q[0])                                              code = AdInvalid;
                else if (op_q == OpForm && mode_q != 2'd1 && !ad_q[18])    code = Access | NoRead;
                else if (op_q == OpForm && mode_q != 2'd0 && !ad_q[19])    code = 16'h4000 | Access | NoWrite;
                else                                                       bad  = 1'b0;
            end
            StTable: if (!tab_hit) begin
                bad  = !s_valid || !s.has_data || {dir_q, 4'hF} > s.data_length;
                code = s_valid ? Overflow | Directory : AdInvalid;
                sel  = s_valid ? {dir_q, 4'h0} : {4'h0, seg_q};
                disp = s_valid ? {dir_q, 4'h0} : {4'h0, dir_q};
            end
            StTabLow, StTabHigh: begin
                bad  = read_outside;
                code = Memory | Directory;
                sel  = {dir_q, 4'h0};
                disp = {dir_q, 4'h0};
            end
            StTabTest: begin
                bad  = 1'b1;
                sel  = {4'h0, seg_q};
                disp = {4'h0, dir_q};
                // Also for a refinement, which the GDP does not support here [p.9-12].
                if (od[4:0] != 5'b11111)                                   code = InTable | Entry | 16'h001F;
                else if (od[68:64] != 5'd1 || od[71:70] != 2'b00)          code = InTable | ObjType | 16'h0001;
                else                                                       bad  = 1'b0;
            end
            StEntry: begin
                sel  = {dir_q, 4'h0};
                disp = {seg_q, 4'h0};
                bad  = {seg_q, 4'hF} > table_length_q || ((op_q == OpCopied || op_q == OpEntry) && copied_addr[24]);
                code = Tables | ({seg_q, 4'hF} > table_length_q ? Overflow : Memory);
            end
            StOdLow, StOdHigh: begin
                bad  = read_outside;
                code = Memory | Tables;
                sel  = {dir_q, 4'h0};
                disp = {seg_q, 4'h0};
            end
            StOdTest: begin
                bad  = 1'b1;
                sel  = {4'h0, seg_q};
                disp = {4'h0, dir_q};
                if (od_operand && od_refinement && !second_q)              begin code = Entry | 16'h000E; bad = od[3:0] != 4'b1110; end
                else if (od_operand && od[4:0] != 5'b11111)                code = Entry | 16'h001F;
                else if (!od_operand && !od_valid)                         code = OdInvalid;
                else if (ict_q && od[4:0] != 5'b01100)                     code = Entry | 16'h000C;
                else if (!od_storage && (second_q || (!od_refinement && od[4:0] != 5'b01100)))
                                                                           code = Entry | 16'h0017;
                // The visible parts must lie inside the base object (B34).
                else if (second_q && !base_q && ref_beyond_data) begin
                    code = Overflow | Objects;
                    sel  = selector_q;
                    disp = ref_data_offset;
                end else if (second_q && !base_q && !od_operand && ref_beyond_access) begin
                    code = ApPart | Overflow | Objects;
                    sel  = selector_q;
                    disp = ref_access_offset;
                end else bad = 1'b0;
            end
            StObject: begin
                sel  = {4'h0, ad_q[15:4]};
                disp = {4'h0, ad_q[31:20]};
                bad  = od_operand ? !built_q.usable : test_q && (built_q.ict || type_built_q != type_q);
                code = ObjType | (od_operand ? 16'h0000 : {11'd0, type_q});
            end
            StOperand: begin
                bad  = beyond || outside;
                code = (mode_q == 2'd1 ? 16'h4000 : 16'h0000) | Access | (beyond ? Overflow : Memory);
            end
            StPart: begin
                disp = part_q == 2'd1 ? {disp_q[13:0], 2'b00} : disp_q;
                bad  = 1'b1;
                if (op_q == OpLevel) begin
                    code = AdInvalid;
                    bad  = !s_valid;
                end else if (part_q == 2'd2) begin
                    code = slot_valid_q ? 16'h4000 | Access | NoWrite : AdInvalid;
                    bad  = !slot_valid_q || (changing && !slot_write_q);
                end else if (!s_valid)                                     code = AdInvalid;
                else if (part_q == 2'd3 && !s.ict)                         code = Entry | 16'h000C;
                else if (part_q == 2'd3 && disp_q[0])                      code = OddDisp;
                else if (part_q == 2'd3 && s.data[0])                      code = OddBase;
                else if (part_q == 2'd3 && !(changing ? s.may_write : s.may_read))
                                                                           code = write_bit | IctPart | (changing ? NoWrite : NoRead);
                else if (part_q != 2'd3 && (s.ict || !s.allocated))        code = Entry | (part_q == 2'd1 ? 16'h0017 : 16'h001F);
                else if (part_q == 2'd0 && !s.has_data)                    code = Entry | (s.refined ? 16'h000E : 16'h001F);
                else if (part_q != 2'd3 && !s.usable)                      code = ObjType;
                else begin
                    bad  = beyond || outside;
                    code = write_bit | part_name | (beyond ? Overflow : Memory);
                end
            end
            StMarkRd, StMarkWr: begin
                if (mark_next_q == StTabLoad) begin
                    sel  = {4'h0, seg_q};
                    disp = {4'h0, dir_q};
                end else if (op_q == OpCopied) begin
                    sel  = {dir_q, 4'h0};
                    disp = {seg_q, 4'h0};
                end else if (op_q != OpForm && op_q != OpSelect && part_q == 2'd1) begin
                    disp = {disp_q[13:0], 2'b00};
                end
            end
            StFinal: if ((op_q == OpLoad || op_q == OpStore) && part_q == 2'd1) disp = {disp_q[13:0], 2'b00};
            default: ;
        endcase
        if (reads && wait_q && rsp_valid_i && rsp_error_i) begin
            bad  = 1'b1;
            code = BusError;
        end
    end

    // --------------------------------------------------- marks and caches
    logic        mark_env, mark_operand, mark_part, mark_table;
    logic [15:0] want;
    assign mark_env     = !accessed_q[s_no] || (change_q && !altered_q[s_no]);
    assign mark_operand = !last_accessed || (mode_q != 2'd0 && !last_altered);
    // The second half of a read-modify-write follows its read, which has set the bits.
    assign mark_part    = part_q[1] ? 1'b0
                        : !(op_q == OpStore && half_q) && (!accessed_q[s_no] || (changing && !altered_q[s_no]));
    assign mark_table   = !(low_q[6] && low_q[7]);     // B33
    always_comb begin
        unique case (state_q)
            StEnv:     want = change_q       ? 16'h00C0 : 16'h0080;
            StPart:    want = changing       ? 16'h00C0 : 16'h0080;
            default:   want = mode_q != 2'd0 ? 16'h00C0 : 16'h0080;
        endcase
    end

    assign flush_objects = state_q == StIdle && op_valid_i && op_i == OpFlush && mode_i[0];
    assign flush_tables  = state_q == StIdle && op_valid_i && op_i == OpFlush && mode_i[1];
    assign obj_use  = state_q == StAd && !bad && op_q == OpForm;
    assign obj_load = state_q == StObject && !bad && od_operand;
    assign obj_set  = {2{state_q == StMarkWr && ended && mark_object_q}} & {mark_bits_q[6], mark_bits_q[7]};
    assign tab_use  = state_q == StTable;
    assign tab_load = state_q == StTabLoad;

    /* verilator lint_on UNUSEDSIGNAL */

    // ----------------------------------------------------------- control
    always_ff @(posedge clk) begin
        if (reads) begin
            if (req_valid_o && req_ready_i) wait_q <= 1'b1;
            if (wait_q && rsp_valid_i)      wait_q <= 1'b0;
        end

        unique case (state_q)
            StIdle: if (op_valid_i) begin
                op_q       <= op_i;
                reg_q      <= reg_i;
                operand_q  <= operand_i;
                part_q     <= part_i;
                length_q   <= length_i;
                mode_q     <= mode_i;
                half_q     <= half_i;
                change_q   <= change_i && op_i == OpSelect;
                test_q     <= test_i && op_i == OpResolve;
                type_q     <= type_i;
                base_q     <= base_i && op_i == OpResolve;
                ict_q      <= ict_i && op_i == OpResolve;
                selector_q <= selector_i;
                disp_q     <= disp_i;
                wdata_q    <= data_i;
                rdata_q    <= 80'd0;
                ad_q       <= ad_i;
                second_q   <= 1'b0;
                fault_q    <= 1'b0;
                unique case (op_i)
                    OpForm: begin
                        rec_valid_q[operand_i] <= 1'b0;
                        state_q <= StEnv;
                    end
                    OpSelect: begin
                        slot_valid_q <= 1'b0;
                        state_q      <= StEnv;
                    end
                    OpGet, OpPut: begin
                        addr_q         <= {2'b00, rec_addr_q[operand_i]};
                        fin_length_q   <= rec_length_q[operand_i];
                        fin_write_q    <= op_i == OpPut;
                        fin_other_q    <= 1'b0;
                        fin_modifier_q <= 2'd3;
                        // Without a formed operand nothing happens. No microprogram does this.
                        state_q <= rec_valid_q[operand_i]
                                   && (op_i == OpPut || half_i ? rec_write_q[operand_i] : rec_read_q[operand_i])
                                   ? StFinal : StDone;
                    end
                    OpResolve, OpCopied, OpEntry: state_q <= StAd;
                    OpMove:            state_q <= StMove;
                    OpLoad, OpStore:   state_q <= StPart;
                    OpClear: begin
                        valid_q[reg_i] <= 1'b0;
                        state_q        <= StDone;
                    end
                    OpBase: begin
                        built_q.ict           <= ict_i;
                        built_q.allocated     <= 1'b1;
                        built_q.refined       <= 1'b0;
                        built_q.usable        <= 1'b1;
                        built_q.has_data      <= 1'b1;
                        built_q.has_access    <= 1'b0;
                        built_q.level         <= 16'd0;
                        built_q.base_level    <= 16'd0;
                        built_q.access_length <= 16'd0;
                        built_q.access        <= {1'b0, ad_i[23:0]};
                        built_q.data_length   <= disp_i;
                        built_q.entry         <= 24'd0;
                        built_q.data          <= {1'b0, ad_i[23:0]};
                        built_altered_q       <= 1'b1;
                        built_accessed_q      <= 1'b1;
                        built_q.may_read      <= 1'b1;
                        built_q.may_write     <= 1'b1;
                        state_q               <= StObject;
                    end
                    OpFlush:           state_q <= StDone;
                    OpLevel:           state_q <= StPart;
                    default: begin
                        rdata_q <= {64'd0, slot_level_q};
                        state_q <= StDone;
                    end
                endcase
            end

            StEnv: begin
                addr_q        <= first;
                mark_addr_q   <= s.entry;
                mark_reg_q    <= 1'b1;
                mark_object_q <= 1'b0;
                mark_bits_q   <= want;
                mark_next_q   <= StAdRead;
                state_q       <= mark_env ? StMarkRd : StAdRead;
                slot_level_q  <= op_q == OpSelect ? s.base_level : slot_level_q;
            end
            StAdRead: if (ended) begin
                ad_q <= rsp_data_i[31:0];
                if (op_q == OpSelect) begin
                    rdata_q      <= {48'd0, rsp_data_i[31:0]};
                    slot_valid_q <= 1'b1;
                    slot_write_q <= change_q;
                    slot_env_q   <= selector_q[1:0] != 2'd0;
                    slot_addr_q  <= addr_q[23:0];
                    state_q      <= StDone;
                end else begin
                    state_q      <= StAd;
                end
            end
            StAd: begin
                dir_q <= ad_q[31:20];
                seg_q <= ad_q[15:4];
                if (op_q == OpForm && obj_hit) state_q <= StOperand;
                else if (!ad_q[0])             state_q <= StDone;   // OpCopied: nothing to do
                else                           state_q <= StTable;
            end

            // The object table, found through the directory in S7
            StTable: begin
                {table_length_q, table_q} <= tab_found;
                addr_q  <= {1'b0, s.data} + {10'd0, dir_q, 4'h0};
                state_q <= tab_hit ? StEntry : StTabLow;
            end
            StTabLow: if (ended) begin
                low_q   <= rsp_data_i[63:0];
                addr_q  <= addr_q + 26'd8;
                state_q <= StTabHigh;
            end
            StTabHigh: if (ended) begin
                high_q  <= {48'd0, rsp_data_i[15:0]};
                state_q <= StTabTest;
            end
            StTabTest: begin
                mark_addr_q   <= od_addr;
                mark_reg_q    <= 1'b0;
                mark_object_q <= 1'b0;
                mark_bits_q   <= 16'h00C0;
                mark_next_q   <= StTabLoad;
                state_q       <= mark_table ? StMarkRd : StTabLoad;
            end
            StTabLoad: begin
                table_q        <= low_q[31:8];
                table_length_q <= low_q[47:32];
                state_q        <= StEntry;
            end

            // The object descriptor in that table
            StEntry: begin
                addr_q        <= {2'b00, table_q} + {10'd0, seg_q, 4'h0};
                mark_addr_q   <= table_q + {8'd0, seg_q, 4'h8};
                mark_reg_q    <= 1'b0;
                mark_object_q <= 1'b0;
                mark_bits_q   <= 16'h0100;
                mark_next_q   <= StDone;
                state_q       <= op_q == OpCopied ? StMarkRd : StOdLow;
                if (op_q == OpEntry) begin
                    built_q.ict           <= 1'b0;
                    built_q.allocated     <= 1'b1;
                    built_q.refined       <= 1'b0;
                    built_q.usable        <= 1'b1;
                    built_q.has_data      <= 1'b1;
                    built_q.has_access    <= 1'b0;
                    built_q.level         <= 16'd0;
                    built_q.base_level    <= 16'd0;
                    built_q.access_length <= 16'd0;
                    built_q.data_length   <= 16'd15;
                    built_q.entry         <= 24'd0;
                    built_q.data          <= {1'b0, table_q + {8'd0, seg_q, 4'h0}};
                    built_q.access        <= {1'b0, table_q + {8'd0, seg_q, 4'h0}};
                    {built_altered_q, built_accessed_q} <= 2'b11;
                    built_q.may_read      <= 1'b1;
                    built_q.may_write     <= 1'b1;
                    state_q               <= StObject;
                end
            end
            StMove: begin
                built_q          <= s;
                built_accessed_q <= accessed_q[s_no];
                built_altered_q  <= altered_q[s_no];
                state_q          <= s_valid ? StObject : StDone;
                if (!s_valid) valid_q[reg_q] <= 1'b0;
            end
            StOdLow: if (ended) begin
                low_q   <= rsp_data_i[63:0];
                addr_q  <= addr_q + 26'd8;
                state_q <= StOdHigh;
            end
            StOdHigh: if (ended) begin
                high_q  <= rsp_data_i[63:0];
                state_q <= StOdTest;
            end
            StOdTest: begin
                state_q <= StObject;
                if (od_refinement) begin
                    ref_q        <= {high_q[63:32], od[47:32], od[63:48]};
                    ref_data_q   <= od[3];
                    ref_access_q <= high_q[63:48] > 16'd2;
                    ref_usable_q <= high_q[7:6] == 2'b00;
                    type_built_q <= high_q[4:0];
                    ref_level_q  <= high_q[31:16];
                    dir_q        <= od[31:20];
                    seg_q        <= od[15:4];
                    second_q     <= 1'b1;
                    state_q      <= StTable;
                end
                built_q.ict           <= !od_storage;
                built_q.allocated     <= od[4];
                built_q.refined       <= 1'b0;
                built_q.usable        <= high_q[7:6] == 2'b00;
                built_q.has_data      <= od[3] || !od_storage;
                built_q.has_access    <= od_has_access && od_storage;
                built_q.may_read      <= ad_q[18];
                built_q.may_write     <= ad_q[19];
                built_q.level         <= high_q[31:16];
                built_q.base_level    <= high_q[31:16];
                built_q.access_length <= od[63:48];
                built_q.access        <= {1'b0, od[31:8]};
                built_q.data_length   <= od[47:32];
                built_q.data          <= {1'b0, od[31:8]};
                built_q.entry         <= od_addr;
                built_altered_q       <= od[6];
                built_accessed_q      <= od[7];
                if (second_q && !base_q) begin
                    built_q.refined       <= 1'b1;
                    built_q.usable        <= ref_usable_q && high_q[7:6] == 2'b00;
                    built_q.has_data      <= ref_data_q;
                    built_q.has_access    <= ref_access_q;
                    built_q.level         <= ref_level_q;
                    built_q.access_length <= ref_access_length;
                    built_q.access        <= {1'b0, od[31:8]} - {9'd0, ref_access_offset};
                    built_q.data_length   <= ref_data_length;
                    built_q.data          <= {1'b0, od[31:8]} + {9'd0, ref_data_offset};
                end else if (!od_refinement) begin
                    type_built_q <= high_q[4:0];
                end
            end
            StObject: begin
                if (od_operand) begin
                    state_q        <= StOperand;
                end else begin
                    // After a fault the register keeps its object: the instruction has not happened.
                    if (!bad) valid_q[reg_q] <= 1'b1;
                    state_q        <= StDone;
                end
            end

            // A data operand: the object is now the last used one of its cache.
            StOperand: begin
                addr_q        <= first;
                mark_addr_q   <= last_entry;
                mark_reg_q    <= 1'b0;
                mark_object_q <= 1'b1;
                mark_bits_q   <= want;
                mark_next_q   <= StRecord;
                state_q       <= mark_operand ? StMarkRd : StRecord;
            end
            StRecord: begin
                rec_valid_q[operand_q]  <= 1'b1;
                rec_read_q[operand_q]   <= mode_q != 2'd1;
                rec_write_q[operand_q]  <= mode_q != 2'd0;
                rec_addr_q[operand_q]   <= addr_q[23:0];
                rec_length_q[operand_q] <= length_q;
                rdata_q                 <= {56'd0, addr_q[23:0]};
                state_q                 <= StDone;
            end

            StPart: begin
                addr_q         <= part_q == 2'd2 ? {2'b00, slot_addr_q} : first;
                fin_length_q   <= length;
                fin_write_q    <= op_q == OpStore;
                fin_other_q    <= part_q == 2'd3;
                fin_modifier_q <= (part_q == 2'd2 ? !slot_env_q : reg_q == 4'd0) ? 2'd2 : 2'd3;
                if (part_q == 2'd0 && mode_q == 2'd1) fin_modifier_q <= 2'd0;
                if (part_q == 2'd0 && mode_q == 2'd2) fin_modifier_q <= 2'd1;
                mark_addr_q    <= s.entry;
                mark_reg_q     <= 1'b1;
                mark_object_q  <= 1'b0;
                mark_bits_q    <= want;
                mark_next_q    <= StFinal;
                state_q        <= mark_part ? StMarkRd : StFinal;
                if (op_q == OpLevel) begin
                    rdata_q <= part_q == 2'd0 ? {64'd0, s.level} : part_q == 2'd1 ? {64'd0, s.base_level}
                             : s.has_data ? {63'd0, {1'b0, s.data_length} + 17'd1} : 80'd0;
                    state_q <= StDone;
                end
            end
            StFinal: if (ended) begin
                if (!fin_write_q) rdata_q <= rsp_data_i;
                state_q <= StDone;
            end

            StMarkRd: if (ended) begin
                mark_old_q <= rsp_data_i[15:0];
                state_q    <= StMarkWr;
            end
            StMarkWr: if (ended) state_q <= mark_next_q;
            default: state_q <= StIdle;
        endcase

        if (bad) begin
            state_q          <= StDone;
            fault_q          <= 1'b1;
            fault_code_q     <= code;
            fault_selector_q <= sel;
            fault_disp_q     <= disp;
        end

        if (!rst_n) begin
            state_q      <= StIdle;
            wait_q       <= 1'b0;
            valid_q      <= 16'd0;
            rec_valid_q  <= 4'd0;
            slot_valid_q <= 1'b0;
        end
    end

    always_ff @(posedge clk) begin
        if (state_q == StObject && !bad && !od_operand) begin
            s_q[reg_q]        <= built_q;
            accessed_q[reg_q] <= built_accessed_q;
            altered_q[reg_q]  <= built_altered_q;
        end
        if (state_q == StMarkWr && ended && mark_reg_q) begin
            accessed_q[s_no] <= 1'b1;
            if (mark_bits_q[6]) altered_q[s_no] <= 1'b1;
        end
    end

`ifdef FORMAL
    assign f_state_o        = state_q;
    assign f_next_o         = mark_next_q;
    assign f_wait_o         = wait_q;
    assign f_op_o           = op_q;
    assign f_part_o         = part_q;
    assign f_operand_o      = operand_q;
    assign f_mode_o         = mode_q;
    assign f_change_o       = change_q;
    assign f_half_o         = half_q;
    assign f_selector_o     = selector_q;
    assign f_addr_o         = addr_q;
    assign f_length_o       = length_q;
    assign f_fin_length_o   = fin_length_q;
    assign f_fin_write_o    = fin_write_q;
    assign f_fin_other_o    = fin_other_q;
    assign f_reg_o          = s_q[s_no];
    assign f_reg_valid_o    = s_valid;
    assign f_last_o         = obj_last;
    assign f_ad_o           = ad_q;
    assign f_table_o        = table_q;
    assign f_table_length_o = table_length_q;
    assign f_seg_o          = seg_q;
    assign f_mark_addr_o    = mark_addr_q;
    assign f_mark_bits_o    = mark_bits_q;
    assign f_rec_valid_o    = rec_valid_q;
    assign f_rec_read_o     = rec_read_q;
    assign f_rec_write_o    = rec_write_q;
    assign f_rec_addr_o     = {rec_addr_q[3], rec_addr_q[2], rec_addr_q[1], rec_addr_q[0]};
    assign f_rec_length_o   = {rec_length_q[3], rec_length_q[2], rec_length_q[1], rec_length_q[0]};
    assign f_slot_valid_o   = slot_valid_q;
    assign f_slot_write_o   = slot_write_q;
    assign f_slot_addr_o    = slot_addr_q;
`endif

    assign op_ready_o       = state_q == StIdle;
    assign done_o           = state_q == StDone;
    assign data_o           = rdata_q;
    assign fault_o          = fault_q;
    assign fault_code_o     = fault_code_q;
    assign fault_selector_o = fault_selector_q;
    assign fault_disp_o     = fault_disp_q;

endmodule
