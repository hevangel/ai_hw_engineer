// PCI target of the AMD-645: type 0 configuration cycles selected by IDSEL,
// and I/O cycles claimed by subtractive decode (no one else answered), which is
// the PCI-ISA bridge's role. One data phase per transaction; an I/O dword is
// run as its enabled byte cycles.
`default_nettype none
module amd645_pci_target (
    input  wire logic        clk,
    input  wire logic        rst_n,

    input  wire logic        idsel,         // valid in the address phase
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    input  wire logic        devsel_n_i,    // other targets
    input  wire logic [31:0] ad_i,
    input  wire logic [3:0]  cbe_n_i,
    output logic             devsel_n_o,
    output logic             trdy_n_o,
    output logic             stop_n_o,
    output logic [31:0]      ad_o,
    output logic             ad_oe,

    output logic             cfg_req,
    output logic             cfg_we,
    output logic [2:0]       cfg_func,
    output logic [7:2]       cfg_reg,
    output logic [3:0]       cfg_be,
    output logic [31:0]      cfg_wdata,
    input  wire logic [31:0] cfg_rdata,
    input  wire logic        cfg_present,

    output logic             io_req,
    output logic             io_we,
    output logic [15:0]      io_addr,
    output logic [7:0]       io_wdata,
    input  wire logic        io_ack,
    input  wire logic [7:0]  io_rdata
);
    // verilator lint_off UNUSEDSIGNAL
    logic [31:0] addr;                      // I/O space is 16 bits here
    // verilator lint_on UNUSEDSIGNAL
    typedef enum logic [2:0] {T_IDLE, T_DECODE, T_DATA, T_LANE, T_GAP, T_XFER,
                              T_BUSY} state_t;
    state_t      state;
    logic        frame_q, is_cfg;
    logic [31:0] data;
    logic [3:0]  cmd, be;
    logic [1:0]  lane, wait_cnt;

    assign cfg_func  = addr[10:8];
    assign cfg_reg   = addr[7:2];
    assign cfg_we    = cmd[0];
    assign cfg_be    = ~cbe_n_i;            // written in the data phase
    assign cfg_wdata = ad_i;
    assign cfg_req   = state == T_DATA && is_cfg && !irdy_n_i;

    assign io_req    = state == T_LANE && be[lane];
    assign io_we     = cmd[0];
    assign io_addr   = {addr[15:2], lane};
    assign io_wdata  = data[8*lane +: 8];

    assign devsel_n_o = !(state == T_DATA || state == T_LANE || state == T_GAP
                          || state == T_XFER);
    assign trdy_n_o   = !(state == T_XFER);
    assign stop_n_o   = !(state == T_XFER && !frame_n_i);    // disconnect
    assign ad_o       = data;
    assign ad_oe      = state == T_XFER && !cmd[0];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= T_IDLE; frame_q <= 1'b1; is_cfg <= 1'b0; addr <= 32'h0;
            data <= 32'h0; cmd <= 4'h0; be <= 4'h0; lane <= 2'd0;
            wait_cnt <= 2'd0;
        end else begin
            frame_q <= frame_n_i;
            unique case (state)
                T_IDLE: if (frame_q && !frame_n_i) begin
                    addr     <= ad_i;
                    cmd      <= cbe_n_i;
                    is_cfg   <= cbe_n_i[3:1] == 3'b101 && idsel
                                && ad_i[1:0] == 2'b00;
                    wait_cnt <= 2'd0;
                    state    <= T_DECODE;
                end
                T_DECODE: begin
                    if (is_cfg)
                        state <= cfg_present ? T_DATA : T_BUSY;
                    else if (cmd[3:1] != 3'b001 || !devsel_n_i)
                        state <= T_BUSY;
                    else if (wait_cnt == 2'd2)
                        state <= T_DATA;                     // subtractive
                    else
                        wait_cnt <= wait_cnt + 2'd1;
                end
                T_DATA: if (!irdy_n_i) begin
                    be   <= ~cbe_n_i;
                    lane <= 2'd0;
                    if (cmd[0]) data <= ad_i;
                    if (is_cfg) begin
                        if (!cmd[0]) data <= cfg_rdata;
                        state <= T_XFER;
                    end else begin
                        if (!cmd[0]) data <= 32'hFFFF_FFFF;
                        state <= T_LANE;
                    end
                end
                T_LANE: if (!be[lane] || io_ack) begin
                    if (be[lane] && !cmd[0]) data[8*lane +: 8] <= io_rdata;
                    state <= (lane == 2'd3) ? T_XFER : T_GAP;
                end
                T_GAP: begin
                    lane  <= lane + 2'd1;
                    state <= T_LANE;
                end
                T_XFER: if (!irdy_n_i) state <= T_BUSY;
                T_BUSY: if (frame_n_i && irdy_n_i) state <= T_IDLE;
                default: state <= T_IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
