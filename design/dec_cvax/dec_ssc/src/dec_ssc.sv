module dec_ssc #(
    parameter int NVRAM_WORDS = 256
) (
    input  logic        clk,
    input  logic        rst_n,

    // CVAX CDAL / physical register bus (30-bit physical address)
    input  logic        bus_req,
    input  logic        bus_wr,
    input  logic [29:0] bus_addr,
    input  logic [3:0]  bus_be,
    input  logic [31:0] bus_wdata,
    output logic        bus_hit,
    output logic        bus_ack,
    output logic [31:0] bus_rdata,

    // Timer tick and external bus timeout event
    input  logic        timer_tick,
    input  logic        bto_in,

    // Address-match monitor input (30-bit physical address)
    input  logic        mon_valid,
    input  logic [29:0] mon_addr,

    // Console IPR sideband (TODR, RXCS, RXDB, TXCS, TXDB)
    input  logic        cons_rd,
    input  logic        cons_wr,
    input  logic [2:0]  cons_sel,
    input  logic [31:0] cons_wdata,
    output logic [31:0] cons_rdata,

    // Synchronous console UART byte-stream handshake
    input  logic        rx_in_valid,
    input  logic [7:0]  rx_in_data,
    output logic        rx_in_ready,
    output logic        tx_out_valid,
    output logic [7:0]  tx_out_data,
    input  logic        tx_out_ready,

    // Status, match, and interrupt outputs
    output logic [3:0]  led_out,
    output logic        bto_err,
    output logic        ad0_match,
    output logic        ad1_match,
    output logic        irq_t0,
    output logic [9:0]  t0_vec,
    output logic        irq_t1,
    output logic [9:0]  t1_vec,
    output logic        cons_rx_irq,
    output logic        cons_tx_irq
);
    import dec_ssc_pkg::*;

    // Registers
    logic [31:0] sscbr_q;
    logic [31:0] ssccr_q;
    logic [31:0] bto_q;
    logic [3:0]  led_q;

    logic        tcr0_run_q, tcr0_stp_q, tcr0_ie_q, tcr0_int_q, tcr0_err_q;
    logic [31:0] tir0_q, tnir0_q;
    logic [9:0]  tivr0_q;

    logic        tcr1_run_q, tcr1_stp_q, tcr1_ie_q, tcr1_int_q, tcr1_err_q;
    logic [31:0] tir1_q, tnir1_q;
    logic [9:0]  tivr1_q;

    logic [31:0] ad0mat_q, ad0msk_q;
    logic [31:0] ad1mat_q, ad1msk_q;

    // NVRAM array
    logic [31:0] nvram_q [0:NVRAM_WORDS-1];

    // Console UART and TODR registers
    logic [31:0] todr_q;
    logic        rx_valid_q;
    logic [7:0]  rx_data_q;
    logic        rx_ie_q;
    logic        tx_ie_q;

    logic [10:0] bus_off;
    logic [31:0] be_mask;
    logic [31:0] tcr0_val, tcr1_val;
    logic        nvram_sel;
    logic [7:0]  nvram_idx;

    logic [31:0] mon_addr_aligned;
    logic        tx_rdy;

    // Byte-enable bitmask helper
    always_comb begin
        be_mask = {
            {8{bus_be[3]}},
            {8{bus_be[2]}},
            {8{bus_be[1]}},
            {8{bus_be[0]}}
        };
    end

    // 1 KB-aligned two-half decode: +0x000..+0x3FF registers, +0x400..+0x7FF NVRAM
    logic reg_half;
    logic nvr_half;
    assign reg_half  = (bus_addr[29:10] == sscbr_q[29:10]);
    assign nvr_half  = (sscbr_q[29:10] != 20'hFFFFF) && (bus_addr[29:10] == (sscbr_q[29:10] + 20'd1));
    assign bus_hit   = bus_req && (reg_half || nvr_half);
    assign bus_off   = {nvr_half, bus_addr[9:2], 2'b00};
    assign bus_ack   = bus_hit;
    assign nvram_idx = bus_addr[9:2];
    assign nvram_sel = nvr_half && (int'(nvram_idx) < NVRAM_WORDS);

    // Pack TCR0/TCR1 read views (XFR and SGL always read as 0)
    always_comb begin
        tcr0_val = 32'd0;
        tcr0_val[SSC_TCR_RUN_BIT] = tcr0_run_q;
        tcr0_val[SSC_TCR_STP_BIT] = tcr0_stp_q;
        tcr0_val[SSC_TCR_IE_BIT]  = tcr0_ie_q;
        tcr0_val[SSC_TCR_INT_BIT] = tcr0_int_q;
        tcr0_val[SSC_TCR_ERR_BIT] = tcr0_err_q;

        tcr1_val = 32'd0;
        tcr1_val[SSC_TCR_RUN_BIT] = tcr1_run_q;
        tcr1_val[SSC_TCR_STP_BIT] = tcr1_stp_q;
        tcr1_val[SSC_TCR_IE_BIT]  = tcr1_ie_q;
        tcr1_val[SSC_TCR_INT_BIT] = tcr1_int_q;
        tcr1_val[SSC_TCR_ERR_BIT] = tcr1_err_q;
    end

    // Combinational bus read mux
    always_comb begin
        bus_rdata = 32'd0;
        if (bus_hit) begin
            if (nvram_sel) begin
                bus_rdata = nvram_q[nvram_idx];
            end else begin
                case (bus_off)
                    SSC_OFF_SSCBR:  bus_rdata = sscbr_q;
                    SSC_OFF_SSCCR:  bus_rdata = ssccr_q;
                    SSC_OFF_BTO:    bus_rdata = bto_q;
                    SSC_OFF_LED:    bus_rdata = {28'd0, led_q};
                    SSC_OFF_TCR0:   bus_rdata = tcr0_val;
                    SSC_OFF_TIR0:   bus_rdata = tir0_q;
                    SSC_OFF_TNIR0:  bus_rdata = tnir0_q;
                    SSC_OFF_TIVR0:  bus_rdata = {22'd0, tivr0_q};
                    SSC_OFF_TCR1:   bus_rdata = tcr1_val;
                    SSC_OFF_TIR1:   bus_rdata = tir1_q;
                    SSC_OFF_TNIR1:  bus_rdata = tnir1_q;
                    SSC_OFF_TIVR1:  bus_rdata = {22'd0, tivr1_q};
                    SSC_OFF_AD0MAT: bus_rdata = ad0mat_q;
                    SSC_OFF_AD0MSK: bus_rdata = ad0msk_q;
                    SSC_OFF_AD1MAT: bus_rdata = ad1mat_q;
                    SSC_OFF_AD1MSK: bus_rdata = ad1msk_q;
                    default:        bus_rdata = 32'd0;
                endcase
            end
        end
    end

    // Combinational address-match comparators
    assign mon_addr_aligned = {2'b00, mon_addr[29:2], 2'b00};
    assign ad0_match = mon_valid && (((mon_addr_aligned ^ ad0mat_q) & ~ad0msk_q) == 32'd0);
    assign ad1_match = mon_valid && (((mon_addr_aligned ^ ad1mat_q) & ~ad1msk_q) == 32'd0);

    // Output assignments
    assign led_out     = led_q;
    assign bto_err     = bto_q[SSC_BTO_BTO_BIT];
    assign irq_t0      = tcr0_ie_q && tcr0_int_q;
    assign t0_vec      = tivr0_q;
    assign irq_t1      = tcr1_ie_q && tcr1_int_q;
    assign t1_vec      = tivr1_q;

    // Console UART sideband combinational view
    assign tx_rdy      = !tx_out_valid || tx_out_ready;
    assign rx_in_ready = !rx_valid_q || (cons_rd && (cons_sel == CONS_SEL_RXDB));
    assign cons_rx_irq = rx_ie_q && rx_valid_q;
    assign cons_tx_irq = tx_ie_q && tx_rdy;

    always_comb begin
        cons_rdata = 32'd0;
        case (cons_sel)
            CONS_SEL_TODR: cons_rdata = todr_q;
            CONS_SEL_RXCS: cons_rdata = {24'd0, rx_valid_q, rx_ie_q, 6'd0};
            CONS_SEL_RXDB: cons_rdata = {24'd0, rx_data_q};
            CONS_SEL_TXCS: cons_rdata = {24'd0, tx_rdy, tx_ie_q, 6'd0};
            CONS_SEL_TXDB: cons_rdata = {24'd0, tx_out_data};
            default:       cons_rdata = 32'd0;
        endcase
    end

    // Keep unused address bits cleanly sunk under -Wall
    wire _unused = &{1'b0, bus_addr[1:0], mon_addr[1:0]};

    // Sequential register, timer, NVRAM, and console logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sscbr_q      <= SSC_BASE_RST;
            ssccr_q      <= SSC_SSCCR_RST;
            bto_q        <= 32'd0;
            led_q        <= 4'd0;

            tcr0_run_q   <= 1'b0;
            tcr0_stp_q   <= 1'b0;
            tcr0_ie_q    <= 1'b0;
            tcr0_int_q   <= 1'b0;
            tcr0_err_q   <= 1'b0;
            tir0_q       <= 32'd0;
            tnir0_q      <= 32'd0;
            tivr0_q      <= 10'd0;

            tcr1_run_q   <= 1'b0;
            tcr1_stp_q   <= 1'b0;
            tcr1_ie_q    <= 1'b0;
            tcr1_int_q   <= 1'b0;
            tcr1_err_q   <= 1'b0;
            tir1_q       <= 32'd0;
            tnir1_q      <= 32'd0;
            tivr1_q      <= 10'd0;

            ad0mat_q     <= 32'd0;
            ad0msk_q     <= 32'd0;
            ad1mat_q     <= 32'd0;
            ad1msk_q     <= 32'd0;

            // ASSUMPTION: NVRAM resets to 0 on synchronous rst_n to match SIMH's
            // unattached battery-backed NVR state.
            for (int i = 0; i < NVRAM_WORDS; i++) begin
                nvram_q[i] <= 32'd0;
            end

            todr_q       <= 32'd0;
            rx_valid_q   <= 1'b0;
            rx_data_q    <= 8'd0;
            rx_ie_q      <= 1'b0;
            tx_ie_q      <= 1'b0;
            tx_out_valid <= 1'b0;
            tx_out_data  <= 8'd0;
        end else begin
            // External bus-timeout pulse latches BTO
            if (bto_in) begin
                bto_q[SSC_BTO_BTO_BIT] <= 1'b1;
            end

            // Free-running Timer 0 & Timer 1 ticks (overridden below if bus writes same cycle)
            if (tcr0_run_q && timer_tick) begin
                if (tir0_q == 32'hFFFF_FFFF) begin
                    if (tcr0_int_q) tcr0_err_q <= 1'b1;
                    tcr0_int_q <= 1'b1;
                    tir0_q     <= tnir0_q;
                    if (tcr0_stp_q) tcr0_run_q <= 1'b0;
                end else begin
                    tir0_q <= tir0_q + 32'd1;
                end
            end

            if (tcr1_run_q && timer_tick) begin
                if (tir1_q == 32'hFFFF_FFFF) begin
                    if (tcr1_int_q) tcr1_err_q <= 1'b1;
                    tcr1_int_q <= 1'b1;
                    tir1_q     <= tnir1_q;
                    if (tcr1_stp_q) tcr1_run_q <= 1'b0;
                end else begin
                    tir1_q <= tir1_q + 32'd1;
                end
            end

            // Bus register & NVRAM writes
            if (bus_hit && bus_wr) begin
                if (nvram_sel) begin
                    nvram_q[nvram_idx] <= (nvram_q[nvram_idx] & ~be_mask) | (bus_wdata & be_mask);
                end else begin
                    case (bus_off)
                        SSC_OFF_SSCBR: begin
                            sscbr_q <= ((sscbr_q & ~be_mask) | (bus_wdata & be_mask)) & SSC_SSCBR_MASK;
                        end
                        SSC_OFF_SSCCR: begin
                            ssccr_q[30:0] <= ((ssccr_q[30:0] & ~be_mask[30:0]) | (bus_wdata[30:0] & be_mask[30:0])) & SSC_SSCCR_RW_MASK[30:0];
                            if (bus_be[3] && bus_wdata[SSC_SSCCR_BTL_BIT]) begin
                                ssccr_q[SSC_SSCCR_BTL_BIT] <= 1'b0;
                            end
                        end
                        SSC_OFF_BTO: begin
                            bto_q[23:0] <= ((bto_q[23:0] & ~be_mask[23:0]) | (bus_wdata[23:0] & be_mask[23:0])) & SSC_BTO_RW_MASK[23:0];
                            if (bus_be[3] && bus_wdata[SSC_BTO_BTO_BIT] && !bto_in) begin
                                bto_q[SSC_BTO_BTO_BIT] <= 1'b0;
                            end
                            if (bus_be[3] && bus_wdata[SSC_BTO_RWT_BIT]) begin
                                bto_q[SSC_BTO_RWT_BIT] <= 1'b0;
                            end
                        end
                        SSC_OFF_LED: begin
                            if (bus_be[0]) begin
                                led_q <= bus_wdata[3:0] & SSC_LED_MASK[3:0];
                            end
                        end
                        SSC_OFF_TCR0: begin
                            logic next_run, next_stp, next_ie, next_int, next_err;
                            logic do_xfr, do_sgl, do_step;
                            next_run = bus_be[0] ? (bus_wdata[SSC_TCR_RUN_BIT] & SSC_TCR_RW_MASK[SSC_TCR_RUN_BIT]) : tcr0_run_q;
                            next_stp = bus_be[0] ? (bus_wdata[SSC_TCR_STP_BIT] & SSC_TCR_RW_MASK[SSC_TCR_STP_BIT]) : tcr0_stp_q;
                            next_ie  = bus_be[0] ? (bus_wdata[SSC_TCR_IE_BIT]  & SSC_TCR_RW_MASK[SSC_TCR_IE_BIT])  : tcr0_ie_q;
                            next_int = (bus_be[0] && bus_wdata[SSC_TCR_INT_BIT]) ? 1'b0 : tcr0_int_q;
                            next_err = (bus_be[3] && bus_wdata[SSC_TCR_ERR_BIT]) ? 1'b0 : tcr0_err_q;
                            do_xfr   = bus_be[0] && bus_wdata[SSC_TCR_XFR_BIT];
                            do_sgl   = bus_be[0] && bus_wdata[SSC_TCR_SGL_BIT];
                            do_step  = do_sgl || (tcr0_run_q && timer_tick);

                            if (do_xfr) begin
                                tir0_q <= tnir0_q;
                            end else if (do_step) begin
                                if (tir0_q == 32'hFFFF_FFFF) begin
                                    if (tcr0_int_q) next_err = 1'b1;
                                    next_int = 1'b1;
                                    tir0_q   <= tnir0_q;
                                    if (next_stp) next_run = 1'b0;
                                end else begin
                                    tir0_q <= tir0_q + 32'd1;
                                end
                            end

                            tcr0_run_q <= next_run;
                            tcr0_stp_q <= next_stp;
                            tcr0_ie_q  <= next_ie;
                            tcr0_int_q <= next_int;
                            tcr0_err_q <= next_err;
                        end
                        SSC_OFF_TIR0: begin
                            tir0_q <= (tir0_q & ~be_mask) | (bus_wdata & be_mask);
                        end
                        SSC_OFF_TNIR0: begin
                            tnir0_q <= (tnir0_q & ~be_mask) | (bus_wdata & be_mask);
                        end
                        SSC_OFF_TIVR0: begin
                            tivr0_q <= ((tivr0_q & ~be_mask[9:0]) | (bus_wdata[9:0] & be_mask[9:0])) & SSC_TIVR_MASK[9:0];
                        end
                        SSC_OFF_TCR1: begin
                            logic next_run, next_stp, next_ie, next_int, next_err;
                            logic do_xfr, do_sgl, do_step;
                            next_run = bus_be[0] ? (bus_wdata[SSC_TCR_RUN_BIT] & SSC_TCR_RW_MASK[SSC_TCR_RUN_BIT]) : tcr1_run_q;
                            next_stp = bus_be[0] ? (bus_wdata[SSC_TCR_STP_BIT] & SSC_TCR_RW_MASK[SSC_TCR_STP_BIT]) : tcr1_stp_q;
                            next_ie  = bus_be[0] ? (bus_wdata[SSC_TCR_IE_BIT]  & SSC_TCR_RW_MASK[SSC_TCR_IE_BIT])  : tcr1_ie_q;
                            next_int = (bus_be[0] && bus_wdata[SSC_TCR_INT_BIT]) ? 1'b0 : tcr1_int_q;
                            next_err = (bus_be[3] && bus_wdata[SSC_TCR_ERR_BIT]) ? 1'b0 : tcr1_err_q;
                            do_xfr   = bus_be[0] && bus_wdata[SSC_TCR_XFR_BIT];
                            do_sgl   = bus_be[0] && bus_wdata[SSC_TCR_SGL_BIT];
                            do_step  = do_sgl || (tcr1_run_q && timer_tick);

                            if (do_xfr) begin
                                tir1_q <= tnir1_q;
                            end else if (do_step) begin
                                if (tir1_q == 32'hFFFF_FFFF) begin
                                    if (tcr1_int_q) next_err = 1'b1;
                                    next_int = 1'b1;
                                    tir1_q   <= tnir1_q;
                                    if (next_stp) next_run = 1'b0;
                                end else begin
                                    tir1_q <= tir1_q + 32'd1;
                                end
                            end

                            tcr1_run_q <= next_run;
                            tcr1_stp_q <= next_stp;
                            tcr1_ie_q  <= next_ie;
                            tcr1_int_q <= next_int;
                            tcr1_err_q <= next_err;
                        end
                        SSC_OFF_TIR1: begin
                            tir1_q <= (tir1_q & ~be_mask) | (bus_wdata & be_mask);
                        end
                        SSC_OFF_TNIR1: begin
                            tnir1_q <= (tnir1_q & ~be_mask) | (bus_wdata & be_mask);
                        end
                        SSC_OFF_TIVR1: begin
                            tivr1_q <= ((tivr1_q & ~be_mask[9:0]) | (bus_wdata[9:0] & be_mask[9:0])) & SSC_TIVR_MASK[9:0];
                        end
                        SSC_OFF_AD0MAT: begin
                            ad0mat_q <= ((ad0mat_q & ~be_mask) | (bus_wdata & be_mask)) & SSC_ADMAT_MASK;
                        end
                        SSC_OFF_AD0MSK: begin
                            ad0msk_q <= ((ad0msk_q & ~be_mask) | (bus_wdata & be_mask)) & SSC_ADMAT_MASK;
                        end
                        SSC_OFF_AD1MAT: begin
                            ad1mat_q <= ((ad1mat_q & ~be_mask) | (bus_wdata & be_mask)) & SSC_ADMAT_MASK;
                        end
                        SSC_OFF_AD1MSK: begin
                            ad1msk_q <= ((ad1msk_q & ~be_mask) | (bus_wdata & be_mask)) & SSC_ADMAT_MASK;
                        end
                        default: begin
                            // Unimplemented offsets ignore writes
                        end
                    endcase
                end
            end

            // Console TODR counter
            if (cons_wr && (cons_sel == CONS_SEL_TODR)) begin
                todr_q <= cons_wdata;
            end else if (timer_tick) begin
                todr_q <= todr_q + 32'd1;
            end

            // Console RX path
            if (cons_wr && (cons_sel == CONS_SEL_RXCS)) begin
                rx_ie_q <= cons_wdata[6];
            end
            if (cons_rd && (cons_sel == CONS_SEL_RXDB)) begin
                if (rx_in_valid) begin
                    rx_valid_q <= 1'b1;
                    rx_data_q  <= rx_in_data;
                end else begin
                    rx_valid_q <= 1'b0;
                end
            end else if (!rx_valid_q && rx_in_valid) begin
                rx_valid_q <= 1'b1;
                rx_data_q  <= rx_in_data;
            end

            // Console TX path (ASSUMPTION: synchronous byte stream handshake)
            if (cons_wr && (cons_sel == CONS_SEL_TXCS)) begin
                tx_ie_q <= cons_wdata[6];
            end
            if (tx_out_valid && tx_out_ready) begin
                tx_out_valid <= 1'b0;
            end
            if (cons_wr && (cons_sel == CONS_SEL_TXDB)) begin
                tx_out_valid <= 1'b1;
                tx_out_data  <= cons_wdata[7:0];
            end
        end
    end

`ifdef FORMAL
    always_comb begin
        if (rst_n) begin
            assert ((sscbr_q & ~SSC_SSCBR_MASK) == 32'd0);
            assert ((ssccr_q & ~(SSC_SSCCR_RW_MASK | 32'h8000_0000)) == 32'd0);
            assert ((bto_q & ~(SSC_BTO_RW_MASK | 32'hC000_0000)) == 32'd0);
            assert ((tivr0_q & 10'h003) == 10'd0);
            assert ((tivr1_q & 10'h003) == 10'd0);
            assert ((ad0mat_q & ~SSC_ADMAT_MASK) == 32'd0);
            assert ((ad0msk_q & ~SSC_ADMAT_MASK) == 32'd0);
            assert ((ad1mat_q & ~SSC_ADMAT_MASK) == 32'd0);
            assert ((ad1msk_q & ~SSC_ADMAT_MASK) == 32'd0);
            assert ((tcr0_val & ~32'h8000_00C5) == 32'd0);
            assert ((tcr1_val & ~32'h8000_00C5) == 32'd0);
        end
    end
`endif

endmodule
