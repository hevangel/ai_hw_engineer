// Bench model of a video card on the PCI bus: an option ROM at C0000h and the
// display memory at A0000h-BFFFFh. Storage is in the C++ bench. It claims
// memory cycles with medium decode, one data phase each.
`default_nettype none
module tb_vga_card (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        frame_n, irdy_n,
    input  wire logic [31:0] ad,
    input  wire logic [3:0]  cbe_n,
    output logic             devsel_n, trdy_n, stop_n,
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    output logic [19:2]      mem_addr,
    output logic             mem_we,
    output logic [3:0]       mem_be,
    output logic [31:0]      mem_wdata,
    input  wire logic [31:0] mem_rdata
);
    typedef enum logic [1:0] {C_IDLE, C_DATA, C_BUSY} state_t;
    state_t state;
    logic   frame_q, is_write;
    logic   mine;
    // memory read/write commands in A0000h-CFFFFh
    assign mine = frame_q && !frame_n && cbe_n[3:1] == 3'b011
                  && ad[31:20] == 12'h0 && ad[19:15] >= 5'h14
                  && ad[19:15] <= 5'h19;

    assign devsel_n  = state != C_DATA;
    assign trdy_n    = state != C_DATA;
    assign stop_n    = !(state == C_DATA && !frame_n);
    assign ad_o      = mem_rdata;
    assign ad_oe     = state == C_DATA && !is_write;
    assign mem_we    = state == C_DATA && is_write && !irdy_n;
    assign mem_be    = ~cbe_n;
    assign mem_wdata = ad;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= C_IDLE; frame_q <= 1'b1; is_write <= 1'b0; mem_addr <= '0;
        end else begin
            frame_q <= frame_n;
            unique case (state)
                C_IDLE: if (mine) begin
                    mem_addr <= ad[19:2];
                    is_write <= cbe_n[0];
                    state    <= C_DATA;
                end
                C_DATA: if (!irdy_n) state <= C_BUSY;
                C_BUSY: if (frame_n && irdy_n) state <= C_IDLE;
                default: state <= C_IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
