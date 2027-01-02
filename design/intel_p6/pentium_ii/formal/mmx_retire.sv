module mmx_retire (
    input logic [7:0] opcode, modrm, imm,
    input logic [7:0][63:0] mm,
    input logic [31:0] gpr,
    input logic [63:0] load_data,
    input logic em, ts, pending_mf, retire,
    input logic [15:0] status,
    input logic [7:0] empty,
    output logic ok
);
    logic recognized, mem_store, fp_we, gpr_we, store_we;
    logic [4:0] fault;
    logic [3:0] mem_bytes;
    logic [2:0] dst;
    logic [79:0] write_data;
    logic [15:0] next_status;
    logic [7:0] next_empty;
    p2_mmx_exec dut (.*);

    wire blocked = !recognized || em || ts || pending_mf;
    wire writes = fp_we || gpr_we || store_we;
    wire preserve = !writes && next_status == status && next_empty == empty;
    wire exclusive = !(fp_we && gpr_we || fp_we && store_we || gpr_we && store_we);
    wire update = next_status == {status[15:14],3'b0,status[10:0]} &&
                  (opcode == 8'h77 ? !writes && next_empty == 255 :
                   writes && exclusive && next_empty == 0);
    assign ok = ((fault != 0) == blocked) &&
                (!blocked || (!mem_store && mem_bytes == 0)) &&
                (!fp_we || write_data[79:64] == 16'hffff) &&
                (!store_we || (mem_store && (mem_bytes == 4 || mem_bytes == 8))) &&
                (!retire || blocked ? preserve : update);
endmodule
