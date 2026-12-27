// PCI 2.1 initiator used for processor-to-PCI cycles: one 32-bit data phase
// per request, medium-to-subtractive DEVSEL# timeout, target retry, master
// abort and target abort. Retry handling follows register 72h bits 6-4.
`default_nettype none
module amd640_pci_initiator (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic [1:0]  retry_sel,      // 72h bits 5-4
    input  wire logic        retry_abort,    // 72h bit 6

    // give the processor cycle back if it has not reached the bus
    input  wire logic        cancel,
    input  wire logic        req,
    input  wire logic [3:0]  cmd,
    input  wire logic [31:0] addr,
    input  wire logic [3:0]  be,
    input  wire logic [31:0] wdata,
    output logic             done,           // one cycle
    output logic             backoff,        // with done: retry later (BOFF#)
    output logic [31:0]      rdata,
    output logic             set_mabort,
    output logic             set_tabort,
    output logic             set_retry,

    output logic             pci_req_n,
    input  wire logic        pci_gnt_n,
    output logic             frame_n_o,
    output logic             irdy_n_o,
    output logic             drive,          // FRAME#/IRDY#/C-BE# driven
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    output logic [3:0]       cbe_n_o,
    output logic             par_o,
    output logic             par_oe,
    input  wire logic [31:0] ad_i,
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    input  wire logic        devsel_n_i,
    input  wire logic        trdy_n_i,
    input  wire logic        stop_n_i
);
    typedef enum logic [2:0] {IDLE, ARB, ADDR, DATA, TURN, DONE} state_t;
    state_t     state;
    logic [2:0] devsel_cnt;
    logic       seen_devsel;
    logic [6:0] tries;
    logic       is_read, again;
    logic [6:0] limit;

    assign is_read = !cmd[0];
    always_comb unique case (retry_sel)
        2'b00: limit = 7'd2;   2'b01: limit = 7'd16;
        2'b10: limit = 7'd4;   default: limit = 7'd64;
    endcase

    assign pci_req_n = !(state == ARB);
    assign drive     = state == ADDR || state == DATA;
    assign frame_n_o = !(state == ADDR);          // single data phase
    assign irdy_n_o  = !(state == DATA);
    assign cbe_n_o   = (state == ADDR) ? cmd : ~be;
    assign ad_o      = (state == ADDR) ? addr : wdata;
    assign ad_oe     = state == ADDR || (state == DATA && !is_read);
    assign done      = state == DONE;

    // PAR covers AD and C/BE# one clock later (PCI 2.1 section 3.7.1).
    always_ff @(posedge clk) begin
        if (!rst_n) begin par_o <= 1'b0; par_oe <= 1'b0; end
        else begin
            par_o  <= ^{ad_o, cbe_n_o};
            par_oe <= ad_oe;
        end
    end

    always_ff @(posedge clk) begin
        set_mabort <= 1'b0;
        set_tabort <= 1'b0;
        set_retry  <= 1'b0;
        if (!rst_n) begin
            state <= IDLE; rdata <= 32'h0; backoff <= 1'b0;
            devsel_cnt <= 3'd0; seen_devsel <= 1'b0; tries <= 7'd0; again <= 1'b0;
        end else unique case (state)
            IDLE: if (req) begin
                state <= ARB; tries <= 7'd0; backoff <= 1'b0;
            end
            ARB: if (cancel) begin
                backoff <= 1'b1; state <= DONE;
            end else if (!pci_gnt_n && frame_n_i && irdy_n_i) state <= ADDR;
            ADDR: begin
                state <= DATA; devsel_cnt <= 3'd0; seen_devsel <= 1'b0;
                again <= 1'b0;
            end
            DATA: begin
                if (!devsel_n_i) seen_devsel <= 1'b1;
                if (!trdy_n_i && !devsel_n_i) begin          // data transfer
                    if (is_read) rdata <= ad_i;
                    state <= TURN;
                end else if (!stop_n_i && devsel_n_i && seen_devsel) begin
                    set_tabort <= 1'b1;
                    rdata <= 32'hFFFF_FFFF;
                    state <= TURN;
                end else if (!stop_n_i && !devsel_n_i) begin // retry
                    again <= 1'b1;
                    state <= TURN;
                end else if (!seen_devsel && devsel_n_i) begin
                    // Fast, medium, slow, subtractive: 4 clocks, then abort.
                    devsel_cnt <= devsel_cnt + 3'd1;
                    if (devsel_cnt == 3'd4) begin
                        set_mabort <= 1'b1;
                        rdata <= 32'hFFFF_FFFF;
                        state <= TURN;
                    end
                end
            end
            TURN: if (again) begin
                again <= 1'b0;
                tries <= tries + 7'd1;
                if (tries + 7'd1 < limit) state <= ARB;
                else if (!retry_sel[0]) begin                // back off the CPU
                    backoff <= 1'b1;
                    state <= DONE;
                end else begin                               // record status
                    set_retry <= 1'b1;
                    if (retry_abort) begin
                        rdata <= 32'hFFFF_FFFF;
                        state <= DONE;
                    end else begin
                        tries <= 7'd0;                       // retry forever
                        state <= ARB;
                    end
                end
            end else state <= DONE;
            DONE: state <= IDLE;
            default: state <= IDLE;
        endcase
    end
endmodule
`default_nettype wire
