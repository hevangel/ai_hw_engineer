// PCI target of the northbridge: other initiators' memory cycles that decode
// to DRAM. Medium DEVSEL#, linear bursts one dword at a time, disconnect at
// the end of DRAM or for any other burst order.
`default_nettype none
module amd640_pci_target (
    input  wire logic        clk,
    input  wire logic        rst_n,

    input  wire logic        own_cycle,     // the AMD-640 is the initiator
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    input  wire logic [31:0] ad_i,
    input  wire logic [3:0]  cbe_n_i,
    output logic             devsel_n_o,
    output logic             trdy_n_o,
    output logic             stop_n_o,
    output logic [31:0]      ad_o,
    output logic             ad_oe,

    // address decode of the current data phase
    output logic [31:0]      dec_addr,
    output logic             dec_we,
    input  wire logic        dec_dram,

    // memory, one dword per request
    output logic             req,           // held until ack
    output logic             we,
    output logic [3:0]       be,
    output logic [31:0]      wdata,
    input  wire logic        ack,
    input  wire logic [31:0] rdata
);
    typedef enum logic [2:0] {T_IDLE, T_DECODE, T_WAIT, T_MEM, T_XFER, T_STOP,
                              T_BUSY, T_NEXT} state_t;
    state_t      state;
    logic        frame_q;
    logic [31:2] addr;
    logic [1:0]  order;
    logic [3:0]  cmd;
    logic        is_mem;

    assign is_mem   = cmd == 4'h6 || cmd == 4'h7 || cmd == 4'hC || cmd == 4'hE
                      || cmd == 4'hF;
    assign dec_addr = {addr, 2'b00};
    assign dec_we   = cmd[0];
    assign we       = cmd[0];
    assign req      = state == T_MEM;

    assign devsel_n_o = !(state == T_WAIT || state == T_MEM || state == T_XFER
                          || state == T_STOP || state == T_NEXT);
    assign trdy_n_o   = !(state == T_XFER);
    assign stop_n_o   = !(state == T_STOP);
    assign ad_oe      = state == T_XFER && !we;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= T_IDLE; frame_q <= 1'b1; addr <= 30'h0; order <= 2'b00;
            cmd <= 4'h0; be <= 4'h0; wdata <= 32'h0; ad_o <= 32'h0;
        end else begin
            frame_q <= frame_n_i;
            unique case (state)
                T_IDLE: if (frame_q && !frame_n_i && !own_cycle) begin
                    addr  <= ad_i[31:2];
                    order <= ad_i[1:0];
                    cmd   <= cbe_n_i;
                    state <= T_DECODE;
                end
                T_DECODE: state <= (is_mem && dec_dram) ? T_WAIT : T_BUSY;
                T_WAIT: if (!irdy_n_i) begin
                    be    <= ~cbe_n_i;
                    wdata <= ad_i;
                    state <= T_MEM;
                end
                T_MEM: if (ack) begin
                    ad_o  <= rdata;
                    state <= T_XFER;
                end
                T_XFER: if (!irdy_n_i) begin
                    addr <= addr + 30'd1;
                    if (frame_n_i) state <= T_IDLE;          // last phase
                    else if (order != 2'b00) state <= T_STOP;
                    else state <= T_NEXT;
                end
                T_NEXT: state <= dec_dram ? T_WAIT : T_STOP;
                T_STOP: if (frame_n_i) state <= T_IDLE;
                T_BUSY: if (frame_n_i && irdy_n_i) state <= T_IDLE;
                default: state <= T_IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
