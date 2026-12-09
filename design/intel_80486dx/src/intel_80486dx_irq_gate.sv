// Protected-mode interrupt gates, far calls and returns.
module intel_80486dx_irq_gate (
    input  logic        clk, rst_n,
    input  logic        start, returning, far_call, far_return, far_jump, operand32, stack32, has_error, software, tss_32bit,
    input  logic [7:0]  vector,
    input  logic [1:0]  cpl,
    input  logic [63:0] vm_data_segments, // GS, FS, DS, ES
    output logic [63:0] returned_vm_segments,
    input  logic [15:0] cs, ss, idtr_limit, gdt_limit, call_selector, discard_bytes,
    input  logic [31:0] idtr_base, ss_base, esp, eip, eflags, error_code, call_offset,
    input  logic [31:0] gdt_base, ldt_base, ldt_limit, tss_base, tss_limit,
    output logic        active, done, invalid, return_privilege_fault, target_not_present, task_target,
    output logic [31:0] target_ip, target_flags, target_esp, target_cs_base, target_ss_base,
    output logic [15:0] target_cs, target_ss,
    output logic        change_code, change_stack, target_code32, target_stack32,
    output logic        valid, writing, stack_read,
    output logic [31:0] address, wdata,
    output logic [2:0]  size,
    input  logic        ready, fault,
    input  logic [31:0] rdata
);
    typedef enum logic [4:0] {
        IDLE, GATE_LOW, GATE_HIGH, PUSH_FLAGS, PUSH_CS, PUSH_IP, PUSH_ERROR,
        POP_IP, POP_CS, POP_FLAGS, POP_SP, POP_SS,
        CODE_LOW, CODE_HIGH, STACK_LOW, STACK_HIGH, TSS_SP, TSS_SS, PUSH_SS, PUSH_SP, CALL_LOW, CALL_HIGH, COPY_READ, COPY_WRITE,
        PUSH_VM_GS, PUSH_VM_FS, PUSH_VM_DS, PUSH_VM_ES, POP_VM_ES, POP_VM_DS, POP_VM_FS, POP_VM_GS
    } state_t;
    state_t state;
    logic [15:0] vector_offset;
    logic [31:0] gate_low, descriptor_low, target_stack_top;
    logic [31:0] frame_base, frame_top, descriptor_base, descriptor_limit;
    logic [15:2] descriptor_selector;
    logic [15:0] descriptor_offset;
    logic [1:0] target_ring, destination_ring;
    logic selector_valid, frame32, frame_stack32, far_target_valid, far_tss, code_target_valid;
    logic [31:0] slot, push_offset, stack_offset, stack_top, tss_stack_offset;
    logic leaving_vm;
    logic [4:0] parameter_count, parameter_index;
    logic [31:0] parameter_bytes, parameter_data;

    function automatic logic [31:0] stack_adjust(
        input logic [31:0] pointer, adjustment, input logic wide
    );
        logic [31:0] adjusted;
        adjusted = pointer + adjustment;
        stack_adjust = wide ? adjusted : {pointer[31:16], adjusted[15:0]};
    endfunction

    assign leaving_vm = eflags[17] && !returning;
    assign target_ring = target_cs[1:0];
    assign destination_ring = returning ? target_ring : rdata[10] ? cpl : rdata[14:13];
    assign descriptor_selector = (state == STACK_LOW || state == STACK_HIGH) ? target_ss[15:2] : target_cs[15:2];
    assign descriptor_offset = {descriptor_selector[15:3], 3'b0};
    assign selector_valid = descriptor_selector != 0 &&
        32'(descriptor_offset | 16'd7) <= (descriptor_selector[2] ? ldt_limit : 32'(gdt_limit));
    assign far_target_valid = rdata[12] ?
        (rdata[11] && (rdata[10] ? rdata[14:13] <= cpl : rdata[14:13] == cpl && target_ring <= cpl)) :
        (rdata[10:8] == 3'b100 && cpl <= rdata[14:13] && target_ring <= rdata[14:13] && rdata[7:5] == 0);
    assign far_tss = far_jump && !descriptor_selector[2] && rdata[12:8] == 5'h09 &&
                     cpl <= rdata[14:13] && target_ring <= rdata[14:13];
    assign code_target_valid = rdata[12] && rdata[11] && (!far_jump || destination_ring == cpl) &&
        (returning && !rdata[10] ? rdata[14:13] == target_ring :
                                  rdata[14:13] <= (returning ? target_ring : cpl));
    assign descriptor_base = {rdata[31:24], rdata[7:0], descriptor_low[31:16]};
    assign descriptor_limit = rdata[23] ? {rdata[19:16], descriptor_low[15:0], 12'hfff} :
                                             {12'b0, rdata[19:16], descriptor_low[15:0]};
    assign frame_base = change_stack ? target_ss_base : ss_base;
    assign frame_stack32 = change_stack ? target_stack32 : stack32;
    assign slot = frame32 ? 32'd4 : 32'd2;
    assign parameter_bytes = change_stack && far_call ? 32'(parameter_count) * slot : 0;
    assign frame_top = change_stack ?
                       stack_adjust(target_stack_top, -((slot << 1) + parameter_bytes +
                                    (leaving_vm ? 32'd16 : 32'd0)), frame_stack32) : esp;
    assign stack_top = rdata[22] ? target_stack_top : {16'b0, target_stack_top[15:0]};
    assign tss_stack_offset = tss_32bit ? 32'd4 + (32'(target_ring) << 3) :
                                         32'd2 + (32'(target_ring) << 2);

    assign vector_offset = {5'b0, vector, 3'b0};
    assign active = state != IDLE;
    assign stack_read = state == POP_IP || state == POP_CS || state == POP_FLAGS ||
                        state == POP_SP || state == POP_SS || state == COPY_READ ||
                        state == POP_VM_ES || state == POP_VM_DS ||
                        state == POP_VM_FS || state == POP_VM_GS;
    assign valid = active && (!(state == CODE_LOW || state == STACK_LOW || state == CALL_LOW) || selector_valid);
    always_comb begin
        address = idtr_base + 32'(vector_offset);
        wdata = '0;
        writing = 1'b0;
        size = 3'd4;
        push_offset = 0;
        stack_offset = 0;
        case (state)
            GATE_HIGH: address += 4;
            CODE_LOW, CODE_HIGH, STACK_LOW, STACK_HIGH, CALL_LOW, CALL_HIGH:
                address = (descriptor_selector[2] ? ldt_base : gdt_base) + 32'(descriptor_offset) +
                          ((state == CODE_HIGH || state == STACK_HIGH || state == CALL_HIGH) ? 32'd4 : 32'd0);
            TSS_SP, TSS_SS: begin
                size = (state == TSS_SP && tss_32bit) ? 3'd4 : 3'd2;
                address = tss_base + tss_stack_offset +
                          (state == TSS_SP ? 32'd0 : tss_32bit ? 32'd4 : 32'd2);
            end
            COPY_READ: begin
                size = slot[2:0];
                stack_offset = stack_adjust(esp, 32'(parameter_index) * slot, stack32);
                address = ss_base + (stack32 ? stack_offset : {16'b0, stack_offset[15:0]});
            end
            PUSH_SS, PUSH_SP, PUSH_FLAGS, PUSH_CS, PUSH_IP, PUSH_ERROR, COPY_WRITE,
            PUSH_VM_GS, PUSH_VM_FS, PUSH_VM_DS, PUSH_VM_ES: begin
                writing = 1'b1;
                size = slot[2:0];
                case (state)
                    PUSH_VM_GS: begin push_offset = 20; wdata = 32'(vm_data_segments[63:48]); end
                    PUSH_VM_FS: begin push_offset = 16; wdata = 32'(vm_data_segments[47:32]); end
                    PUSH_VM_DS: begin push_offset = 12; wdata = 32'(vm_data_segments[31:16]); end
                    PUSH_VM_ES: begin push_offset = 8; wdata = 32'(vm_data_segments[15:0]); end
                    PUSH_SS: begin push_offset = parameter_bytes + slot; wdata = {16'b0, ss}; end
                    PUSH_SP: begin push_offset = parameter_bytes; wdata = esp; end
                    COPY_WRITE: begin push_offset = 32'(parameter_index) * slot; wdata = parameter_data; end
                    PUSH_FLAGS: begin push_offset = -slot; wdata = eflags; end
                    PUSH_CS: begin push_offset = far_call ? -slot : -(slot << 1); wdata = {16'b0, cs}; end
                    PUSH_IP: begin push_offset = far_call ? -(slot << 1) : -(slot * 3); wdata = eip; end
                    default: begin push_offset = -(slot << 2); wdata = error_code; end
                endcase
                stack_offset = stack_adjust(frame_top, push_offset, frame_stack32);
                address = frame_base + (frame_stack32 ? stack_offset : {16'b0, stack_offset[15:0]});
            end
            POP_IP, POP_CS, POP_FLAGS, POP_SP, POP_SS, POP_VM_ES, POP_VM_DS, POP_VM_FS, POP_VM_GS: begin
                size = slot[2:0];
                case (state)
                    POP_VM_ES: stack_offset = 20;
                    POP_VM_DS: stack_offset = 24;
                    POP_VM_FS: stack_offset = 28;
                    POP_VM_GS: stack_offset = 32;
                    POP_CS: stack_offset = slot;
                    POP_FLAGS: stack_offset = slot << 1;
                    POP_SP: stack_offset = far_return ? (slot << 1) + 32'(discard_bytes) : slot * 3;
                    POP_SS: stack_offset = far_return ? slot * 3 + 32'(discard_bytes) : slot << 2;
                    default: ;
                endcase
                stack_offset = stack_adjust(esp, stack_offset, stack32);
                address = ss_base + (stack32 ? stack_offset : {16'b0, stack_offset[15:0]});
            end
            default: ;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            done <= 0;
            invalid <= 0;
            return_privilege_fault <= 0;
            target_not_present <= 0;
            task_target <= 0;
            gate_low <= 0;
            frame32 <= 0;
            target_ip <= 0;
            target_flags <= 0;
            target_esp <= 0;
            target_cs <= 0;
            target_ss <= 0;
            returned_vm_segments <= 0;
            target_cs_base <= 0;
            target_ss_base <= 0;
            target_code32 <= 0;
            target_stack32 <= 0;
            target_stack_top <= 0;
            descriptor_low <= 0;
            parameter_count <= 0;
            parameter_index <= 0;
            parameter_data <= 0;
            change_code <= 0;
            change_stack <= 0;
        end else begin
            done <= 0;
            if (state == IDLE && start) begin
                change_code <= 0;
                change_stack <= 0;
                target_cs <= (far_call || far_jump) ? call_selector : cs;
                target_ip <= call_offset;
                target_ss <= ss;
                frame32 <= operand32;
                parameter_count <= 0;
                invalid <= 0;
                return_privilege_fault <= 0;
                target_not_present <= 0;
                task_target <= 0;
                if ((!far_return && returning && eflags[14]) ||
                    (!far_call && !far_jump && !returning && (vector_offset | 16'd7) > idtr_limit)) begin
                    invalid <= 1;
                    done <= 1;
                end else state <= (far_call || far_jump) ? CALL_LOW : returning ? POP_IP : GATE_LOW;
            end else if (active && (!valid || ready)) begin
                if (!valid || fault) begin
                    invalid <= 1;
                    state <= IDLE;
                    done <= 1;
                end else case (state)
                    GATE_LOW: begin
                        gate_low <= rdata;
                        state <= GATE_HIGH;
                    end
                    GATE_HIGH: begin
                        if (!rdata[15] || rdata[12] || rdata[10:9] != 2'b11 ||
                            rdata[7:0] != 0 || (software && cpl > rdata[14:13])) begin
                            invalid <= 1;
                            state <= IDLE;
                            done <= 1;
                        end else begin
                            frame32 <= rdata[11];
                            target_ip <= {rdata[11] ? rdata[31:16] : 16'b0, gate_low[15:0]};
                            // Clear TF, NT, RF and VM. An interrupt gate also clears IF.
                            target_flags <= (eflags & ~32'h0003_4100) & (rdata[8] ? 32'hffff_ffff :
                                                                                  32'hffff_fdff);
                            target_cs <= gate_low[31:16];
                            change_code <= leaving_vm || gate_low[31:16] != cs;
                            state <= leaving_vm || gate_low[31:16] != cs ? CODE_LOW : PUSH_FLAGS;
                        end
                    end
                    CODE_LOW, STACK_LOW, CALL_LOW: begin
                        descriptor_low <= rdata;
                        case (state)
                            CALL_LOW: state <= CALL_HIGH;
                            CODE_LOW: state <= CODE_HIGH;
                            default: state <= STACK_HIGH;
                        endcase
                    end
                    CALL_HIGH: begin
                        change_code <= 1;
                        if (!rdata[15] || !(far_target_valid || far_tss) || (rdata[12] && target_ip > descriptor_limit)) begin
                            target_not_present <= !rdata[15] && (far_target_valid || far_tss);
                            invalid <= 1;
                            state <= IDLE;
                            done <= 1;
                        end else if (far_tss) begin
                            task_target <= 1;
                            state <= IDLE;
                            done <= 1;
                        end else if (rdata[12]) begin
                            target_cs[1:0] <= cpl;
                            target_cs_base <= descriptor_base;
                            target_code32 <= rdata[22];
                            target_esp <= esp;
                            state <= far_jump ? IDLE : PUSH_CS;
                            done <= far_jump;
                        end else begin
                            target_cs <= descriptor_low[31:16];
                            target_ip <= {rdata[11] ? rdata[31:16] : 16'b0, descriptor_low[15:0]};
                            frame32 <= rdata[11];
                            parameter_count <= rdata[4:0];
                            state <= CODE_LOW;
                        end
                    end
                    CODE_HIGH: begin
                        if (!rdata[15] || !code_target_valid || target_ip > descriptor_limit ||
                            (leaving_vm && (!frame32 || rdata[10] || destination_ring != 0)) ||
                            (!returning && destination_ring < cpl &&
                             tss_limit < (tss_32bit ? 32'd9 + (32'(destination_ring) << 3) :
                                                     32'd5 + (32'(destination_ring) << 2)))) begin
                            target_not_present <= !rdata[15] && code_target_valid;
                            invalid <= 1;
                            state <= IDLE;
                            done <= 1;
                        end else begin
                            target_cs[1:0] <= destination_ring;
                            target_cs_base <= descriptor_base;
                            target_code32 <= rdata[22];
                            change_stack <= destination_ring != cpl;
                            if (far_jump) begin
                                target_esp <= esp;
                                state <= IDLE;
                                done <= 1;
                            end else if (returning) begin
                                state <= destination_ring == cpl ? IDLE : POP_SP;
                                done <= destination_ring == cpl;
                            end
                            else if (destination_ring != cpl) state <= TSS_SP;
                            else state <= far_call ? PUSH_CS : PUSH_FLAGS;
                        end
                    end
                    TSS_SP: begin target_stack_top <= tss_32bit ? rdata : {16'b0, rdata[15:0]}; state <= TSS_SS; end
                    TSS_SS: begin target_ss <= rdata[15:0]; state <= STACK_LOW; end
                    STACK_HIGH: begin
                        if (!rdata[15] || !rdata[12] || rdata[11] || rdata[10] || !rdata[9] ||
                            target_ss[1:0] != target_ring || rdata[14:13] != target_ring ||
                            stack_top > descriptor_limit ||
                            (!returning && stack_top < parameter_bytes + (leaving_vm ? 32'd16 : 32'd0) +
                             slot * (far_call ? 32'd4 : has_error ? 32'd6 : 32'd5))) begin
                            invalid <= 1;
                            state <= IDLE;
                            done <= 1;
                        end else begin
                            target_ss_base <= descriptor_base;
                            target_stack32 <= rdata[22];
                            if (returning) begin
                                target_esp <= stack_adjust(target_stack_top, far_return ? 32'(discard_bytes) : 32'd0, rdata[22]);
                                state <= IDLE;
                                done <= 1;
                            end else state <= leaving_vm ? PUSH_VM_GS : PUSH_SS;
                        end
                    end
                    PUSH_VM_GS: state <= PUSH_VM_FS;
                    PUSH_VM_FS: state <= PUSH_VM_DS;
                    PUSH_VM_DS: state <= PUSH_VM_ES;
                    PUSH_VM_ES: state <= PUSH_SS;
                    PUSH_SS: state <= PUSH_SP;
                    PUSH_SP: begin
                        if (far_call && parameter_count != 0) begin
                            parameter_index <= parameter_count - 1'b1;
                            state <= COPY_READ;
                        end else state <= far_call ? PUSH_CS : PUSH_FLAGS;
                    end
                    COPY_READ: begin parameter_data <= rdata; state <= COPY_WRITE; end
                    COPY_WRITE: begin
                        parameter_index <= parameter_index - 1'b1;
                        state <= parameter_index == 0 ? PUSH_CS : COPY_READ;
                    end
                    PUSH_FLAGS: state <= PUSH_CS;
                    PUSH_CS: state <= PUSH_IP;
                    PUSH_IP, PUSH_ERROR: begin
                        if (state == PUSH_IP && has_error) state <= PUSH_ERROR;
                        else begin
                            target_esp <= stack_adjust(frame_top, -(slot * (far_call ? 32'd2 : has_error ? 32'd4 : 32'd3)), frame_stack32);
                            state <= IDLE;
                            done <= 1;
                        end
                    end
                    POP_IP: begin target_ip <= frame32 ? rdata : {16'b0, rdata[15:0]}; state <= POP_CS; end
                    POP_CS: begin
                        target_cs <= rdata[15:0];
                        change_code <= rdata[15:0] != cs;
                        if (far_return) begin
                            target_esp <= stack_adjust(esp, (slot << 1) + 32'(discard_bytes), stack32);
                            if (rdata[1:0] < cpl || rdata[15:0] == cs) begin
                                invalid <= rdata[1:0] < cpl;
                                return_privilege_fault <= rdata[1:0] < cpl;
                                state <= IDLE;
                                done <= 1;
                            end else state <= CODE_LOW;
                        end else state <= POP_FLAGS;
                    end
                    POP_FLAGS: begin
                        target_flags <= (rdata & 32'h0007_7fd5) | 32'h2;
                        if (!frame32) target_flags[31:16] <= eflags[31:16];
                        if (cpl != 0) target_flags[13:12] <= eflags[13:12];
                        if (cpl > eflags[13:12]) target_flags[9] <= eflags[9];
                        target_esp <= stack_adjust(esp, slot * 3, stack32);
                        if (frame32 && rdata[17] && cpl == 0 && target_ip[31:16] == 0) begin
                            target_cs_base <= {12'b0, target_cs, 4'b0};
                            target_code32 <= 0;
                            change_code <= 1;
                            change_stack <= 1;
                            state <= POP_SP;
                        end else if (target_ring < cpl || (frame32 && rdata[17])) begin
                            invalid <= 1;
                            state <= IDLE;
                            done <= 1;
                        end else if (change_code) state <= CODE_LOW;
                        else begin
                            state <= IDLE;
                            done <= 1;
                        end
                    end
                    POP_SP: begin target_stack_top <= frame32 ? rdata : {esp[31:16], rdata[15:0]}; state <= POP_SS; end
                    POP_SS: begin
                        target_ss <= rdata[15:0];
                        if (target_flags[17] && !far_return) begin
                            target_ss_base <= {12'b0, rdata[15:0], 4'b0};
                            target_stack32 <= 0;
                            target_esp <= target_stack_top;
                            state <= POP_VM_ES;
                        end else state <= STACK_LOW;
                    end
                    POP_VM_ES: begin returned_vm_segments[15:0] <= rdata[15:0]; state <= POP_VM_DS; end
                    POP_VM_DS: begin returned_vm_segments[31:16] <= rdata[15:0]; state <= POP_VM_FS; end
                    POP_VM_FS: begin returned_vm_segments[47:32] <= rdata[15:0]; state <= POP_VM_GS; end
                    POP_VM_GS: begin returned_vm_segments[63:48] <= rdata[15:0]; state <= IDLE; done <= 1; end
                    default: state <= IDLE;
                endcase
            end
        end
    end
endmodule
