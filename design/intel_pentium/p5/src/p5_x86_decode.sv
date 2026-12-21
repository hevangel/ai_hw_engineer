// General byte-serial IA-32 instruction decoder. Intel 241430-004 ch. 25
// and appendix A (opcode map) define prefixes, ModR/M, SIB, displacement
// and immediate fields. The decoder collects one instruction at a time and
// holds it until the execution unit accepts it.
module p5_x86_decode (
    input  logic clk, rst_n,
    input  logic flush,          // discard a partial packet (redirect)
    input  logic code32,         // D bit of the current code segment
    input  logic byte_valid,
    output logic byte_ready,
    input  logic [7:0] byte_data,
    input  logic [31:0] byte_addr,
    output logic valid,          // complete packet available
    output logic started,        // at least one byte of the packet received
    output logic too_long,       // more than 15 bytes, or an invalid encoding
    input  logic accept,
    output logic [31:0] pc,      // linear address of the first byte
    output logic [7:0] first,    // first byte, including prefixes
    output logic [3:0] length,
    output logic opsize32, adsize32,
    output logic [2:0] seg,      // ES CS SS DS FS GS
    output logic seg_valid,
    output logic rep, repne, lock,
    output logic two_byte,
    output logic [7:0] opcode,
    output logic has_modrm,
    output logic [7:0] modrm, sib,
    output logic [31:0] disp, imm,
    output logic [15:0] imm2     // far pointer selector or ENTER level
);
    typedef enum logic [2:0] {PREFIX, OP2, MODRM, SIB, DISP, IMM, IMM2, DONE} state_t;
    state_t state;
    logic [3:0] count;
    logic [2:0] disp_left, imm_left, imm2_left, disp_size, imm_size;
    logic osz, asz, opsize_flag, adsize_flag;
    logic prefix_byte;

    assign osz = code32 ^ opsize_flag;
    assign asz = code32 ^ adsize_flag;
    // Sizes are held with the packet: a CS load during execution changes code32.
    logic osz_r, asz_r;
    assign opsize32 = osz_r;
    assign adsize32 = asz_r;

    assign prefix_byte = byte_data == 8'h66 || byte_data == 8'h67 || byte_data == 8'hf0 ||
                         byte_data == 8'hf2 || byte_data == 8'hf3 || byte_data == 8'h26 ||
                         byte_data == 8'h2e || byte_data == 8'h36 || byte_data == 8'h3e ||
                         byte_data == 8'h64 || byte_data == 8'h65;

    // ModR/M presence, Intel 241430-004 appendix A.
    function automatic logic modrm1(input logic [7:0] o);
        modrm1 = (o[7:6] == 2'b00 && o[2] == 1'b0) || o == 8'h62 || o == 8'h63 || o == 8'h69 ||
                 o == 8'h6b || o[7:4] == 4'h8 || o == 8'hc0 || o == 8'hc1 ||
                 (o >= 8'hc4 && o <= 8'hc7) || (o >= 8'hd0 && o <= 8'hd3) ||
                 o[7:3] == 5'b11011 || o == 8'hf6 || o == 8'hf7 || o == 8'hfe || o == 8'hff;
    endfunction
    function automatic logic modrm2(input logic [7:0] o);
        modrm2 = o <= 8'h03 || (o >= 8'h20 && o <= 8'h23) || o[7:4] == 4'h9 ||
                 o == 8'ha3 || o == 8'ha4 || o == 8'ha5 || o == 8'hab || o == 8'hac ||
                 o == 8'had || o == 8'haf || (o >= 8'hb0 && o <= 8'hb7) ||
                 (o >= 8'hba && o <= 8'hbf) || o == 8'hc0 || o == 8'hc1 || o == 8'hc7;
    endfunction
    // Immediate size in bytes, given the operand size and ModR/M reg field.
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic [2:0] imm1(input logic [7:0] o, input logic [2:0] r, input logic o32, input logic a32);
        logic [2:0] z;
        z = o32 ? 3'd4 : 3'd2;
        if (o[7:6] == 2'b00 && o[2:1] == 2'b10) imm1 = o[0] ? z : 3'd1;   // ALU A,imm
        else case (o)
            8'h68, 8'h69, 8'h81, 8'ha9, 8'hc7, 8'he8, 8'he9: imm1 = z;
            8'h6a, 8'h6b, 8'h80, 8'h82, 8'h83, 8'ha8, 8'hc0, 8'hc1, 8'hc6,
            8'hcd, 8'hd4, 8'hd5, 8'heb: imm1 = 3'd1;
            8'hc2, 8'hca: imm1 = 3'd2;
            8'hc8: imm1 = 3'd2;
            8'h9a, 8'hea: imm1 = z;
            8'ha0, 8'ha1, 8'ha2, 8'ha3: imm1 = a32 ? 3'd4 : 3'd2;
            8'hf6: imm1 = r[2:1] == 0 ? 3'd1 : 3'd0;
            8'hf7: imm1 = r[2:1] == 0 ? z : 3'd0;
            default: begin
                if (o[7:4] == 4'h7 || (o >= 8'he0 && o <= 8'he7) || o[7:3] == 5'b10110) imm1 = 3'd1;
                else if (o[7:3] == 5'b10111) imm1 = z;
                else imm1 = 3'd0;
            end
        endcase
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */
    function automatic logic [2:0] imm_two(input logic [7:0] o, input logic o32);
        if (o[7:4] == 4'h8) imm_two = o32 ? 3'd4 : 3'd2;
        else if (o == 8'ha4 || o == 8'hac || o == 8'hba) imm_two = 3'd1;
        else imm_two = 3'd0;
    endfunction

    logic [2:0] next_disp, next_imm;
    logic next_sib;
    always_comb begin
        // Displacement size from the ModR/M byte being received.
        next_sib = 0;
        next_disp = 0;
        if (asz) begin
            if (byte_data[7:6] != 3 && byte_data[2:0] == 4) next_sib = 1;
            if (byte_data[7:6] == 1) next_disp = 1;
            else if (byte_data[7:6] == 2 || (byte_data[7:6] == 0 && byte_data[2:0] == 5)) next_disp = 4;
        end else begin
            if (byte_data[7:6] == 1) next_disp = 1;
            else if (byte_data[7:6] == 2 || (byte_data[7:6] == 0 && byte_data[2:0] == 6)) next_disp = 2;
        end
        next_imm = two_byte ? imm_two(opcode, osz) : imm1(opcode, byte_data[5:3], osz, asz);
    end

    assign byte_ready = rst_n && !flush && state != DONE && !too_long;
    assign valid = state == DONE && !flush;

    always_ff @(posedge clk) begin
        if (!rst_n || flush || (valid && accept)) begin
            state <= PREFIX;
            count <= 0;
            too_long <= 0;
            opsize_flag <= 0;
            adsize_flag <= 0;
            seg_valid <= 0;
            seg <= 3;
            rep <= 0;
            repne <= 0;
            lock <= 0;
            two_byte <= 0;
            has_modrm <= 0;
            modrm <= 0;
            sib <= 0;
            disp <= 0;
            imm <= 0;
            imm2 <= 0;
            disp_size <= 0;
            imm_size <= 0;
        end else if (byte_valid && byte_ready) begin
            count <= count + 1'b1;
            osz_r <= code32 ^ (opsize_flag || (state == PREFIX && byte_data == 8'h66));
            asz_r <= code32 ^ (adsize_flag || (state == PREFIX && byte_data == 8'h67));
            if (count == 0) begin
                pc <= byte_addr;
                first <= byte_data;
            end
            if (count == 4'd15) too_long <= 1;  // Intel: at most 15 bytes
            case (state)
                PREFIX: begin
                    if (prefix_byte) begin
                        case (byte_data)
                            8'h66: opsize_flag <= 1;
                            8'h67: adsize_flag <= 1;
                            8'hf0: lock <= 1;
                            8'hf2: begin repne <= 1; rep <= 0; end
                            8'hf3: begin rep <= 1; repne <= 0; end
                            8'h26: begin seg <= 0; seg_valid <= 1; end
                            8'h2e: begin seg <= 1; seg_valid <= 1; end
                            8'h36: begin seg <= 2; seg_valid <= 1; end
                            8'h3e: begin seg <= 3; seg_valid <= 1; end
                            8'h64: begin seg <= 4; seg_valid <= 1; end
                            default: begin seg <= 5; seg_valid <= 1; end
                        endcase
                    end else begin
                        opcode <= byte_data;
                        if (byte_data == 8'h0f) begin
                            two_byte <= 1;
                            state <= OP2;
                        end else if (modrm1(byte_data)) begin
                            has_modrm <= 1;
                            state <= MODRM;
                        end else begin
                            imm_size <= imm1(byte_data, 3'd0, osz, asz);
                            imm_left <= imm1(byte_data, 3'd0, osz, asz);
                            imm2_left <= (byte_data == 8'h9a || byte_data == 8'hea) ? 3'd2 :
                                         byte_data == 8'hc8 ? 3'd1 : 3'd0;
                            state <= imm1(byte_data, 3'd0, osz, asz) != 0 ? IMM : DONE;
                        end
                    end
                end
                OP2: begin
                    opcode <= byte_data;
                    if (modrm2(byte_data)) begin
                        has_modrm <= 1;
                        state <= MODRM;
                    end else begin
                        imm_size <= imm_two(byte_data, osz);
                        imm_left <= imm_two(byte_data, osz);
                        imm2_left <= 0;
                        state <= imm_two(byte_data, osz) != 0 ? IMM : DONE;
                    end
                end
                MODRM: begin
                    modrm <= byte_data;
                    disp_size <= next_disp;
                    disp_left <= next_disp;
                    imm_size <= next_imm;
                    imm_left <= next_imm;
                    imm2_left <= 0;
                    if (next_sib) state <= SIB;
                    else if (next_disp != 0) state <= DISP;
                    else if (next_imm != 0) state <= IMM;
                    else state <= DONE;
                end
                SIB: begin
                    sib <= byte_data;
                    if (modrm[7:6] == 0 && byte_data[2:0] == 5) begin
                        disp_size <= 4;
                        disp_left <= 4;
                        state <= DISP;
                    end else if (disp_left != 0) state <= DISP;
                    else if (imm_left != 0) state <= IMM;
                    else state <= DONE;
                end
                DISP: begin
                    disp[(disp_size - disp_left)*8 +: 8] <= byte_data;
                    disp_left <= disp_left - 1'b1;
                    if (disp_left == 1) begin
                        if (imm_left != 0) state <= IMM;
                        else state <= DONE;
                    end
                end
                IMM: begin
                    imm[(imm_size - imm_left)*8 +: 8] <= byte_data;
                    imm_left <= imm_left - 1'b1;
                    if (imm_left == 1) state <= imm2_left != 0 ? IMM2 : DONE;
                end
                IMM2: begin
                    imm2[(opcode == 8'hc8 ? 4'd0 : {1'b0, 3'd2 - imm2_left})*4'd8 +: 8] <= byte_data;
                    imm2_left <= imm2_left - 1'b1;
                    if (imm2_left == 1) state <= DONE;
                end
                default: ;
            endcase
        end
    end
    assign length = count;
    assign started = count != 0;
    // Sign extension of short displacements happens in the address unit.
endmodule
