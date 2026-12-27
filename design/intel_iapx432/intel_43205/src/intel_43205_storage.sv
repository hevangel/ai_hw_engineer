// iAPX 43205 storage controller: one 4-byte word of the array per operation.
// Sources: 172487-001 pp.5-10, 6-7 to 6-9, 10-1, 10-2, C-8, C-15, C-16, C-19, C-29 to
// C-34; 210963-001 pp.18, 19; US 4,480,307 for the order of the SLAD cycles.
//
// Cycle: address, wait, two data cycles in, check, two data cycles out,
// precharge. Every write is a read, check, merge and write (p.5-10), except
// clearing, which does not read.
//
// There is no reset: every state leads to idle within a few clocks. INIT stops
// new operations but lets a running one finish (p.C-25).
module intel_43205_storage #(
    // ASSUMPTION: K26. Lengths are not documented. With these, Clear Memory takes
    // 5 clocks a word: 41 ms for 256 Kbytes at 8 MHz, against about 40 ms
    // on p.6-9, which names no clock.
    parameter int unsigned AccessClocks    = 2,  // from address to data, nominal
    parameter int unsigned PrechargeClocks = 2   // RAS inactive between cycles, 2 or more
) (
`ifdef FORMAL
    output logic [3:0]  f_state_o,
    output logic [3:0]  f_timer_o,
    output logic        f_from_refresh_o,
    output logic [2:0]  f_kind_o,
`endif
    input  logic        clk,
    input  logic        init_i,
    output logic        busy_o,

    // Registers
    input  logic [1:0]  partial_type_i,    // 01 bits 13:12
    input  logic [1:0]  ram_type_i,        // 01 bits 15:14
    input  logic        nominal_speed_i,   // 01 bit 8: 0 adds one clock
    input  logic [5:0]  spare_select_i,    // 0A
    input  logic        dis_correct_i,     // Diagnostic bit 8
    input  logic        scrub_en_i,        // Diagnostic bit 9

    // Accesses and commands
    input  logic        acc_req_i,         // held until acc_start_o
    input  logic        acc_hold_i,        // Clear Memory is starting or running
    input  logic [2:0]  acc_kind_i,
    input  logic [19:0] acc_addr_i,        // word within the array, from 0
    input  logic [3:0]  acc_be_i,
    input  logic [31:0] acc_wdata_i,       // check bits in 6:0 for KindWriteEcc
    output logic        acc_start_o,       // the operation is taken in this clock
    output logic        acc_result_o,      // read data and error flags are valid
    output logic        acc_done_o,        // the operation ends with this clock
    output logic        acc_correctable_o,
    output logic        acc_uncorrectable_o,
    output logic        fbe_o,             // Force Bad ECC carried out
    output logic [31:0] rd_raw_o,          // as read
    output logic [31:0] rd_data_o,         // corrected, unless disabled
    output logic [6:0]  rd_check_o,

    // Refresh block
    input  logic        op_req_i,
    input  logic        op_urgent_i,
    input  logic        op_clear_i,
    input  logic [19:0] op_addr_i,
    output logic        op_start_o,
    output logic        op_result_o,
    output logic        op_correctable_o,
    output logic        op_uncorrectable_o,
    input  logic        op_writeback_i,
    output logic        op_done_o,

    // For the array error log, valid with either result
    output logic [19:0] cur_addr_o,
    output logic [6:0]  syndrome_o,

    // Storage bus. Strobes are active high here; the pads invert them.
    output logic [19:0] slad_o,
    output logic        slad_oe_o,
    input  logic [19:0] slad_i,
    output logic        ras_o,
    output logic        we_o,
    output logic        dein_o,
    output logic        dein_next_o,       // dein_o of the next clock
    output logic        refresh_o
);

    localparam logic [2:0] KindRead     = 3'd0;
    localparam logic [2:0] KindWrite    = 3'd1;
    localparam logic [2:0] KindForceBad = 3'd2;
    localparam logic [2:0] KindWriteEcc = 3'd3;
    localparam logic [2:0] KindClear    = 3'd4;
    localparam logic [2:0] KindReadEcc  = 3'd5;

    localparam logic [3:0] StIdle   = 4'd0;
    localparam logic [3:0] StAddr   = 4'd1;
    localparam logic [3:0] StWait   = 4'd2;
    localparam logic [3:0] StInHi   = 4'd3;
    localparam logic [3:0] StInLo   = 4'd4;
    localparam logic [3:0] StCheck  = 4'd5;
    localparam logic [3:0] StOutHi  = 4'd6;
    localparam logic [3:0] StOutLo  = 4'd7;
    localparam logic [3:0] StFinish = 4'd8;

    logic [3:0]  state;
    logic [3:0]  timer;
    logic        from_refresh;
    logic [2:0]  kind;
    logic [19:0] addr;
    logic [3:0]  be;
    logic [31:0] wdata;
    logic [39:0] cells;                    // both SLAD halves, the first one on top
    logic [39:0] out_cells;

`ifdef FORMAL
    assign f_state_o        = state;
    assign f_timer_o        = timer;
    assign f_from_refresh_o = from_refresh;
    assign f_kind_o         = kind;
`endif

    // Order of service (p.C-16): timed refresh, accesses, continuous refresh.
    logic idle;
    assign idle        = state == StIdle;
    assign busy_o      = !idle;
    assign op_start_o  = idle && !init_i && op_req_i
                       && (op_urgent_i || !acc_req_i || acc_hold_i);
    assign acc_start_o = idle && !init_i && acc_req_i && !acc_hold_i && !op_start_o;

    logic is_clear, is_read;
    assign is_clear = kind == KindClear;
    assign is_read  = !from_refresh && (kind == KindRead || kind == KindReadEcc);

    // Address
    logic [19:0] array_addr, slad_addr;
    intel_43205_array_map u_map (
        .word_addr_i(addr), .partial_type_i(partial_type_i), .ram_type_i(ram_type_i),
        .array_addr_o(array_addr), .slad_o(slad_addr));

    // Spare bit: it replaces one of the 39 bits on reads (p.C-19).
    // ASSUMPTION: K27. The replaced chip is still written. An unused spare is
    // written with 0.
    logic [38:0] word, new_word;           // check bits 38:32, data 31:0
    logic        new_spare;
    always_comb begin
        word = {cells[19:13], cells[39:20], cells[12:1]};
        for (int b = 0; b < 39; b++)
            if (spare_select_i == 6'(b)) word[b] = cells[0];
    end
    always_comb begin
        new_spare = 1'b0;
        for (int b = 0; b < 39; b++)
            if (spare_select_i == 6'(b)) new_spare = new_word[b];
    end

    logic [31:0] fixed, merged;
    logic [6:0]  new_check;
    logic        correctable, uncorrectable;
    intel_43205_ecc u_ecc (
        .wr_data_i(merged), .wr_addr_i(array_addr),
        .force_bad_i(!from_refresh && kind == KindForceBad), .wr_check_o(new_check),
        .rd_data_i(word[31:0]), .rd_check_i(word[38:32]), .rd_addr_i(array_addr),
        .correct_en_i(from_refresh || !dis_correct_i),
        .rd_data_o(fixed), .syndrome_o(syndrome_o),
        .correctable_o(correctable), .uncorrectable_o(uncorrectable));

    always_comb begin
        merged = fixed;
        if (is_clear) begin
            merged = '0;
        end else if (!from_refresh && kind == KindWrite) begin
            for (int i = 0; i < 4; i++)
                if (be[i]) merged[8*i +: 8] = wdata[8*i +: 8];
        end
    end
    assign new_word = {(!from_refresh && kind == KindWriteEcc) ? wdata[6:0] : new_check, merged};

    // Results
    // ASSUMPTION: K58. Force Bad ECC may be repeated after an error report (p.8-4). It then
    // finds its own mark, which is no new error.
    logic marked;
    assign marked              = kind == KindForceBad && syndrome_o == 7'h7F;
    logic checked;
    assign checked             = state == StCheck;
    assign acc_result_o        = checked && !from_refresh;
    // Access ECC Bits reads without checking (p.C-31).
    assign acc_correctable_o   = acc_result_o && correctable && kind != KindReadEcc;
    assign acc_uncorrectable_o = acc_result_o && uncorrectable && kind != KindReadEcc
                               && !marked;
    assign op_result_o         = checked && from_refresh;
    assign op_correctable_o    = op_result_o && correctable;
    assign op_uncorrectable_o  = op_result_o && uncorrectable;
    assign rd_raw_o            = word[31:0];
    assign rd_data_o           = fixed;
    assign rd_check_o          = word[38:32];
    assign cur_addr_o          = addr;

    // An uncorrectable error stops the write only while scrubbing is enabled
    // (pp.10-2, C-16).
    logic write_back;
    assign write_back = from_refresh ? op_writeback_i
                                     : !is_read && !(uncorrectable && scrub_en_i && !marked);

    // The last clock of an operation. The idle clock after it counts as precharge.
    logic last;
    assign last       = state == StFinish && timer == 4'd0;
    assign acc_done_o = last && !from_refresh;
    assign op_done_o  = last && from_refresh;
    assign fbe_o      = acc_done_o && kind == KindForceBad;

    always_ff @(posedge clk) begin
        timer <= (timer == 4'd0) ? 4'd0 : timer - 4'd1;
        unique case (state)
            StIdle: begin
                if (op_start_o || acc_start_o) begin
                    state        <= StAddr;
                    from_refresh <= op_start_o;
                    kind         <= op_start_o ? (op_clear_i ? KindClear : KindRead) : acc_kind_i;
                    addr         <= op_start_o ? op_addr_i : acc_addr_i;
                    be           <= acc_be_i;
                    wdata        <= acc_wdata_i;
                end
            end
            StAddr: begin
                state <= is_clear ? StOutHi : StWait;
                timer <= 4'(AccessClocks - 1) + (nominal_speed_i ? 4'd0 : 4'd1);
            end
            StWait:  if (timer == 4'd0) state <= StInHi;
            StInHi:  state <= StInLo;
            StInLo:  state <= StCheck;
            StCheck: begin
                state <= write_back ? StOutHi : StFinish;
                timer <= 4'(PrechargeClocks - 2);
            end
            StOutHi: state <= StOutLo;
            StOutLo: begin
                state <= StFinish;
                timer <= 4'(PrechargeClocks - 2);
            end
            StFinish: if (timer == 4'd0) state <= StIdle;
            default: state <= StIdle;
        endcase

        // ASSUMPTION: K6. First D31 to D12, then D11 to D0, check bits and spare.
        // ASSUMPTION: K28. The second half is E6 to E0, D11 to D0, spare from
        // SLAD19 down: the array order of pp.6-7, 6-8.
        if (state == StInHi) cells[39:20] <= slad_i;
        if (state == StInLo) cells[19:0]  <= slad_i;
        if (state == StAddr || state == StCheck)
            out_cells <= {new_word[31:12], new_word[38:32], new_word[11:0], new_spare};
    end

    always_comb begin
        slad_o    = '0;
        slad_oe_o = 1'b0;
        unique case (state)
            StAddr:  begin slad_o = slad_addr;        slad_oe_o = 1'b1; end
            StOutHi: begin slad_o = out_cells[39:20]; slad_oe_o = 1'b1; end
            StOutLo: begin slad_o = out_cells[19:0];  slad_oe_o = 1'b1; end
            default: ;
        endcase
    end
    // RAS holds the address until the check has decided on the write.
    assign ras_o     = state >= StAddr && state <= StOutLo;
    assign dein_o    = state == StInHi || state == StInLo;
    assign dein_next_o = (state == StWait && timer == 4'd0) || state == StInHi;
    // The write pulse comes once both halves have been sent.
    assign we_o      = state == StOutLo;
    // ASSUMPTION: K24. Clear Memory cycles refresh all banks as well.
    assign refresh_o = ras_o && from_refresh;

endmodule
