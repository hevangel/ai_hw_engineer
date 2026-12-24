// iAPX 43204 address map (combinational): does this BIU serve a processor access, or a
// part of it, and with which memory bus request?
// Sources: 172487-001 pp.6-11 to 6-14, 9-3, B-8 to B-22, App. E; 210963-001 p.14;
// 171873-001 Table 1. J numbers refer to spec/spec.md.
//
// Every BIU of a module decides alone, from its own registers (p.6-11).
module intel_43204_access_map (
    // From the first two cycles of the access
    input  logic        other_i,           // ACD15: not memory
    input  logic [2:0]  length_i,          // ACD12:10
    input  logic [1:0]  modifier_i,        // ACD9:8
    input  logic [23:0] addr_i,

    // Registers of this BIU
    input  logic [2:0]  bus_id_i,
    input  logic [3:0]  bus_state_i,       // BEB BEN EB EN
    input  logic        disable_i,         // State bit 7
    input  logic [2:0]  mask_i,            // Interleave
    input  logic [7:0]  mem_start_i,
    input  logic [7:0]  mem_end_i,         // inclusive (p.B-17)

    output logic [2:0]  kind_o,
    output logic        answer_o,          // this BIU answers the processor
    // Memory: which part is served here. Both are set for a whole access.
    output logic        low_o,
    output logic        high_o,
    output logic [23:0] bus_addr_o,        // first byte of this part, reordered
    output logic [4:0]  bus_bytes_o,       // 1 to 16
    output logic [2:0]  skip_o,            // full transfers of the low part to wait for
    output logic        shift_o,           // high part that starts on ACD15:8
    // Registers
    output logic [4:0]  reg_o,
    output logic [5:0]  reg_module_o,
    output logic [1:0]  reg_be_o
);

    localparam logic [2:0] KindNone   = 3'd0; // not for this BIU
    localparam logic [2:0] KindMemory = 3'd1;
    localparam logic [2:0] KindNode   = 3'd2; // a register, over the memory bus
    localparam logic [2:0] KindOwn    = 3'd3; // "my-BIU": own register, no bus request
    localparam logic [2:0] KindLocal  = 3'd4; // processor ID, or IPC register (over the bus)

    logic en, eb;
    assign {eb, en} = bus_state_i[1:0];

    // ------------------------------------------------------------- memory
    logic [4:0] bytes;
    always_comb begin
        unique case (length_i)
            3'd0: bytes = 5'd1;
            3'd1: bytes = 5'd2;
            3'd2: bytes = 5'd4;
            3'd3: bytes = 5'd6;
            3'd4: bytes = 5'd8;
            3'd5: bytes = 5'd10;
            3'd6: bytes = 5'd16;
            3'd7: bytes = 5'd0;            // 32 bytes: J18
        endcase
    end

    // ASSUMPTION: J10. Bit 6 is compared with bus ID bit 0 and bit 7 with bus ID bit 1,
    // each only if the mask interleaves on it. The back-up range is that of the bus with
    // bus ID bit 1 inverted.
    function automatic logic mine(input logic [7:0] region, input logic a7, input logic a6);
        logic row, normal, backup;
        row    = !mask_i[0] || a6 == bus_id_i[0];
        normal = row && (!mask_i[1] || a7 == bus_id_i[1]);
        backup = row && (!mask_i[1] || a7 != bus_id_i[1]);
        mine   = region >= mem_start_i && region <= mem_end_i && !disable_i
               && ((en && normal) || (eb && backup));
    endfunction

    // Only a 64-byte boundary can lie between two owners, and an access crosses at most
    // one of them.
    logic [24:0] last;
    logic [6:0]  room;
    logic [4:0]  below;
    logic        crosses, first_mine, last_mine, apart, any;
    assign last       = {1'b0, addr_i} + {20'b0, bytes} - 25'd1;
    assign crosses    = last[24:6] != {1'b0, addr_i[23:6]};
    assign room       = 7'd64 - {1'b0, addr_i[5:0]};
    assign below      = room[4:0];         // bytes below the boundary, used if crossed
    assign first_mine = mine(addr_i[23:16], addr_i[7], addr_i[6]);
    // ASSUMPTION: J28. Nobody owns bytes beyond the top of the address space.
    assign last_mine  = !last[24] && mine(last[23:16], last[7], last[6]);
    // ASSUMPTION: J27. A bus that serves both halves of a pair interleaved on bit 7 alone
    // has the two sides of a 128-byte boundary at distant bus addresses. One request
    // cannot carry that, so nobody answers. It takes two buses of memory moved to one,
    // where software must keep each access within one array (p.6-13).
    assign apart      = crosses && first_mine && last_mine && mask_i[1:0] == 2'b10
                      && addr_i[7] != last[7];
    assign any        = !other_i && length_i != 3'd7 && !apart && (first_mine || last_mine);
    assign low_o      = any && first_mine;
    assign high_o     = any && last_mine;

    logic [23:0] from;
    assign from        = low_o ? addr_i : {last[23:6], 6'd0};
    assign bus_bytes_o = !any ? 5'd0 : low_o && high_o ? bytes : low_o ? below : bytes - below;
    assign shift_o     = high_o && !low_o && below[0];
    assign skip_o      = high_o && !low_o ? below[3:1] : 3'd0;

    // Table B-5. ASSUMPTION: J32. The reserved mask 100 is treated as 000.
    always_comb begin
        unique case (mask_i)
            3'b001:  bus_addr_o = {from[6], from[23:7], from[5:0]};
            3'b010:  bus_addr_o = {from[7], from[23:8], from[6:0]};
            3'b011:  bus_addr_o = {from[7:6], from[23:8], from[5:0]};
            3'b101:  bus_addr_o = {from[8], from[6], from[23:9], from[7], from[5:0]};
            3'b110:  bus_addr_o = {from[8:7], from[23:9], from[6:0]};
            3'b111:  bus_addr_o = {from[8:6], from[23:9], from[5:0]};
            default: bus_addr_o = from;
        endcase
    end

    // ---------------------------------------------------------- registers
    // ASSUMPTION: J26. One byte, or two at an even address (F-4). Anything else, a
    // reserved modifier and unknown P-local registers get no answer, so a bus error.
    logic shape_ok, node, local_reg, answers_local;
    assign shape_ok  = other_i && modifier_i == 2'b11
                     && (length_i == 3'd0 || (length_i == 3'd1 && !addr_i[0]));
    assign node      = shape_ok && addr_i[23:21] == 3'b111 && addr_i[9:7] == bus_id_i;
    // IPC accesses use buses 0 and 2. Bus 0 answers if its normal range is enabled, bus 2 if
    // its back-up range is. The other one only keeps its copy of the register up to date
    // (p.9-3). ASSUMPTION: J25. The same BIU answers for the processor ID.
    // ASSUMPTION: J43. A BIU whose bus is out of use leaves the IPC register to the other.
    assign answers_local = (bus_id_i == 3'd0 && en) || (bus_id_i == 3'd2 && eb);
    assign local_reg = shape_ok && addr_i[23:21] == 3'b000 && addr_i[7:2] == 6'd0
                     && (answers_local || (addr_i[1] && !bus_id_i[2] && !bus_id_i[0] && (en || eb)));
    assign answer_o  = kind_o != KindNone && (kind_o != KindLocal || answers_local);

    assign reg_o        = local_reg ? (addr_i[1] ? 5'h0C : 5'h0A) : addr_i[14:10];
    assign reg_module_o = addr_i[6:1];
    assign reg_be_o     = length_i == 3'd1 ? 2'b11 : addr_i[0] ? 2'b10 : 2'b01;

    always_comb begin
        if (any)            kind_o = KindMemory;
        else if (local_reg) kind_o = KindLocal;
        else if (node)      kind_o = (&addr_i[6:1]) ? KindOwn : KindNode;
        else                kind_o = KindNone;
    end

    logic unused_ok;
    assign unused_ok = &{1'b0, bus_state_i[3:2], room[6:5], last[5:0]};

endmodule
