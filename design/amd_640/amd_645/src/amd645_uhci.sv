// UHCI schedule engine: frame list, queue head and transfer descriptor walk
// (Intel Universal Host Controller Interface design guide 1.1; data sheet
// 21095B section 7.5.3). The serial USB wire is not modelled. A transaction is
// offered on the device port with usb_req; OUT and SETUP bytes go out on the
// tx handshake, IN bytes come in on the rx handshake, and the device ends the
// transaction with usb_resp_valid.
// ASSUMPTION B12: bit times are not budgeted; a frame ends when the schedule
// terminates or the next start of frame arrives. Master aborts are retried by
// the PCI initiator, so host system error is never raised.
`default_nettype none
// Address bits below a structure's alignment are unused.
// verilator lint_off UNUSEDSIGNAL
module amd645_uhci (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        hc_reset,

    input  wire logic        run,
    input  wire logic        sof,           // start of the next frame
    input  wire logic [10:0] frame,
    input  wire logic [31:12] base,
    input  wire logic [1:0]  ports,         // enabled ports

    output logic             set_ioc,       // pulses: status and interrupt
    output logic             set_short,
    output logic             set_error,
    output logic             set_process,
    output logic             idle,

    output logic             mem_req,
    output logic             mem_we,
    output logic [31:0]      mem_addr,
    output logic [3:0]       mem_be,
    output logic [31:0]      mem_wdata,
    input  wire logic        mem_ack,
    input  wire logic [31:0] mem_rdata,

    output logic             usb_req,
    output logic [7:0]       usb_pid,
    output logic [6:0]       usb_dev,
    output logic [3:0]       usb_endp,
    output logic             usb_toggle,
    output logic [10:0]      usb_len,       // bytes: OUT size or IN maximum
    output logic             usb_tx_valid,
    output logic [7:0]       usb_tx_data,
    input  wire logic        usb_tx_ready,
    input  wire logic        usb_rx_valid,
    input  wire logic [7:0]  usb_rx_data,
    output logic             usb_rx_ready,
    input  wire logic        usb_resp_valid,
    input  wire logic [1:0]  usb_resp       // 0 ACK, 1 NAK, 2 STALL, 3 none
);
    localparam logic [7:0] PID_IN = 8'h69, PID_OUT = 8'hE1, PID_SETUP = 8'h2D;
    localparam logic [1:0] ACK = 2'd0, NAK = 2'd1, STALL = 2'd2, NONE = 2'd3;

    typedef enum logic [3:0] {
        IDLE, FL, LINK, QH0, QH1, TD0, TD1, TD2, TD3,
        CHECK, FETCH, SEND, RESP, FLUSH, WSTS, WQE
    } state_t;
    state_t state;

    // link pointers: [31:4] address, bit 2 depth first, bit 1 QH, bit 0 end
    logic [31:0] link, qh_addr, qh_head, td_addr, td_link, ctl, token, buffer;
    logic        in_q, run_q, pending, advance, flush_last;
    logic [31:0] word;
    logic [3:0]  lanes;
    logic [10:0] count;
    logic        babble;
    logic [1:0]  resp;

    logic [10:0] maxlen;
    logic        is_in;
    logic [31:0] ptr;
    assign maxlen = token[31:21] + 11'd1;          // 7FFh = 0 bytes
    assign is_in  = token[7:0] == PID_IN;
    assign ptr    = buffer + {21'h0, count};

    assign usb_pid    = token[7:0];
    assign usb_dev    = token[14:8];
    assign usb_endp   = token[18:15];
    assign usb_toggle = token[19];
    assign usb_len    = maxlen;
    assign usb_req    = (state == FETCH || state == SEND || state == RESP
                         || state == FLUSH && !flush_last);
    assign usb_tx_valid = state == SEND;
    assign usb_tx_data  = word[8*ptr[1:0] +: 8];
    assign usb_rx_ready = state == RESP && is_in;
    assign idle = state == IDLE;

    assign mem_req = state == FL || state == QH0 || state == QH1
                     || state == TD0 || state == TD1 || state == TD2
                     || state == TD3 || state == FETCH || state == FLUSH
                     || state == WSTS || state == WQE;
    assign mem_we  = state == FLUSH || state == WSTS || state == WQE;
    logic [31:0] last_ptr;               // address of the last byte received
    assign last_ptr = ptr - 32'd1;
    assign mem_be  = state == FLUSH ? lanes : 4'hF;
    assign mem_wdata = state == WSTS ? next_ctl : state == WQE ? td_link : word;
    always_comb begin
        unique case (state)
            FL:      mem_addr = {base, frame[9:0], 2'b00};
            QH0:     mem_addr = {link[31:4], 4'h0};
            QH1:     mem_addr = {qh_addr[31:4], 4'h4};
            TD0:     mem_addr = {td_addr[31:4], 4'h0};
            TD1:     mem_addr = {td_addr[31:4], 4'h4};
            TD2:     mem_addr = {td_addr[31:4], 4'h8};
            TD3:     mem_addr = {td_addr[31:4], 4'hC};
            WSTS:    mem_addr = {td_addr[31:4], 4'h4};
            WQE:     mem_addr = {qh_addr[31:4], 4'h4};
            FLUSH:   mem_addr = {last_ptr[31:2], 2'b00};
            default: mem_addr = {ptr[31:2], 2'b00};
        endcase
    end

    // Result of the finished transaction: the new TD control dword.
    logic [10:0] actlen;
    logic        done_ok, short_pkt, stall_now;
    logic [31:0] next_ctl;
    assign actlen    = count - 11'd1;
    assign done_ok   = resp == ACK && !babble;
    assign short_pkt = done_ok && is_in && count < maxlen;
    assign stall_now = babble || resp == STALL
                       || resp == NONE && ctl[28:27] == 2'd1;
    always_comb begin
        next_ctl = ctl;
        next_ctl[22:17] = 6'h0;
        if (done_ok) begin
            next_ctl[23]   = 1'b0;
            next_ctl[10:0] = actlen;
        end else if (babble) begin
            next_ctl[23] = 1'b0; next_ctl[22] = 1'b1; next_ctl[20] = 1'b1;
        end else if (resp == STALL) begin
            next_ctl[23] = 1'b0; next_ctl[22] = 1'b1;
        end else if (resp == NAK) begin
            next_ctl[19] = 1'b1;
        end else begin                              // no handshake
            next_ctl[18] = 1'b1;
            if (ctl[28:27] != 2'd0) next_ctl[28:27] = ctl[28:27] - 2'd1;
            if (stall_now) begin next_ctl[23] = 1'b0; next_ctl[22] = 1'b1; end
        end
    end

    // Where the schedule goes after a TD that was not (or could not be) run.
    logic [31:0] skip_link;
    assign skip_link = in_q ? qh_head : td_link;

    always_ff @(posedge clk) begin
        set_ioc <= 1'b0; set_short <= 1'b0; set_error <= 1'b0;
        set_process <= 1'b0;
        if (!rst_n || hc_reset) begin
            state <= IDLE; run_q <= 1'b0; pending <= 1'b0; in_q <= 1'b0;
            link <= 32'h1; qh_addr <= 32'h0; qh_head <= 32'h1;
            td_addr <= 32'h0; td_link <= 32'h1; ctl <= 32'h0; token <= 32'h0;
            buffer <= 32'h0; word <= 32'h0; lanes <= 4'h0; count <= 11'h0;
            babble <= 1'b0; resp <= ACK; advance <= 1'b0; flush_last <= 1'b0;
        end else begin
            run_q <= run;
            if (sof || run && !run_q) pending <= 1'b1;
            unique case (state)
                IDLE: if (run && pending && !sof) begin
                    pending <= 1'b0;
                    state <= FL;
                end
                FL: if (mem_ack) begin
                    link <= mem_rdata; in_q <= 1'b0; state <= LINK;
                end
                LINK: if (link[0] || !run || pending) state <= IDLE;
                      else if (link[1]) state <= QH0;
                      else begin td_addr <= link; state <= TD0; end
                QH0: if (mem_ack) begin
                    qh_addr <= link; qh_head <= mem_rdata; state <= QH1;
                end
                QH1: if (mem_ack) begin
                    if (mem_rdata[0]) begin                  // empty queue
                        link <= qh_head; in_q <= 1'b0; state <= LINK;
                    end else if (mem_rdata[1]) begin         // nested queue
                        link <= mem_rdata; in_q <= 1'b0; state <= LINK;
                    end else begin
                        td_addr <= mem_rdata; in_q <= 1'b1; state <= TD0;
                    end
                end
                TD0: if (mem_ack) begin td_link <= mem_rdata; state <= TD1; end
                TD1: if (mem_ack) begin ctl <= mem_rdata; state <= TD2; end
                TD2: if (mem_ack) begin token <= mem_rdata; state <= TD3; end
                TD3: if (mem_ack) begin buffer <= mem_rdata; state <= CHECK; end
                CHECK: begin
                    count <= 11'h0; lanes <= 4'h0; babble <= 1'b0;
                    advance <= 1'b0;
                    if (!ctl[23]) begin
                        link <= skip_link; in_q <= 1'b0; state <= LINK;
                    end else if (token[7:0] != PID_IN && token[7:0] != PID_OUT
                                 && token[7:0] != PID_SETUP) begin
                        set_process <= 1'b1; state <= IDLE;
                    end else if (ports == 2'b00) begin
                        resp <= NONE; state <= WSTS;
                    end else if (is_in || maxlen == 11'd0) state <= RESP;
                    else state <= FETCH;
                end
                FETCH: if (mem_ack) begin word <= mem_rdata; state <= SEND; end
                SEND: if (usb_tx_ready) begin
                    count <= count + 11'd1;
                    if (count + 11'd1 == maxlen) state <= RESP;
                    else if (ptr[1:0] == 2'b11) state <= FETCH;
                end
                RESP: if (usb_rx_valid && usb_rx_ready) begin
                    if (count == maxlen) babble <= 1'b1;
                    else begin
                        word[8*ptr[1:0] +: 8] <= usb_rx_data;
                        lanes[ptr[1:0]] <= 1'b1;
                        count <= count + 11'd1;
                        if (ptr[1:0] == 2'b11) begin
                            flush_last <= 1'b0; state <= FLUSH;
                        end
                    end
                end else if (usb_resp_valid) begin
                    resp <= usb_resp;
                    flush_last <= 1'b1;
                    state <= lanes != 4'h0 ? FLUSH : WSTS;
                end
                FLUSH: if (mem_ack) begin
                    lanes <= 4'h0;
                    state <= flush_last ? WSTS : RESP;
                end
                WSTS: if (mem_ack) begin
                    set_ioc   <= ctl[24] && !next_ctl[23];
                    set_short <= short_pkt && ctl[29];
                    set_error <= stall_now;
                    if (done_ok && in_q && !(short_pkt && ctl[29])) begin
                        advance <= 1'b1; state <= WQE;
                    end else begin
                        link <= skip_link; in_q <= 1'b0; state <= LINK;
                    end
                end
                WQE: if (mem_ack) begin
                    if (advance && td_link[2] && !td_link[1] && !td_link[0]) begin
                        // depth first: the next TD of the same queue
                        if (!pending && run) begin
                            td_addr <= td_link; state <= TD0;
                        end else state <= IDLE;
                    end else begin
                        link <= qh_head; in_q <= 1'b0; state <= LINK;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end

`ifdef FORMAL
    logic f_past = 1'b0;
    always_ff @(posedge clk) begin
        f_past <= rst_n;
        if (rst_n && f_past) begin
            assert (state <= WQE);
            if (state == FETCH || state == SEND) assert (count < maxlen && !is_in);
            if (state == RESP || state == FLUSH) begin
                assert (count <= maxlen);
                if (lanes != 4'h0) assert (count != 11'h0);
            end
            if (usb_req && $past(usb_req)) assert ($stable(token));
            assert (!(usb_tx_valid && usb_rx_ready));
            if (usb_tx_valid || usb_rx_ready) assert (usb_req);
            if (mem_we) assert (state == FLUSH || state == WSTS || state == WQE);
            if (state == FLUSH) assert (lanes != 4'h0);
            if (state == WQE) assert (in_q);
        end
    end
`endif
endmodule
// verilator lint_on UNUSEDSIGNAL
`default_nettype wire
