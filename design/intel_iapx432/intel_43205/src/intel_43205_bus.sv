// iAPX 43205 memory bus side: receives requests, carries them out in order and
// replies. Sources: 172487-001 pp.5-10, 5-11, 6-9, 6-10, 7-7, 9-4, C-18, E-1,
// F-2 to F-8; US 4,480,307 for Force Bad ECC, the RMW lock and overlap of a reply
// with the next access.
//
// The queue holds four requests (p.6-10). An entry keeps its write data, then its
// reply data, until the reply is on the bus.
module intel_43205_bus (
`ifdef FORMAL
    output logic [2:0]  f_live_o,          // accepted requests still owed a reply
    output logic [3:0]  f_mine_o,
    output logic [1:0]  f_state_o,
    output logic [1:0]  f_grants_o,
    output logic [1:0]  f_depth_o,
    output logic        f_expire_o,
    output logic        f_next_free_o,
    output logic        f_index_ok_o,
    output logic [3:0]  f_beat_o,
    output logic        f_in_request_o,
    output logic        f_queue_ok_o,      // pointers and flags agree
    output logic        f_tx_o,
    output logic [3:0]  f_tx_beat_o,
    output logic        f_tx_last_o,
    output logic        f_lock_wait_o,     // a granted RMW read still waits to reply
    output logic        f_lock_sent_o,     // its reply starts
    output logic        f_unlock_o,
    output logic        f_running_o,
`endif
    input  logic        clk,
    input  logic        init_i,

    // Memory bus. RQ and CONT are active high here.
    input  logic [15:0] macd_i,
    input  logic [2:0]  ctl_i,
    input  logic [1:0]  chk_i,
    input  logic        rq_i,
    input  logic        cont_i,
    output logic [15:0] macd_o,
    output logic [2:0]  ctl_o,
    output logic [1:0]  chk_o,
    output logic        mbout_o,           // this node drives the bus
    output logic        parity_bad_o,      // unconditional, for INIT
    output logic        parity_err_o,      // to be reported

    // Registers
    input  logic [5:0]  module_id_i,
    input  logic [2:0]  bus_id_i,
    input  logic        mem_on_i,          // Memory Enabled and not detached
    input  logic [7:0]  mem_start_i,
    input  logic [7:0]  mem_end_i,
    input  logic        dis_parity_i,      // Diagnostic bit 0
    input  logic        staging_i,         // return checked and corrected data
    input  logic [7:0]  timeout_duration_i,
    output logic [7:0]  timeout_msb_o,
    output logic        reg_req_o,
    output logic        reg_write_o,
    output logic [4:0]  reg_addr_o,
    output logic [1:0]  reg_be_o,
    output logic [15:0] reg_wdata_o,
    input  logic [15:0] reg_rdata_i,

    // Commands that need the storage array
    input  logic        cmd_busy_i,
    input  logic        cmd_reply_valid_i,
    input  logic [15:0] cmd_reply_data_i,
    output logic        cmd_reply_taken_o,

    // Storage controller
    output logic        acc_req_o,
    output logic [2:0]  acc_kind_o,
    output logic [19:0] acc_addr_o,
    output logic [3:0]  acc_be_o,
    output logic [31:0] acc_wdata_o,
    input  logic        acc_start_i,
    input  logic        acc_result_i,
    input  logic        acc_done_i,
    input  logic [31:0] rd_raw_i,
    input  logic [31:0] rd_data_i,

    output logic        locked_o
);

    localparam logic [3:0] OpRead     = 4'b0000;
    localparam logic [3:0] OpRmwRead  = 4'b0001;
    localparam logic [3:0] OpRmwWrite = 4'b0011;
    localparam logic [3:0] OpRegRead  = 4'b0100;
    localparam logic [3:0] OpRegWrite = 4'b0101;
    localparam logic [3:0] OpForceBad = 4'b1010;  // ledger J8

    localparam logic [2:0] KindRead     = 3'd0;
    localparam logic [2:0] KindWrite    = 3'd1;
    localparam logic [2:0] KindForceBad = 3'd2;

    // ------------------------------------------------------------- reception
    logic       req_beat, req_last, may_reply, timeout_mine, accept;
    logic [3:0] beat;
    intel_43205_bus_monitor u_monitor (
`ifdef FORMAL
        .f_mine_o(f_mine_o), .f_state_o(f_state_o), .f_grants_o(f_grants_o),
        .f_depth_o(f_depth_o), .f_expire_o(f_expire_o), .f_next_free_o(f_next_free_o),
        .f_index_ok_o(f_index_ok_o), .f_beat_o(f_beat_o),
        .f_in_request_o(f_in_request_o),
`endif
        .clk(clk), .init_i(init_i), .macd_i(macd_i), .ctl_i(ctl_i), .chk_i(chk_i),
        .rq_i(rq_i), .cont_i(cont_i), .parity_bad_o(parity_bad_o),
        .req_beat_o(req_beat), .beat_o(beat), .req_last_o(req_last), .accept_i(accept),
        .may_reply_o(may_reply), .timeout_mine_o(timeout_mine),
        .timeout_duration_i(timeout_duration_i), .timeout_msb_o(timeout_msb_o));

    assign parity_err_o = parity_bad_o && !dis_parity_i && !init_i;

    logic [15:0] header, low_addr, addr_now;
    logic        bad_beat;                 // a parity error earlier in this message
    assign addr_now = (beat == 4'd1) ? macd_i : low_addr;

    logic        hit, is_memory, is_register;
    logic [19:0] word_addr;
    intel_43205_addr_map u_addr_map (
        .bus_addr_i({header[7:0], addr_now}), .mem_start_i(mem_start_i), .mem_end_i(mem_end_i),
        .enable_i(mem_on_i), .hit_o(hit), .word_addr_o(word_addr));

    // ASSUMPTION: K34. Reserved address bits 20:15 are ignored, and the bus ID is
    // compared even while the back-up bus is in use.
    assign is_memory   = header[15:14] == 2'b00 || header[15:12] == OpForceBad;
    assign is_register = header[15:13] == 3'b010 && header[7:5] == 3'b111
                       && addr_now[9:7] == bus_id_i && addr_now[6:1] == module_id_i;

    // Queue. wr: next free entry; ready: end of the entries that may be used;
    // ex: being carried out; rd: next to reply.
    logic [3:0]   op [4];
    logic [3:0]   len [4];                 // bytes - 1; bit 0 is B for registers
    logic [21:0]  addr [4];                // byte address in the array, or register address
    logic [511:0] data;                    // 16 bytes for each entry
    logic [3:0]   dead;                    // timed out: no reply
    logic [3:0]   done;
    logic [3:0]   refused;                 // RMW read while locked
    logic [2:0]   wr, ready, ex, rd;
    logic         full;
    logic [1:0]   settle;
    assign full = (wr - rd) == 3'd4;

    // ASSUMPTION: K35. A request that finds the queue full is not answered. That
    // needs earlier requests to have timed out, as during a long Clear Memory.
    assign accept = (is_memory ? hit : is_register) && !full && !bad_beat && !parity_err_o;

    // The oldest request still owed a reply is the one that timed out.
    logic [1:0] oldest;
    always_comb begin
        oldest = rd[1:0];
        for (int i = 3; i >= 0; i--)
            if (3'(i) < (wr - rd) && !dead[2'(rd + 3'(i))] && !(tx && i == 0))
                oldest = 2'(rd + 3'(i));
    end

    // -------------------------------------------------------------- execution
    localparam logic [2:0] ExIdle = 3'd0;
    localparam logic [2:0] ExReq  = 3'd1;
    localparam logic [2:0] ExRun  = 3'd2;
    localparam logic [2:0] ExReg  = 3'd3;
    localparam logic [2:0] ExCmd  = 3'd4;
    logic [2:0]   ex_state;
    logic [2:0]   word;                    // 4-byte word within the access, 0 to 4
    logic         locked;
    logic [3:0]   ex_op, ex_len;
    logic [21:0]  ex_addr;
    logic [127:0] ex_data;
    assign ex_op    = op[ex[1:0]];
    assign ex_len   = len[ex[1:0]];
    assign ex_addr  = addr[ex[1:0]];
    assign ex_data  = data[{ex[1:0], 7'd0} +: 128];
    assign locked_o = locked;

    // Byte j of this word is byte pos[j] of the access. The first byte of an
    // access travels on MACD7:0 whatever its address (Table F-2; ledger J10).
    logic [5:0] pos [4];
    logic       last_word;
    always_comb begin
        for (int j = 0; j < 4; j++) begin
            pos[j]              = {1'b0, word, 2'(j)} - {4'b0, ex_addr[1:0]};
            acc_be_o[j]         = pos[j] <= {2'b0, ex_len};
            acc_wdata_o[8*j +: 8] = ex_data[8*pos[j][3:0] +: 8];
        end
        last_word = pos[3] >= {2'b0, ex_len} && !pos[3][5];
    end
    assign acc_addr_o = ex_addr[21:2] + {17'b0, word};
    assign acc_req_o  = ex_state == ExReq && !init_i;
    always_comb begin
        unique case (ex_op)
            OpRead, OpRmwRead: acc_kind_o = KindRead;
            OpForceBad:        acc_kind_o = KindForceBad;
            default:           acc_kind_o = KindWrite;
        endcase
    end

    logic ex_is_reg;
    assign ex_is_reg   = ex_op[3:1] == 3'b010;
    assign reg_req_o   = ex_state == ExReg && !init_i;
    assign reg_write_o = ex_op == OpRegWrite;
    assign reg_addr_o  = ex_addr[14:10];
    assign reg_be_o    = ex_len[0] ? 2'b11 : {ex_addr[0], !ex_addr[0]};
    assign reg_wdata_o = ex_len[0] ? ex_data[15:0] : {2{ex_data[7:0]}};

    // ASSUMPTION: K33. A single register byte also travels on MACD7:0.
    function automatic logic [15:0] narrow(input logic [15:0] d, input logic two, input logic odd);
        narrow = two ? d : {8'hFF, odd ? d[15:8] : d[7:0]};
    endfunction

    assign cmd_reply_taken_o = ex_state == ExCmd && cmd_reply_valid_i && !init_i;

    logic ex_done;
    always_comb begin
        unique case (ex_state)
            ExIdle:  ex_done = ex != ready && ex_op == OpRmwRead && locked;
            ExRun:   ex_done = acc_done_i && last_word;
            ExCmd:   ex_done = !cmd_busy_i || cmd_reply_valid_i;
            default: ex_done = 1'b0;
        endcase
    end

    // Queue data: written by reception, or with what an access has read.
    logic [15:0]  rx_we, ex_we;
    logic [127:0] ex_in;
    always_comb begin
        rx_we = '0;
        ex_we = '0;
        ex_in = {112'b0, narrow(ex_state == ExReg ? reg_rdata_i : cmd_reply_data_i, ex_len[0],
                                ex_addr[0])};
        for (int b = 0; b < 16; b++)
            rx_we[b] = req_beat && !full && beat == 4'(b / 2) + 4'd2;
        if (ex_op == OpRegRead) begin
            ex_we[1:0] = {2{ex_state == ExReg || cmd_reply_taken_o}};
        end else if (ex_state == ExRun && acc_result_i && acc_kind_o == KindRead) begin
            for (int b = 0; b < 16; b++) begin
                // ASSUMPTION: K33. The unused half of the last clock is ones.
                ex_in[8*b +: 8] = 8'hFF;
                ex_we[b]        = last_word && !ex_len[0] && 4'(b) == ex_len + 4'd1;
                for (int j = 0; j < 4; j++) begin
                    if (acc_be_o[j] && pos[j][3:0] == 4'(b)) begin
                        ex_we[b]        = 1'b1;
                        ex_in[8*b +: 8] = staging_i ? rd_data_i[8*j +: 8] : rd_raw_i[8*j +: 8];
                    end
                end
            end
        end
    end
    always_ff @(posedge clk) begin
        for (int b = 0; b < 64; b++) begin
            if (rx_we[b % 16] && wr[1:0] == 2'(b / 16))
                data[8*b +: 8] <= macd_i[8*(b % 2) +: 8];
            else if (ex_we[b % 16] && ex[1:0] == 2'(b / 16))
                data[8*b +: 8] <= ex_in[8*(b % 16) +: 8];
        end
    end

    // ---------------------------------------------------------------- replies
    logic       tx, tx_start, tx_last;
    logic [3:0] tx_beat, tx_data_last;
    logic [3:0] rd_op;
    logic       rd_is_data, rd_is_rmw;
    assign rd_op        = op[rd[1:0]];
    assign rd_is_data   = (rd_op == OpRead || rd_op == OpRmwRead || rd_op == OpRegRead)
                        && !refused[rd[1:0]];
    assign rd_is_rmw    = rd_op == OpRmwRead;
    assign tx_data_last = (rd_op == OpRegRead) ? 4'd0 : {1'b0, len[rd[1:0]][3:1]};
    // An RMW read reply ends with a clock that carries only its control code.
    assign tx_last      = tx_beat == (rd_is_data ? tx_data_last + {3'b0, rd_is_rmw} : 4'd0);
    // ASSUMPTION: K37. A reply waits until the whole access has been carried out.
    assign tx_start     = !tx && rd != wr && done[rd[1:0]] && !dead[rd[1:0]] && may_reply;

    always_comb begin
        macd_o = '1;
        ctl_o  = 3'b111;
        if (tx && rd_is_data) begin
            if (tx_beat <= tx_data_last) begin
                macd_o = data[{rd[1:0], tx_beat[2:0], 4'd0} +: 16];
                // The code before the last clock is 010.
                ctl_o  = {2'b01, !(tx_beat + 4'd1 == tx_data_last + {3'b0, rd_is_rmw}
                                   || tx_data_last == 4'd0)};
            end else begin
                ctl_o  = 3'b101;
            end
        end else if (tx) begin
            ctl_o  = 3'b110;
            macd_o = {14'h3FFF, !refused[rd[1:0]], !(refused[rd[1:0]] || rd_op == OpRmwWrite)};
        end
        chk_o[1] = ^{macd_o[15], macd_o[13], macd_o[11], macd_o[9], macd_o[7], macd_o[5],
                     macd_o[3], macd_o[1], ctl_o[1]};
        chk_o[0] = !(^{macd_o[14], macd_o[12], macd_o[10], macd_o[8], macd_o[6], macd_o[4],
                       macd_o[2], macd_o[0], ctl_o[2], ctl_o[0]});
    end
    assign mbout_o = tx;

    always_ff @(posedge clk) begin
        // Reception
        if (req_beat && beat == 4'd0) begin
            header   <= macd_i;
            bad_beat <= parity_err_o;
        end else if (parity_err_o) begin
            bad_beat <= 1'b1;
        end
        if (beat == 4'd1) low_addr <= macd_i;
        if (req_last && accept) begin
            op[wr[1:0]]      <= header[15:12];
            len[wr[1:0]]     <= header[11:8];
            addr[wr[1:0]]    <= is_memory ? {word_addr, addr_now[1:0]} : {6'b0, addr_now};
            dead[wr[1:0]]    <= 1'b0;
            done[wr[1:0]]    <= 1'b0;
            refused[wr[1:0]] <= 1'b0;
        end
        // A message is used two clocks after its end, when an error report would
        // have arrived (p.7-7).
        settle <= {settle[0], req_last && accept};
        if (timeout_mine) dead[oldest] <= 1'b1;

        // Execution
        if (ex_done) begin
            done[ex[1:0]] <= 1'b1;
            ex_state      <= ExIdle;
        end
        unique case (ex_state)
            ExIdle: begin
                word <= 3'd0;
                if (ex_done) refused[ex[1:0]] <= 1'b1;
                else if (ex != ready) ex_state <= ex_is_reg ? ExReg : ExReq;
            end
            ExReq: if (acc_start_i) ex_state <= ExRun;
            ExRun: begin
                if (acc_done_i && !last_word) begin
                    ex_state <= ExReq;
                    word     <= word + 3'd1;
                end
                // ASSUMPTION: K38. An RMW read whose reply times out leaves no lock:
                // its processor will not send the write that releases it.
                if (ex_done && ex_op == OpRmwRead)
                    locked <= !dead[ex[1:0]] && !(timeout_mine && oldest == ex[1:0]);
                if (ex_done && ex_op == OpRmwWrite) locked <= 1'b0;
            end
            ExReg: ex_state <= ExCmd;
            default: ;
        endcase

        if (timeout_mine && op[oldest] == OpRmwRead && done[oldest] && !refused[oldest])
            locked <= 1'b0;

        // Replies
        tx_beat <= tx ? tx_beat + 4'd1 : 4'd0;
        if (tx_start) tx <= 1'b1;
        if (tx && tx_last) tx <= 1'b0;

        if (init_i) begin
            wr       <= 3'd0;
            ready    <= 3'd0;
            ex       <= 3'd0;
            rd       <= 3'd0;
            settle   <= 2'b00;
            ex_state <= ExIdle;
            tx       <= 1'b0;
            locked   <= 1'b0;
        end else begin
            if (req_last && accept) wr <= wr + 3'd1;
            if (settle[1]) ready <= ready + 3'd1;
            if (ex_done) ex <= ex + 3'd1;
            if ((tx && tx_last) || (rd != ex && done[rd[1:0]] && dead[rd[1:0]] && !tx))
                rd <= rd + 3'd1;
        end
    end

`ifdef FORMAL
    assign f_tx_o        = tx;
    assign f_tx_beat_o   = tx_beat;
    assign f_tx_last_o   = tx_last;
    assign f_running_o   = ex_state != ExIdle;
    assign f_lock_sent_o = tx_start && rd_is_rmw && rd_is_data;
    assign f_unlock_o    = ex_state == ExRun && ex_done && ex_op == OpRmwWrite;
    always_comb begin
        f_live_o      = 3'd0;
        f_lock_wait_o = 1'b0;
        f_queue_ok_o  = (wr - rd) <= 3'd4 && (ex - rd) <= (ready - rd) && (ready - rd) <= (wr - rd)
                     && (wr - ready) == {2'b0, settle[0]} + {2'b0, settle[1]}
                     && ex_state <= ExCmd && (ex_state == ExIdle || ex != ready)
                     && (!tx || (rd != ex && !dead[rd[1:0]] && tx_beat <= 4'd8))
                     && (tx || tx_beat == 4'd0 || f_state_o != 2'd1);
        for (int i = 0; i < 4; i++) begin
            if (3'(i) < (wr - rd)) begin
                if (!dead[2'(rd + 3'(i))] && !(tx && i == 0)) f_live_o = f_live_o + 3'd1;
                if (done[2'(rd + 3'(i))] != (3'(i) < (ex - rd))) f_queue_ok_o = 1'b0;
                if (refused[2'(rd + 3'(i))] && !done[2'(rd + 3'(i))]) f_queue_ok_o = 1'b0;
                if (op[2'(rd + 3'(i))] == OpRmwRead && done[2'(rd + 3'(i))] && !(tx && i == 0)
                    && !refused[2'(rd + 3'(i))] && !dead[2'(rd + 3'(i))]) f_lock_wait_o = 1'b1;
            end
        end
    end
`endif

endmodule
