// AMD-645 power management I/O space (data sheet 21095B section 7.6.3):
// PM1 status/enable/control, the 3.579545 MHz ACPI timer, processor control,
// general-purpose events and global SMI status. Byte-wide port; `addr` is
// the offset from the function 3 base address.
`default_nettype none
module amd645_pm (
    input  wire logic       clk,
    input  wire logic       rst_n,
    input  wire logic       pm_tick,        // 3.579545 MHz enable
    input  wire logic       timer_32bit,    // 41h bit 3
    input  wire logic       wr,
    input  wire logic [7:0] addr,
    input  wire logic [7:0] wdata,
    output logic [7:0]      rdata,

    input  wire logic       pwrbtn_n,
    input  wire logic       rtc_irq_n,
    input  wire logic       bus_master,     // any bus master request
    input  wire logic [9:0] gp_event,       // EXTSMI0-7, RI#, USB resume (pulses)

    output logic            sci,
    output logic            smi,
    output logic            sleep_req,      // one cycle: SLP_EN written
    output logic [2:0]      sleep_type
);
    logic [15:0] sts, en, ctl;
    logic [31:0] tmr;
    logic [15:0] gp_sts, gp_sci_en, gp_smi_en, psc;
    logic [15:0] gbl_sts, gbl_en, gbl_ctl;
    logic [7:0]  smi_cmd;
    logic [4:0]  proc_ctl;
    logic        btn_q, carry_q;

    logic tmr_bit;
    assign tmr_bit = timer_32bit ? tmr[31] : tmr[23];

    function automatic logic [15:0] w1c(input logic [15:0] v, input logic [7:0] lo);
        w1c = v;
        if (wr && addr == lo)        w1c[7:0]  = v[7:0]  & ~wdata;
        if (wr && addr == lo + 8'd1) w1c[15:8] = v[15:8] & ~wdata;
    endfunction
    function automatic logic [15:0] rw(input logic [15:0] v, input logic [7:0] lo,
                                       input logic [15:0] mask);
        rw = v;
        if (wr && addr == lo)        rw[7:0]  = wdata & mask[7:0];
        if (wr && addr == lo + 8'd1) rw[15:8] = wdata & mask[15:8];
    endfunction

    logic sw_smi, gbl_rls, slp_en_wr;
    assign sw_smi    = wr && addr == 8'h2F;
    assign gbl_rls   = wr && addr == 8'h04 && wdata[2];
    assign slp_en_wr = wr && addr == 8'h05 && wdata[5];

    always_ff @(posedge clk) begin
        sleep_req <= 1'b0;
        if (!rst_n) begin
            sts <= 16'h0; en <= 16'h0; ctl <= 16'h0; tmr <= 32'h0;
            gp_sts <= 16'h0; gp_sci_en <= 16'h0; gp_smi_en <= 16'h0; psc <= 16'h0;
            gbl_sts <= 16'h0; gbl_en <= 16'h0; gbl_ctl <= 16'h0;
            smi_cmd <= 8'h0; proc_ctl <= 5'h0; btn_q <= 1'b1; carry_q <= 1'b0;
        end else begin
            if (pm_tick) tmr <= tmr + 32'd1;
            btn_q   <= pwrbtn_n;
            carry_q <= tmr_bit;

            // Hardware sets win over a simultaneous write-one-to-clear.
            sts <= w1c(sts, 8'h00) | {
                1'b0, 3'b0, 1'b0, !rtc_irq_n, 1'b0, btn_q && !pwrbtn_n,
                2'b0, 1'b0, bus_master, 3'b0, carry_q != tmr_bit};
            en  <= rw(en, 8'h02, 16'h0521);
            ctl <= rw(ctl, 8'h04, 16'h1C03);
            gp_sts    <= w1c(gp_sts, 8'h20) | {6'h0, gp_event};
            gp_sci_en <= rw(gp_sci_en, 8'h22, 16'h03FF);
            gp_smi_en <= rw(gp_smi_en, 8'h24, 16'h03FF);
            psc       <= rw(psc, 8'h26, 16'h0301);
            gbl_sts   <= w1c(gbl_sts, 8'h28)
                         | {9'h0, sw_smi, gbl_rls, 5'h0};
            gbl_en    <= rw(gbl_en, 8'h2A, 16'h007F);
            gbl_ctl   <= rw(gbl_ctl, 8'h2C, 16'h0113);
            if (sw_smi) smi_cmd <= wdata;
            if (wr && addr == 8'h10) proc_ctl <= wdata[4:0] & 5'h1E;
            if (slp_en_wr) begin sleep_req <= 1'b1; end
        end
    end
    assign sleep_type = ctl[12:10];

    // SCI_EN steers PM1 and GP events to SCI, otherwise to SMI.
    logic pm1_ev;
    assign pm1_ev = |(sts & en & 16'h0521);
    assign sci = ctl[0] && (pm1_ev || |(gp_sts & gp_sci_en));
    assign smi = gbl_ctl[0] && ((!ctl[0] && pm1_ev) || |(gp_sts & gp_smi_en)
                                || |(gbl_sts & gbl_en));

    logic [31:0] tmr_view;
    assign tmr_view = timer_32bit ? tmr : {8'h0, tmr[23:0]};

    logic [31:0] dw;
    always_comb begin
        unique case (addr[7:2])
            6'h00: dw = {en, sts};
            6'h01: dw = {16'h0, ctl};
            6'h02: dw = tmr_view;
            6'h04: dw = {27'h0, proc_ctl};
            6'h08: dw = {gp_sci_en, gp_sts};
            6'h09: dw = {psc, gp_smi_en};
            6'h0A: dw = {gbl_en, gbl_sts};
            6'h0B: dw = {smi_cmd, 8'h0, gbl_ctl};
            default: dw = 32'h0;
        endcase
        rdata = dw[8*addr[1:0] +: 8];
    end

`ifdef FORMAL
    // SCI only once software set SCI_EN, SMI only once it enabled SMIs.
    logic f_sci_en = 1'b0, f_smi_en = 1'b0;
    always @(posedge clk) begin
        if (!rst_n) begin f_sci_en <= 1'b0; f_smi_en <= 1'b0; end
        else begin
            if (wr && addr == 8'h04) f_sci_en <= wdata[0];
            if (wr && addr == 8'h2C) f_smi_en <= wdata[0];
            assert (ctl[0] == f_sci_en && gbl_ctl[0] == f_smi_en);
            if (sci) assert (f_sci_en);
            if (smi) assert (f_smi_en);
        end
    end
`endif
endmodule
`default_nettype wire
