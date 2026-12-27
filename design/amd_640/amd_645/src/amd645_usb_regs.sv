// USB host controller register file (UHCI layout, data sheet 21095B section
// 7.5.3) with the 1 ms frame counter and port status bits. amd645_uhci walks
// the schedule and reports back through the set_* pulses.
`default_nettype none
module amd645_usb_regs (
    input  wire logic       clk,
    input  wire logic       rst_n,
    input  wire logic       usb_tick,      // 12 MHz enable
    input  wire logic       wr,
    input  wire logic [4:0] addr,
    input  wire logic [7:0] wdata,
    output logic [7:0]      rdata,
    input  wire logic [1:0] connected,     // device present on port 1, 2
    output logic            sof,           // one cycle at each frame boundary

    output logic            run,
    output logic            hc_reset,
    output logic [10:0]     frame,
    output logic [31:12]    base,
    output logic [1:0]      ports,         // connected, enabled, not in reset
    input  wire logic       set_ioc,
    input  wire logic       set_short,
    input  wire logic       set_error,
    input  wire logic       set_process,
    input  wire logic       engine_idle,
    output logic            irq
);
    logic [7:0]  cmd, intr_en, sof_mod;
    logic [4:0]  sts;
    logic        ioc_seen, short_seen;
    logic [13:0] bit_cnt;
    logic [1:0]  conn_q, csc, pe, pec;
    logic [1:0]  reset_bit;

    assign run      = cmd[0];
    assign hc_reset = wr && addr == 5'h00 && wdata[1];
    assign ports    = pe & connected & ~reset_bit;
    assign irq      = ioc_seen && intr_en[2] || short_seen && intr_en[3]
                      || sts[1] && intr_en[0] || sts[4];
    // The default SOF modify value 40h gives a 12,000 bit-time frame.
    assign sof = usb_tick && run && bit_cnt == 14'd11936 + {6'h0, sof_mod[6:0], 1'b0} / 14'd2 - 14'd1;

    always_ff @(posedge clk) begin
        if (!rst_n || hc_reset) begin
            cmd <= 8'h0; intr_en <= 8'h0; sts <= 5'h0; frame <= 11'h0;
            base <= 20'h0; ioc_seen <= 1'b0; short_seen <= 1'b0; sof_mod <= 8'h40; bit_cnt <= 14'd0;
            conn_q <= 2'b0; csc <= 2'b0; pe <= 2'b0; pec <= 2'b0; reset_bit <= 2'b0;
        end else begin
            conn_q <= connected;
            if (usb_tick && run) bit_cnt <= sof ? 14'd0 : bit_cnt + 14'd1;
            if (sof) frame <= frame + 11'd1;
            if (wr) unique case (addr)
                5'h00: cmd <= wdata;
                5'h02: sts <= sts & ~wdata[4:0];
                5'h04: intr_en <= wdata & 8'h0F;
                5'h06: if (!run) frame[7:0] <= wdata;
                5'h07: if (!run) frame[10:8] <= wdata[2:0];
                5'h09: base[15:12] <= wdata[7:4];
                5'h0A: base[23:16] <= wdata;
                5'h0B: base[31:24] <= wdata;
                5'h0C: sof_mod <= wdata & 8'h7F;
                default: ;
            endcase
            if (wr && addr == 5'h02 && wdata[0]) begin
                ioc_seen <= 1'b0; short_seen <= 1'b0;
            end
            // hardware sets win over a write-one-to-clear in the same cycle
            if (set_ioc)   begin ioc_seen <= 1'b1;   sts[0] <= 1'b1; end
            if (set_short) begin short_seen <= 1'b1; sts[0] <= 1'b1; end
            if (set_error) sts[1] <= 1'b1;
            if (set_process) begin sts[4] <= 1'b1; cmd[0] <= 1'b0; end
            for (int p = 0; p < 2; p++) begin
                if (wr && addr == 5'(16 + 2*p)) begin
                    if (wdata[1]) csc[p] <= 1'b0;
                    if (wdata[3]) pec[p] <= 1'b0;
                    pe[p] <= wdata[2] && connected[p];
                end
                if (wr && addr == 5'(17 + 2*p)) reset_bit[p] <= wdata[1];
                if (connected[p] != conn_q[p]) begin
                    csc[p] <= 1'b1;
                    if (!connected[p] && pe[p]) begin pe[p] <= 1'b0; pec[p] <= 1'b1; end
                end
            end
        end
    end

    logic [15:0] half;
    always_comb begin
        unique case (addr[4:1])
            4'h0: half = {8'h0, cmd & 8'hFD};
            4'h1: half = {10'h0, !run && engine_idle, sts};
            4'h2: half = {8'h0, intr_en};
            4'h3: half = {5'h0, frame};
            4'h4: half = {base[15:12], 12'h0};
            4'h5: half = base[31:16];
            4'h6: half = {8'h0, sof_mod};
            4'h8: half = {6'h0, reset_bit[0], 1'b0, 1'b1, 3'h0, pec[0], pe[0], csc[0], connected[0]};
            4'h9: half = {6'h0, reset_bit[1], 1'b0, 1'b1, 3'h0, pec[1], pe[1], csc[1], connected[1]};
            default: half = 16'h0;
        endcase
        rdata = addr[0] ? half[15:8] : half[7:0];
    end
endmodule
`default_nettype wire
