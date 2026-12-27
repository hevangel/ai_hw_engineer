// PCI memory read and write cycles for DMA (data book 5.1): one dword per
// transaction, retried after a target retry. Parity and the line buffer are
// not modelled.
`default_nettype none
module sio_pci_master (
    input  wire logic        clk,
    input  wire logic        rst_n,

    input  wire logic        req,          // held until done
    input  wire logic        we,
    input  wire logic [31:0] addr,
    input  wire logic [3:0]  be,           // active high
    input  wire logic [31:0] wdata,
    output logic             done,
    output logic [31:0]      rdata,        // all ones after an abort
    output logic             set_mabort,
    output logic             set_rtabort,

    output logic             bus_req,      // to the arbiter
    input  wire logic        bus_gnt,
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    input  wire logic        devsel_n_i,
    input  wire logic        trdy_n_i,
    input  wire logic        stop_n_i,
    input  wire logic [31:0] ad_i,

    output logic             active,       // driving FRAME#/IRDY#
    output logic             frame_n_o,
    output logic             irdy_n_o,
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    output logic [3:0]       cbe_n_o
);
    typedef enum logic [2:0] {M_IDLE, M_REQ, M_ADDR, M_DATA, M_BACKOFF,
                              M_DONE} state_t;
    state_t     state;
    logic [2:0] count;
    logic       seen;                      // DEVSEL# was asserted

    assign bus_req   = state == M_REQ;
    assign active    = state == M_ADDR || state == M_DATA;
    assign frame_n_o = state != M_ADDR;
    assign irdy_n_o  = state != M_DATA;
    assign ad_o      = state == M_ADDR ? addr : wdata;
    assign ad_oe     = state == M_ADDR || state == M_DATA && we;
    assign cbe_n_o   = state == M_ADDR ? {3'b011, we} : ~be;   // 6h, 7h
    assign done      = state == M_DONE;

    logic mabort, rtabort, retry, seen_now;
    assign seen_now = seen || !devsel_n_i;
    assign mabort  = state == M_DATA && !seen_now && count == 3'd4;
    assign rtabort = state == M_DATA && !stop_n_i && devsel_n_i && seen;
    assign retry   = state == M_DATA && !stop_n_i && !devsel_n_i && trdy_n_i;
    assign set_mabort  = mabort;
    assign set_rtabort = rtabort;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= M_IDLE; count <= 3'd0; seen <= 1'b0; rdata <= 32'h0;
        end else unique case (state)
            M_IDLE: if (req) state <= M_REQ;
            M_REQ: if (bus_gnt && frame_n_i && irdy_n_i) state <= M_ADDR;
            M_ADDR: begin
                count <= 3'd0; seen <= 1'b0;
                state <= M_DATA;
            end
            M_DATA: begin
                seen <= seen_now;
                if (count != 3'd4) count <= count + 3'd1;
                if (!trdy_n_i && !devsel_n_i) begin
                    rdata <= ad_i;
                    state <= M_DONE;
                end else if (mabort || rtabort) begin
                    rdata <= 32'hFFFF_FFFF;
                    state <= M_DONE;
                end else if (retry) begin
                    count <= 3'd0;
                    state <= M_BACKOFF;
                end
            end
            M_BACKOFF: begin
                count <= count + 3'd1;
                if (count == 3'd3) state <= M_REQ;
            end
            M_DONE: state <= M_IDLE;
            default: state <= M_IDLE;
        endcase
    end
endmodule
`default_nettype wire
