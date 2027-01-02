// Intel 243007-002 table 4-2. Physical MM numbers are independent of TOP.
module p2_mmx_exec (
    input  logic [7:0] opcode, modrm, imm,
    input  logic [7:0][63:0] mm,
    input  logic [31:0] gpr,
    input  logic [63:0] load_data,
    input  logic em, ts, pending_mf, retire,
    input  logic [15:0] status,
    input  logic [7:0] empty,
    output logic recognized,
    output logic [4:0] fault,
    output logic [3:0] mem_bytes,
    output logic mem_store,
    output logic fp_we, gpr_we, store_we,
    output logic [2:0] dst,
    output logic [79:0] write_data,
    output logic [15:0] next_status,
    output logic [7:0] next_empty
);
    wire [2:0] r = modrm[5:3];
    wire [2:0] rm = modrm[2:0];
    wire mem = modrm[7:6] != 3;
    wire emms = opcode == 8'h77;
    wire movd = opcode == 8'h6e || opcode == 8'h7e;
    wire movq = opcode == 8'h6f || opcode == 8'h7f;
    wire reverse = opcode == 8'h7e || opcode == 8'h7f;
    wire immediate = opcode >= 8'h71 && opcode <= 8'h73;
    wire group_ok = !mem && (r == 2 || r == 6 || (r == 4 && opcode != 8'h73));

    // Map /2, /4 and /6 to the D, E and F rows of the variable shifts.
    wire [7:0] operation = immediate ? {2'b11, r[2:1], opcode[3:0]} : opcode;
    wire [63:0] source = mem ? load_data : mm[rm];
    logic alu_valid;
    logic [63:0] result;
    p2_mmx_alu alu (
        .opcode(operation), .a(mm[immediate ? rm : r]),
        .b(immediate ? {56'b0, imm} : source), .valid(alu_valid), .result
    );

    assign recognized = emms || movd || movq || (alu_valid && (!immediate || group_ok));
    assign fault = !recognized || em ? 5'd6 : ts ? 5'd7 : pending_mf ? 5'd16 : 5'd0;
    wire access = mem && !emms && fault == 0;
    wire narrow = movd || (opcode >= 8'h60 && opcode <= 8'h62);
    assign mem_bytes = access ? (narrow ? 4'd4 : 4'd8) : 0;
    assign mem_store = access && reverse;

    wire commit = retire && fault == 0;
    assign store_we = commit && mem_store;
    assign gpr_we = commit && !mem && opcode == 8'h7e;
    assign fp_we = commit && !emms && !mem_store && !gpr_we;
    assign dst = immediate || reverse ? rm : r;
    assign next_empty = commit ? {8{emms}} : empty;
    assign next_status = commit ? status & 16'hc7ff : status;

    // Only fp_we consumes the high 16 bits. Stores and MOVD to a GPR
    // use the low bytes selected by the instruction.
    always_comb begin
        write_data = {16'hffff, result};
        case (opcode)
            8'h6e: write_data[63:0] = {32'b0, mem ? load_data[31:0] : gpr};
            8'h6f: write_data[63:0] = source;
            8'h7e: write_data[63:0] = {32'b0, mm[r][31:0]};
            8'h7f: write_data[63:0] = mm[r];
            default: ;
        endcase
    end
endmodule
