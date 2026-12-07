// Intel i486 PRM §7.5. A 32-bit JMP through a GDT TSS descriptor.
module intel_80486dx_task_switch (
    input  logic clk, rst_n, start,
    input  logic [31:0] pointer, gdt_base, old_tss_base, old_tss_limit,
    input  logic [15:0] gdt_limit,
    input  logic [12:0] old_task_index,
    input  logic [31:0] old_next_ip, old_flags,
    input  logic [255:0] old_gpr,
    input  logic [95:0] old_selectors,
    output logic active, done, invalid,
    output logic valid, write_access,
    output logic [31:0] address, wdata,
    output logic [2:0] size,
    input  logic ready, fault,
    input  logic [31:0] rdata,

    output logic enter_task, load_cr3,
    input  logic cr3_ready,
    output logic [31:0] new_cr3, new_ip, new_flags,
    output logic [255:0] new_gpr,
    output logic [95:0] new_selectors,
    output logic [191:0] new_bases,
    output logic [15:0] new_tr, new_ldtr,
    output logic [31:0] new_tss_base, new_tss_limit, new_ldt_base, new_ldt_limit,
    output logic new_code32, new_stack32
);
    typedef enum logic [3:0] {
        IDLE, POINTER_OFFSET, POINTER_SELECTOR, TSS_LOW, TSS_HIGH, OLD_ACCESS, SAVE_TASK,
        CLEAR_BUSY, SET_BUSY, READ_TASK, CHANGE_CR3, CHECK_SEGMENT,
        SEGMENT_LOW, SEGMENT_HIGH, SET_ACCESSED
    } state_t;

    state_t state;
    logic [4:0] field;
    // Validate LDTR first, then CS and SS, then the remaining data selectors.
    logic [2:0] segment_step, segment_index;
    logic [15:0] selector, descriptor_offset;
    logic [31:0] descriptor_low, descriptor_address, decoded_base, decoded_limit;
    logic [7:0] old_access, new_access, segment_access;
    logic selector_valid, segment_valid, null_selector;

    assign active = state != IDLE;
    assign enter_task = state == SET_BUSY && ready && !fault;
    assign load_cr3 = state == CHANGE_CR3;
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
        segment_valid = rdata[15];
        case (segment_step)
            0: segment_valid &= rdata[12:8] == 5'h02;
            1: segment_valid &= selector[1:0] == 0 && rdata[14:13] == 0 &&
                                rdata[12:11] == 2'b11 && new_ip <= decoded_limit;
            2: segment_valid &= selector[1:0] == 0 && rdata[14:13] == 0 &&
                                rdata[12:11] == 2'b10 && rdata[9];
            default: segment_valid &= rdata[12] && (!rdata[11] || rdata[9]) &&
                                      ((rdata[11] && rdata[10]) || selector[1:0] <= rdata[14:13]);
        endcase
    end

    always_comb begin
        valid = 1;
        address = '0;
        write_access = 0;
        wdata = '0;
        size = 4;
        case (state)
            POINTER_OFFSET: address = pointer;
            POINTER_SELECTOR: begin address = pointer + 4; size = 2; end
            TSS_LOW: address = gdt_base + {16'b0, new_tr[15:3], 3'b000};
            TSS_HIGH: address = gdt_base + {16'b0, new_tr[15:3], 3'b100};
            OLD_ACCESS: begin address = gdt_base + {16'b0, old_task_index, 3'b101}; size = 1; end
            SAVE_TASK: begin
                address = old_tss_base + 32'h20 + {25'b0, field, 2'b00};
                write_access = 1;
                if (field == 0) wdata = old_next_ip;
                else if (field == 1) wdata = old_flags;
                else if (field < 10) wdata = old_gpr[32*3'(field-2) +: 32];
                else begin
                    wdata = {16'b0, old_selectors[16*3'(field-10) +: 16]};
                    size = 2;
                end
            end
            CLEAR_BUSY: begin
                address = gdt_base + {16'b0, old_task_index, 3'b101};
                write_access = 1;
                size = 1;
                wdata = {24'b0, old_access & 8'hfd};
            end
            SET_BUSY: begin
                address = gdt_base + {16'b0, new_tr[15:3], 3'b101};
                write_access = 1;
                size = 1;
                wdata = {24'b0, new_access | 8'h02};
            end
            READ_TASK: begin
                address = new_tss_base + 32'h1c + {25'b0, field, 2'b00};
                if (field >= 11) size = 2;
            end
            SEGMENT_LOW: address = descriptor_address;
            SEGMENT_HIGH: address = descriptor_address + 4;
            SET_ACCESSED: begin
                address = descriptor_address + 5;
                write_access = 1;
                size = 1;
                wdata = {24'b0, segment_access | 8'h01};
            end
            default: valid = 0;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            done <= 0;
            invalid <= 0;
            field <= 0;
            segment_step <= 0;
            descriptor_low <= 0;
            descriptor_address <= 0;
            old_access <= 0;
            new_access <= 0;
            segment_access <= 0;
            new_cr3 <= 0;
            new_ip <= 0;
            new_flags <= 0;
            new_gpr <= 0;
            new_selectors <= 0;
            new_bases <= 0;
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
            if (state == IDLE && start) begin
                invalid <= 0;
                if (old_task_index == 0 || old_tss_limit < 32'h67 ||
                    ({old_task_index, 3'b000} | 16'd7) > gdt_limit) begin
                    invalid <= 1;
                    done <= 1;
                end else state <= POINTER_OFFSET;
            end else if (state == CHANGE_CR3 && cr3_ready) begin
                field <= 1;
                state <= READ_TASK;
            end else if (state == CHECK_SEGMENT) begin
                if (segment_step == 7) begin
                    state <= IDLE;
                    done <= 1;
                end else if (null_selector && segment_step != 1 && segment_step != 2) begin
                    if (segment_step == 0) begin
                        new_ldt_base <= 0;
                        new_ldt_limit <= 0;
                    end else new_bases[32*segment_index +: 32] <= 0;
                    segment_step <= segment_step + 1;
                end else if (null_selector || !selector_valid) begin
                    state <= IDLE;
                    done <= 1;
                    invalid <= 1;
                end else begin
                    descriptor_address <= (selector[2] ? new_ldt_base : gdt_base) + 32'(descriptor_offset);
                    state <= SEGMENT_LOW;
                end
            end else if (valid && ready) begin
                if (fault) begin
                    state <= IDLE;
                    done <= 1;
                    invalid <= 1;
                end else case (state)
                    POINTER_OFFSET: state <= POINTER_SELECTOR;
                    POINTER_SELECTOR: begin
                        new_tr <= {rdata[15:2], 2'b00};
                        if (rdata[15:2] == 0 || rdata[2] ||
                            ({rdata[15:3], 3'b000} | 16'd7) > gdt_limit) begin
                            state <= IDLE;
                            done <= 1;
                            invalid <= 1;
                        end else state <= TSS_LOW;
                    end
                    TSS_LOW: begin descriptor_low <= rdata; state <= TSS_HIGH; end
                    TSS_HIGH: begin
                        if (!rdata[15] || rdata[12:8] != 5'h09 || decoded_limit < 32'h67) begin
                            state <= IDLE;
                            done <= 1;
                            invalid <= 1;
                        end else begin
                            new_tss_base <= decoded_base;
                            new_tss_limit <= decoded_limit;
                            new_access <= rdata[15:8];
                            state <= OLD_ACCESS;
                        end
                    end
                    OLD_ACCESS: begin
                        if (rdata[4:0] != 5'h0b) begin
                            state <= IDLE;
                            done <= 1;
                            invalid <= 1;
                        end else begin
                            old_access <= rdata[7:0];
                            field <= 0;
                            state <= SAVE_TASK;
                        end
                    end
                    SAVE_TASK: begin
                        if (field == 15) state <= CLEAR_BUSY;
                        else field <= field + 1;
                    end
                    CLEAR_BUSY: state <= SET_BUSY;
                    SET_BUSY: begin field <= 0; state <= READ_TASK; end
                    READ_TASK: begin
                        field <= field + 1;
                        case (field)
                            0: begin new_cr3 <= rdata & 32'hffff_f018; state <= CHANGE_CR3; end
                            1: new_ip <= rdata;
                            2: begin
                                new_flags <= (rdata & 32'h0005_3fd5) | 32'h2;
                                if (rdata[17]) begin
                                    state <= IDLE;
                                    invalid <= 1;
                                    done <= 1;
                                end
                            end
                            3, 4, 5, 6, 7, 8, 9, 10: new_gpr[32*3'(field-3) +: 32] <= rdata;
                            11, 12, 13, 14, 15, 16: new_selectors[16*3'(field-11) +: 16] <= rdata[15:0];
                            17: new_ldtr <= rdata[15:0];
                            default: begin
                                if (rdata[0]) begin
                                    state <= IDLE;
                                    done <= 1;
                                    invalid <= 1;
                                end else begin
                                    segment_step <= 0;
                                    state <= CHECK_SEGMENT;
                                end
                            end
                        endcase
                    end
                    SEGMENT_LOW: begin descriptor_low <= rdata; state <= SEGMENT_HIGH; end
                    SEGMENT_HIGH: begin
                        if (!segment_valid) begin
                            state <= IDLE;
                            done <= 1;
                            invalid <= 1;
                        end else begin
                            if (segment_step == 0) begin
                                new_ldt_base <= decoded_base;
                                new_ldt_limit <= decoded_limit;
                            end else new_bases[32*segment_index +: 32] <= decoded_base;
                            if (segment_step == 1) new_code32 <= rdata[22];
                            if (segment_step == 2) new_stack32 <= rdata[22];
                            if (segment_step != 0 && !rdata[8]) begin
                                segment_access <= rdata[15:8];
                                state <= SET_ACCESSED;
                            end else begin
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
