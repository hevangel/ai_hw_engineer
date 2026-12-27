// Intel i486 PRM §7.5. Task switches by JMP, CALL, interrupt and nested IRET
// through 32-bit TSS descriptors. Everything that can fault in the outgoing task
// happens before `enter_task`; a later failure is reported with `committed` and
// belongs to the new task.
module intel_80486dx_task_switch (
    input  logic clk, rst_n, start, abort,
    input  logic nested,     // CALL or interrupt: link back and set NT
    input  logic returning,  // IRET with NT set
    input  logic external,   // EXT bit of the error codes
    input  logic [31:0] gdt_base, old_tss_base, old_tss_limit,
    input  logic [15:0] task_selector, gdt_limit,
    input  logic [12:0] old_task_index,
    input  logic [31:0] old_next_ip, old_flags,
    input  logic [255:0] old_gpr,
    input  logic [95:0] old_selectors,
    output logic active, done, invalid, committed,
    output logic unsupported, // an 80286 TSS
    output logic new_trap,    // T bit of the new TSS
    output logic [7:0] fault_vector,
    output logic [15:0] fault_error,
    output logic valid, write_access,
    output logic locked,      // a descriptor is read again and then written
    output logic [31:0] address, wdata,
    output logic [2:0] size,
    input  logic ready,
    input  logic [31:0] rdata,

    output logic enter_task, load_cr3,
    input  logic cr3_ready,
    output logic [31:0] new_cr3, new_ip, new_flags,
    output logic [255:0] new_gpr,
    output logic [95:0] new_selectors,
    output logic [191:0] new_bases, new_limits,
    output logic [47:0] new_accesses,
    output logic [5:0] new_wide,
    output logic [15:0] new_tr, new_ldtr,
    output logic [31:0] new_tss_base, new_tss_limit, new_ldt_base, new_ldt_limit,
    output logic new_code32, new_stack32
);
    typedef enum logic [3:0] {
        IDLE, LINK_READ, LINK_CHECK, TSS_LOW, TSS_HIGH, OLD_ACCESS, SAVE_TASK,
        CLEAR_BUSY, LINK_WRITE, SET_BUSY, READ_TASK, CHANGE_CR3, CHECK_SEGMENT,
        SEGMENT_LOW, SEGMENT_HIGH, SET_ACCESSED
    } state_t;

    state_t state;
    logic [4:0] field;
    // Validate LDTR first, then CS and SS, then the remaining data selectors.
    logic [2:0] segment_step, segment_index;
    logic [1:0] incoming_cpl;
    logic [15:0] selector, descriptor_offset;
    logic [31:0] descriptor_low, descriptor_address, decoded_base, decoded_limit;
    logic [7:0] access_byte;
    logic access_read;        // access_byte holds the locked read
    logic selector_valid, segment_valid, null_selector, link_valid;
    logic [15:0] tss_error, segment_error;

    assign active = state != IDLE;
    // Intel 240440-002 §7.2.6. The access byte is read again under the lock, so
    // the write keeps a change that another processor made since the first read.
    // ASSUMPTION: an entry that is no longer of the expected type is written
    // back as it was read.
    assign locked = state == CLEAR_BUSY || state == SET_BUSY || state == SET_ACCESSED;
    assign enter_task = load_cr3 && cr3_ready;
    assign tss_error = {new_tr[15:2], 1'b0, external};
    assign segment_error = {selector[15:2], 1'b0, external};
    assign link_valid = new_tr[15:3] != 0 && !new_tr[2] && ({new_tr[15:3], 3'b000} | 16'd7) <= gdt_limit;
    assign load_cr3 = state == CHANGE_CR3;
    assign incoming_cpl = new_selectors[17:16];
    assign decoded_base = {rdata[31:24], rdata[7:0], descriptor_low[31:16]};
    assign decoded_limit = rdata[23] ? {rdata[19:16], descriptor_low[15:0], 12'hfff} :
                                         {12'b0, rdata[19:16], descriptor_low[15:0]};

    always_comb begin
        case (segment_step)
            1: segment_index = 1; // CS
            2: segment_index = 2; // SS
            3: segment_index = 3; // DS
            4: segment_index = 0; // ES
            5: segment_index = 4; // FS
            default: segment_index = 5; // GS
        endcase
        selector = segment_step == 0 ? new_ldtr : new_selectors[16*segment_index +: 16];
        descriptor_offset = {selector[15:3], 3'b000};
        null_selector = selector[15:2] == 0;
        selector_valid = selector[2] ?
            (segment_step != 0 && new_ldtr[15:2] != 0 && 32'(descriptor_offset | 16'd7) <= new_ldt_limit) :
            ((descriptor_offset | 16'd7) <= gdt_limit);
        case (segment_step)
            0: segment_valid = rdata[12:8] == 5'h02;
            1: segment_valid = (rdata[10] ? rdata[14:13] <= incoming_cpl : rdata[14:13] == incoming_cpl) &&
                               rdata[12:11] == 2'b11;
            2: segment_valid = selector[1:0] == incoming_cpl && rdata[14:13] == incoming_cpl &&
                                rdata[12:11] == 2'b10 && rdata[9];
            default: segment_valid = rdata[12] && (!rdata[11] || rdata[9]) &&
                                      ((rdata[11] && rdata[10]) ||
                                       (selector[1:0] <= rdata[14:13] && incoming_cpl <= rdata[14:13]));
        endcase
    end

    always_comb begin
        valid = 1;
        address = '0;
        write_access = 0;
        wdata = '0;
        size = 4;
        case (state)
            LINK_READ: begin address = old_tss_base; size = 2; end
            TSS_LOW: address = gdt_base + {16'b0, new_tr[15:3], 3'b000};
            TSS_HIGH: address = gdt_base + {16'b0, new_tr[15:3], 3'b100};
            OLD_ACCESS: begin address = gdt_base + {16'b0, old_task_index, 3'b101}; size = 1; end
            SAVE_TASK: begin
                address = old_tss_base + 32'h20 + {25'b0, field, 2'b00};
                write_access = 1;
                if (field == 0) wdata = old_next_ip;
                else if (field == 1) wdata = old_flags & (returning ? ~32'h4000 : 32'hffff_ffff);
                else if (field < 10) wdata = old_gpr[32*3'(field-2) +: 32];
                else begin
                    wdata = {16'b0, old_selectors[16*3'(field-10) +: 16]};
                    size = 2;
                end
            end
            CLEAR_BUSY: begin
                address = gdt_base + {16'b0, old_task_index, 3'b101};
                write_access = access_read;
                size = 1;
                wdata = {24'b0, access_byte[4:0] == 5'h0b ? access_byte & 8'hfd : access_byte};
            end
            LINK_WRITE: begin
                address = new_tss_base;
                write_access = 1;
                size = 2;
                wdata = {16'b0, old_task_index, 3'b000};
            end
            SET_BUSY: begin
                address = gdt_base + {16'b0, new_tr[15:3], 3'b101};
                write_access = access_read;
                size = 1;
                wdata = {24'b0, access_byte[4:0] == 5'h09 ? access_byte | 8'h02 : access_byte};
            end
            READ_TASK: begin
                address = new_tss_base + 32'h1c + {25'b0, field, 2'b00};
                if (field >= 11) size = 2;
            end
            SEGMENT_LOW: address = descriptor_address;
            SEGMENT_HIGH: address = descriptor_address + 4;
            SET_ACCESSED: begin
                address = descriptor_address + 5;
                write_access = access_read;
                size = 1;
                wdata = {24'b0, access_byte[4] ? access_byte | 8'h01 : access_byte};
            end
            default: valid = 0;
        endcase
    end

    task automatic fail(input logic [7:0] vector, input logic [15:0] error);
        invalid <= 1;
        fault_vector <= vector;
        fault_error <= error;
        state <= IDLE;
        done <= 1;
    endtask

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            done <= 0;
            invalid <= 0;
            committed <= 0;
            unsupported <= 0;
            new_trap <= 0;
            fault_vector <= 0;
            fault_error <= 0;
            field <= 0;
            segment_step <= 0;
            descriptor_low <= 0;
            descriptor_address <= 0;
            access_byte <= 0;
            access_read <= 0;
            new_cr3 <= 0;
            new_ip <= 0;
            new_flags <= 0;
            new_gpr <= 0;
            new_selectors <= 0;
            new_bases <= 0;
            new_limits <= 0;
            new_accesses <= 0;
            new_wide <= 0;
            new_tr <= 0;
            new_ldtr <= 0;
            new_tss_base <= 0;
            new_tss_limit <= 0;
            new_ldt_base <= 0;
            new_ldt_limit <= 0;
            new_code32 <= 0;
            new_stack32 <= 0;
        end else begin
            done <= 0;
            if (!locked) access_read <= 0;
            if (abort) state <= IDLE;
            else if (state == IDLE && start) begin
                invalid <= 0;
                committed <= 0;
                unsupported <= 0;
                new_trap <= 0;
                new_limits <= 0;
                new_accesses <= 0;
                new_wide <= 0;
                new_tr <= task_selector;
                state <= returning ? LINK_READ : LINK_CHECK;
            end else if (state == LINK_CHECK) begin
                if (!link_valid) fail(returning ? 8'd10 : 8'd13, tss_error);
                else if (old_task_index == 0 || old_tss_limit < 32'h67 ||
                         ({old_task_index, 3'b000} | 16'd7) > gdt_limit)
                    fail(8'd10, {old_task_index, 2'b00, external});
                else begin
                    new_tr[1:0] <= 0;
                    state <= TSS_LOW;
                end
            end else if (enter_task) begin
                committed <= 1;
                segment_step <= 0;
                state <= CHECK_SEGMENT;
            end else if (state == CHECK_SEGMENT) begin
                if (segment_step == 7) begin
                    if (new_ip > new_limits[63:32]) fail(8'd13, {15'b0, external});
                    else begin
                        state <= IDLE;
                        done <= 1;
                    end
                end else if (new_flags[17] && segment_step != 0) begin
                    // VM86 segment registers contain real-mode paragraph addresses.
                    new_bases[32*segment_index +: 32] <= {12'b0, selector, 4'b0};
                    new_limits[32*segment_index +: 32] <= 32'hffff;
                    new_accesses[8*segment_index +: 8] <= 8'hf3;
                    new_code32 <= 0;
                    new_stack32 <= 0;
                    segment_step <= segment_step + 1;
                end else if (null_selector && segment_step != 1 && segment_step != 2) begin
                    if (segment_step == 0) begin
                        new_ldt_base <= 0;
                        new_ldt_limit <= 0;
                    end else new_bases[32*segment_index +: 32] <= 0;
                    segment_step <= segment_step + 1;
                end else if (null_selector || !selector_valid) fail(8'd10, segment_error);
                else begin
                    descriptor_address <= (selector[2] ? new_ldt_base : gdt_base) + 32'(descriptor_offset);
                    state <= SEGMENT_LOW;
                end
            end else if (locked && !access_read && ready) begin
                access_byte <= rdata[7:0];
                access_read <= 1;
            end else if (valid && ready) begin
                access_read <= 0;
                case (state)
                    LINK_READ: begin new_tr <= rdata[15:0]; state <= LINK_CHECK; end
                    TSS_LOW: begin descriptor_low <= rdata; state <= TSS_HIGH; end
                    TSS_HIGH: begin
                        if (rdata[12:8] == (returning ? 5'h03 : 5'h01)) begin
                            unsupported <= 1;
                            fail(8'd13, tss_error);
                        end else if (rdata[12:8] != (returning ? 5'h0b : 5'h09))
                            fail(returning ? 8'd10 : 8'd13, tss_error);
                        else if (!rdata[15]) fail(8'd11, tss_error);
                        else if (decoded_limit < 32'h67) fail(8'd10, tss_error);
                        else begin
                            new_tss_base <= decoded_base;
                            new_tss_limit <= decoded_limit;
                            state <= OLD_ACCESS;
                        end
                    end
                    OLD_ACCESS: begin
                        if (rdata[4:0] == 5'h03) begin
                            unsupported <= 1;
                            fail(8'd10, {old_task_index, 2'b00, external});
                        end else if (rdata[4:0] != 5'h0b) fail(8'd10, {old_task_index, 2'b00, external});
                        else begin
                            field <= 0;
                            state <= READ_TASK;
                        end
                    end
                    SAVE_TASK: begin
                        // A nested task leaves the outgoing TSS busy.
                        if (field == 15) state <= nested ? LINK_WRITE : CLEAR_BUSY;
                        else field <= field + 1;
                    end
                    CLEAR_BUSY: state <= returning ? CHANGE_CR3 : SET_BUSY;
                    LINK_WRITE: state <= SET_BUSY;
                    SET_BUSY: state <= CHANGE_CR3;
                    READ_TASK: begin
                        field <= field + 1;
                        case (field)
                            0: new_cr3 <= rdata & 32'hffff_f018;
                            1: new_ip <= rdata;
                            // NT comes from the TSS only on a nested return (table 7-2).
                            2: new_flags <= (rdata & (returning ? 32'h0007_7fd5 : 32'h0007_3fd5)) | 32'h2 |
                                            (nested ? 32'h4000 : 32'h0);
                            3, 4, 5, 6, 7, 8, 9, 10: new_gpr[32*3'(field-3) +: 32] <= rdata;
                            11, 12, 13, 14, 15, 16: new_selectors[16*3'(field-11) +: 16] <= rdata[15:0];
                            17: new_ldtr <= rdata[15:0];
                            default: begin
                                new_trap <= rdata[0];
                                field <= 0;
                                state <= SAVE_TASK;
                            end
                        endcase
                    end
                    SEGMENT_LOW: begin descriptor_low <= rdata; state <= SEGMENT_HIGH; end
                    SEGMENT_HIGH: begin
                        if (!segment_valid || (segment_step == 0 && !rdata[15])) fail(8'd10, segment_error);
                        else if (!rdata[15]) fail(segment_step == 2 ? 8'd12 : 8'd11, segment_error);
                        else begin
                            if (segment_step == 0) begin
                                new_ldt_base <= decoded_base;
                                new_ldt_limit <= decoded_limit;
                            end else begin
                                new_bases[32*segment_index +: 32] <= decoded_base;
                                new_limits[32*segment_index +: 32] <= decoded_limit;
                                new_accesses[8*segment_index +: 8] <= rdata[15:8] | 8'h01;
                                new_wide[segment_index] <= rdata[22];
                            end
                            if (segment_step == 1) new_code32 <= rdata[22];
                            if (segment_step == 2) new_stack32 <= rdata[22];
                            if (segment_step != 0 && !rdata[8]) state <= SET_ACCESSED;
                            else begin
                                segment_step <= segment_step + 1;
                                state <= CHECK_SEGMENT;
                            end
                        end
                    end
                    SET_ACCESSED: begin segment_step <= segment_step + 1; state <= CHECK_SEGMENT; end
                    default: state <= IDLE;
                endcase
            end
        end
    end
endmodule
