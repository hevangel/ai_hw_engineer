// iAPX 43205 commands that use the storage array: registers 14 to 16, 18, 19 and
// the array read of 1B. Source: 172487-001 pp.C-29 to C-35, 10-7, 10-8.
//
// The reply is offered with reply_valid_o until reply_taken_i. Clear Memory
// replies first (p.C-33) and starts once its reply has been taken; all others reply
// when their array operation has ended. The detector checks of Test Detection are
// in intel_43205_checker.
module intel_43205_array_cmd (
    input  logic        clk,
    input  logic        init_i,

    input  logic        cmd_valid_i,       // from the register block, when idle
    input  logic        cmd_write_i,
    input  logic [4:0]  cmd_addr_i,
    input  logic [1:0]  cmd_be_i,
    input  logic [15:0] cmd_wdata_i,
    output logic        busy_o,
    output logic        reply_valid_o,
    output logic [15:0] reply_data_o,
    input  logic        reply_taken_i,
    output logic        clear_start_o,
    output logic        test_begin_o,      // Test Detection waits for its array read
    output logic        test_run_o,        // that read is running

    // Storage controller
    output logic        acc_req_o,
    output logic [2:0]  acc_kind_o,
    output logic [3:0]  acc_be_o,
    output logic [31:0] acc_wdata_o,
    input  logic        acc_start_i,
    input  logic        acc_result_i,
    input  logic        acc_done_i,
    input  logic [31:0] rd_raw_i,
    input  logic [6:0]  rd_check_i
);

    localparam logic [2:0] KindRead     = 3'd0;
    localparam logic [2:0] KindWrite    = 3'd1;
    localparam logic [2:0] KindWriteEcc = 3'd3;
    localparam logic [2:0] KindClear    = 3'd4;
    localparam logic [2:0] KindReadEcc  = 3'd5;

    localparam logic [1:0] StIdle  = 2'd0;
    localparam logic [1:0] StReq   = 2'd1;
    localparam logic [1:0] StRun   = 2'd2;
    localparam logic [1:0] StReply = 2'd3;

    logic [1:0]  state;
    logic [4:0]  which;
    logic        is_write;
    logic [1:0]  be;
    logic [15:0] wdata;

    // Toggle, Test Report, Interchange, Detach and Attach act through error
    // reports: see intel_43205_errors.
    logic mine;
    assign mine = cmd_addr_i >= 5'h14 && cmd_addr_i <= 5'h1B && cmd_addr_i != 5'h17
               && cmd_addr_i != 5'h1A;

    always_ff @(posedge clk) begin
        if (init_i) begin
            state <= StIdle;
        end else begin
            unique case (state)
                StIdle: if (cmd_valid_i && mine) begin
                    state    <= (cmd_addr_i == 5'h18) ? StReply : StReq;
                    which    <= cmd_addr_i;
                    is_write <= cmd_write_i;
                    be       <= cmd_be_i;
                    wdata    <= cmd_wdata_i;
                end
                StReq:   if (acc_start_i) state <= StRun;
                StRun:   if (acc_done_i) state <= StReply;
                StReply: if (reply_taken_i) state <= StIdle;
            endcase
        end
        if (state == StRun && acc_result_i) begin
            // Uncorrected (pp.C-29, C-30).
            // ASSUMPTION: K31. Test Detection returns uncorrected data as well.
            unique case (which)
                5'h15:   reply_data_o <= rd_raw_i[31:16];
                5'h16:   reply_data_o <= {9'b0, rd_check_i};
                default: reply_data_o <= rd_raw_i[15:0];
            endcase
        end
    end

    assign busy_o        = state != StIdle;
    assign reply_valid_o = state == StReply;
    assign clear_start_o = reply_valid_o && reply_taken_i && which == 5'h18 && !init_i;
    assign acc_req_o     = state == StReq && !init_i;
    assign test_begin_o  = state == StReq && which == 5'h1B;
    assign test_run_o    = state == StRun && which == 5'h1B;

    // A write keeps the corrected other half (pp.C-29, C-30). Its data is on
    // both halves, and the byte enables choose.
    always_comb begin
        acc_be_o    = (which == 5'h15) ? {be, 2'b00} : {2'b00, be};
        acc_wdata_o = {wdata, wdata};
        unique case (which)
            // ASSUMPTION: K29. Without the low byte there are no check bits to write.
            5'h16:   acc_kind_o = (is_write && be[0]) ? KindWriteEcc : KindReadEcc;
            5'h19:   acc_kind_o = KindClear;
            default: acc_kind_o = is_write ? KindWrite : KindRead;
        endcase
    end

endmodule
