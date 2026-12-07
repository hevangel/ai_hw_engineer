// Same-privilege 32-bit protected-mode interrupt gates and IRETD frames.
module intel_80486dx_irq_gate (
    input  logic        clk, rst_n,
    input  logic        start, returning, stack32, has_error,
    input  logic [7:0]  vector,
    input  logic [15:0] cs, idtr_limit,
    input  logic [31:0] idtr_base, ss_base, esp, eip, eflags, error_code,
    output logic        active, done, invalid,
    output logic [31:0] target_ip, target_flags, target_esp,
    output logic        valid, writing,
    output logic [31:0] address, wdata,
    input  logic        ready, fault,
    input  logic [31:0] rdata
);
    typedef enum logic [3:0] {
        IDLE, GATE_LOW, GATE_HIGH, PUSH_FLAGS, PUSH_CS, PUSH_IP, PUSH_ERROR,
        POP_IP, POP_CS, POP_FLAGS
    } state_t;
    state_t state;
    logic [15:0] vector_offset;
    logic [31:0] gate_low;

    assign vector_offset = {5'b0, vector, 3'b0};
    assign active = state != IDLE;
    assign valid = active;
    always_comb begin
        address = idtr_base + 32'(vector_offset);
        wdata = '0;
        writing = 1'b0;
        case (state)
            GATE_HIGH: address += 4;
            PUSH_FLAGS, PUSH_CS, PUSH_IP, PUSH_ERROR: begin
                writing = 1'b1;
                case (state)
                    PUSH_FLAGS: begin address = ss_base + esp - 4; wdata = eflags; end
                    PUSH_CS: begin address = ss_base + esp - 8; wdata = {16'b0, cs}; end
                    PUSH_IP: begin address = ss_base + esp - 12; wdata = eip; end
                    default: begin address = ss_base + esp - 16; wdata = error_code; end
                endcase
            end
            POP_IP: address = ss_base + esp;
            POP_CS: address = ss_base + esp + 4;
            POP_FLAGS: address = ss_base + esp + 8;
            default: ;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            done <= 0;
            invalid <= 0;
            gate_low <= 0;
            target_ip <= 0;
            target_flags <= 0;
            target_esp <= 0;
        end else begin
            done <= 0;
            if (state == IDLE && start) begin
                invalid <= !stack32 || cs[1:0] != 0 || (!returning && (vector_offset | 16'd7) > idtr_limit);
                if (!stack32 || cs[1:0] != 0 || (!returning && (vector_offset | 16'd7) > idtr_limit))
                    done <= 1;
                else state <= returning ? POP_IP : GATE_LOW;
            end else if (active && ready) begin
                if (fault) begin
                    invalid <= 1;
                    state <= IDLE;
                    done <= 1;
                end else case (state)
                    GATE_LOW: begin
                        gate_low <= rdata;
                        state <= GATE_HIGH;
                    end
                    GATE_HIGH: begin
                        if (gate_low[31:16] != cs || !rdata[15] || (rdata[12:8] != 5'b01110 &&
                            rdata[12:8] != 5'b01111) || rdata[7:0] != 0) begin
                            invalid <= 1;
                            state <= IDLE;
                            done <= 1;
                        end else begin
                            target_ip <= {rdata[31:16], gate_low[15:0]};
                            // Clear TF, NT, RF and VM. An interrupt gate also clears IF.
                            target_flags <= (eflags & ~32'h0003_4100) & (rdata[8] ? 32'hffff_ffff :
                                                                                  32'hffff_fdff);
                            state <= PUSH_FLAGS;
                        end
                    end
                    PUSH_FLAGS: state <= PUSH_CS;
                    PUSH_CS: state <= PUSH_IP;
                    PUSH_IP, PUSH_ERROR: begin
                        if (state == PUSH_IP && has_error) state <= PUSH_ERROR;
                        else begin
                            target_esp <= esp - (has_error ? 32'd16 : 32'd12);
                            state <= IDLE;
                            done <= 1;
                        end
                    end
                    POP_IP: begin target_ip <= rdata; state <= POP_CS; end
                    POP_CS: begin
                        if (rdata[15:0] != cs) begin
                            invalid <= 1;
                            state <= IDLE;
                            done <= 1;
                        end else state <= POP_FLAGS;
                    end
                    POP_FLAGS: begin
                        invalid <= rdata[17] || rdata[14];
                        target_flags <= (rdata & 32'h0007_7fd5) | 32'h2;
                        target_esp <= esp + 12;
                        state <= IDLE;
                        done <= 1;
                    end
                    default: state <= IDLE;
                endcase
            end
        end
    end
endmodule
