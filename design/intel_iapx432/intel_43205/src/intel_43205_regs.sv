// iAPX 43205 interconnect registers 00 to 12, INIT loading and command decode.
// Source: 172487-001 App. C and D; fields as in spec/mcu_registers.tsv.
//
// The chip has no reset other than INIT. State that survives INIT has no reset
// here either, and is undefined after power-up until it is first loaded.
//
// Software accesses take one clock: rdata_o is combinational, and a write takes
// effect at the clock edge. Bus replies and timing belong to later stages.
module intel_43205_regs #(
    // ASSUMPTION: K17. Fixed at manufacture; the manual gives no value.
    parameter logic [1:0] DeviceVersion = 2'b00
) (
    input  logic        clk,

    // INIT. The strobes mark the clock in which each group of pins is valid.
    // ASSUMPTION: K18. MACD is taken together with the D1 phase.
    input  logic        init_i,
    input  logic        init_d1_i,
    input  logic        init_d2_i,
    input  logic [15:0] macd_i,
    input  logic [19:0] slad_i,
    input  logic        macd_parity_err_i,
    output logic        init_o,            // internal INIT: pin, or locked by bad parity

    // Software access. Bit 1 of be_i is the high byte.
    input  logic        req_i,
    input  logic        write_i,
    input  logic [4:0]  addr_i,
    input  logic [1:0]  be_i,
    input  logic [15:0] wdata_i,
    output logic [15:0] rdata_o,
    // Registers 14 to 1F start commands; the reply comes from the command logic.
    output logic        cmd_valid_o,

    // Hardware updates, one clock each
    input  logic        log_valid_i,       // an error report was received
    input  logic [3:0]  log_type_i,
    input  logic [2:0]  log_bus_i,
    input  logic [5:0]  log_module_i,
    input  logic        log_permanent_i,
    input  logic        ecc_valid_i,       // an ECC error was detected
    input  logic        ecc_uncorr_i,
    input  logic        ecc_scrub_i,
    input  logic [19:0] ecc_addr_i,
    input  logic [6:0]  ecc_syndrome_i,
    input  logic        fbe_i,             // a Force Bad ECC was executed
    input  logic        toggle_bus_i,      // Toggle command takes effect
    input  logic        divorce_i,         // spouse failed: clear Married
    input  logic        module_off_i,      // own module failed: clear Memory Enabled
    input  logic        bus_state_we_i,
    input  logic [3:0]  bus_state_i,       // BEB BEN EB EN
    input  logic        refresh_count_we_i,
    input  logic [7:0]  refresh_count_i,
    input  logic        refresh_addr_we_i,
    input  logic [19:0] refresh_addr_i,
    input  logic [7:0]  timeout_msb_i,     // top of the running timeout decrementer

    // Register contents
    output logic [12:0] log_last_o,        // type, bus and module of the latest report
    output logic [15:0] device_type_o,
    output logic [5:0]  module_id_o,
    output logic [2:0]  bus_id_o,
    output logic [5:0]  spouse_id_o,
    output logic        married_o,
    output logic        shadow_o,
    output logic [3:0]  bus_state_o,
    output logic        mem_enabled_o,
    output logic        four_way_o,
    output logic        force_staging_o,
    output logic        warm_start_o,
    output logic [13:0] diagnostic_o,
    output logic [7:0]  timeout_duration_o,
    output logic [7:0]  mem_start_o,
    output logic [7:0]  mem_end_o,
    output logic [5:0]  spare_select_o,
    output logic [19:0] array_addr_o,
    output logic        ecc_log_empty_o,
    output logic [7:0]  refresh_interval_o,
    output logic [7:0]  refresh_count_o,
    output logic [5:0]  array_size_o,
    output logic [19:0] refresh_addr_o
);

    localparam logic [3:0] ReportInterchange = 4'h3;

    logic        locked;
    logic [15:6] type_pins;
    logic        id_parity;
    logic [3:0]  log_type;
    logic [2:0]  log_bus;
    logic [5:0]  log_module;
    logic [1:0]  log_count;
    logic        log_permanent;
    logic [19:0] err_addr;
    logic [6:0]  err_syndrome;
    logic        err_scrub, err_fbe, err_more, err_uncorr, err_corr;

    logic        wr, wr_lo, wr_hi, cold;

    assign init_o = init_i || locked;
    assign wr     = req_i && write_i && !init_o;
    assign wr_lo  = wr && be_i[0];
    assign wr_hi  = wr && be_i[1];
    // A cold start is known once the warm start pin has been read.
    assign cold   = init_i && init_d1_i && !macd_i[11];

    // Bad parity keeps the chip in INIT until INIT is asserted again (p.9-1).
    always_ff @(posedge clk) begin
        if (init_i) begin
            if (init_d1_i) locked <= macd_parity_err_i || (^slad_i[7:1]);
        end else if (^{id_parity, module_id_o}) begin
            locked <= 1'b1;
        end
    end

    // Registers 01, 02 and 11, and the pins loaded into others.
    always_ff @(posedge clk) begin
        if (init_i && init_d1_i) begin
            type_pins[13:10]     <= slad_i[18:15];
            {id_parity, module_id_o} <= slad_i[7:1];
            bus_id_o             <= macd_i[10:8];
            warm_start_o         <= macd_i[11];
        end else if (toggle_bus_i && !init_o) begin
            bus_id_o[1]          <= !bus_id_o[1];
        end
        if (init_i && init_d2_i) begin
            type_pins[15:14] <= slad_i[1:0];
            type_pins[9:6]   <= {slad_i[3], slad_i[2], slad_i[5], slad_i[4]};
        end
    end
    assign device_type_o = {type_pins, DeviceVersion, 1'b1, 3'b000};

    // Register 00, error report log.
    // ASSUMPTION: K15. Interchange sets the permanent bit. The bit is sticky
    // until the count is cleared.
    always_ff @(posedge clk) begin
        if (init_o) begin
            log_count     <= 2'd0;
            log_permanent <= 1'b0;
        end else if (log_valid_i) begin
            log_type   <= log_type_i;
            log_bus    <= log_bus_i;
            log_module <= log_module_i;
            if (log_type_i == ReportInterchange) begin
                log_count     <= 2'd0;
                log_permanent <= 1'b1;
            end else begin
                log_count     <= (log_count == 2'd3) ? 2'd3 : log_count + 2'd1;
                log_permanent <= log_permanent_i || (log_permanent && log_count != 2'd0);
            end
        end
    end

    assign log_last_o = {log_type, log_bus, log_module};

    // Registers 05 to 09, 0B, 0C, 0F and 11.
    always_ff @(posedge clk) begin
        if (init_o) begin
            spouse_id_o        <= '0;
            {force_staging_o, four_way_o, mem_enabled_o, shadow_o, married_o} <= '0;
            diagnostic_o       <= '0;
            timeout_duration_o <= '0;
            {mem_end_o, mem_start_o} <= '0;
            array_addr_o[19:16] <= '0;
            refresh_interval_o <= 8'd77;
            if (init_i && init_d1_i) begin
                // EN and BEN follow the redundant bus pin (K2).
                bus_state_o        <= {1'b0, slad_i[16], 1'b0, slad_i[16]};
                array_addr_o[15:0] <= macd_i;
                array_size_o       <= slad_i[14:9];
            end
        end else begin
            if (wr_lo) begin
                unique case (addr_i)
                    5'h05: spouse_id_o <= wdata_i[5:0];
                    5'h06: begin
                        mem_enabled_o <= wdata_i[7];
                        if (diagnostic_o[12]) bus_state_o <= wdata_i[6:3];
                        {shadow_o, married_o} <= wdata_i[1:0];
                    end
                    5'h07: diagnostic_o[7:0]  <= wdata_i[7:0];
                    5'h08: timeout_duration_o <= wdata_i[7:0];
                    5'h09: mem_start_o        <= wdata_i[7:0];
                    5'h0B: array_addr_o[7:0]  <= wdata_i[7:0];
                    5'h0C: array_addr_o[19:16] <= wdata_i[3:0];
                    5'h0F: refresh_interval_o <= wdata_i[7:0];
                    default: ;
                endcase
            end
            if (wr_hi) begin
                unique case (addr_i)
                    5'h06: {force_staging_o, four_way_o} <= wdata_i[9:8];
                    5'h07: diagnostic_o[13:8] <= wdata_i[13:8];
                    5'h09: mem_end_o          <= wdata_i[15:8];
                    5'h0B: array_addr_o[15:8] <= wdata_i[15:8];
                    5'h11: array_size_o       <= wdata_i[13:8];
                    default: ;
                endcase
            end
            // ASSUMPTION: K16. A hardware change to State wins over a write.
            if (divorce_i) married_o <= 1'b0;
            if (module_off_i) mem_enabled_o <= 1'b0;
            if (bus_state_we_i) bus_state_o <= bus_state_i;
        end
    end

    // Registers 0A, 0D, 0E, 10 and 12 survive a warm start.
    assign ecc_log_empty_o = !err_corr && !err_uncorr;

    logic [3:0] flags;                     // register 0E bits 7:4 after a write
    logic       log_ecc;
    always_comb begin
        flags = {err_fbe, err_more, err_uncorr, err_corr};
        if (wr_lo && addr_i == 5'h0E) flags = wdata_i[7:4];
        // Diagnostic bit 4 hides scrub errors.
        log_ecc = ecc_valid_i && !(ecc_scrub_i && diagnostic_o[4]);
    end

    always_ff @(posedge clk) begin
        if (cold) begin
            spare_select_o <= '1;
            {err_fbe, err_more, err_uncorr, err_corr} <= '0;
            err_scrub      <= 1'b0;
            err_addr[19:16] <= '0;
            refresh_addr_o <= {slad_i[14:9], 14'h3FFF};
            // ASSUMPTION: K52. Without a value here, a checker would refresh at another
            // time than its master and report the module before software could act.
            refresh_count_o <= 8'd77;
        end else if (!init_o) begin
            if (wr_lo && addr_i == 5'h0A) spare_select_o <= wdata_i[5:0];

            // ASSUMPTION: K16. A write comes first and an error in the same
            // clock is added to the result, so no error is lost.
            {err_fbe, err_more, err_uncorr, err_corr} <= flags;
            if (fbe_i) err_fbe <= 1'b1;
            if (log_ecc) begin
                // ASSUMPTION: K19. A scrub error also sets the overflow flag.
                if (flags[1:0] != 2'b00) begin
                    err_more <= 1'b1;
                end else begin
                    err_uncorr   <= ecc_uncorr_i;
                    err_corr     <= !ecc_uncorr_i;
                    err_scrub    <= ecc_scrub_i;
                    err_addr     <= ecc_addr_i;
                    err_syndrome <= ecc_syndrome_i;
                end
            end

            // ASSUMPTION: K16. A write wins over counting.
            if (refresh_count_we_i) refresh_count_o <= refresh_count_i;
            if (wr_lo && addr_i == 5'h10) refresh_count_o <= wdata_i[7:0];
            if (refresh_addr_we_i) refresh_addr_o <= refresh_addr_i;
            if (addr_i == 5'h12) begin
                if (wr_lo) refresh_addr_o[7:0]  <= wdata_i[7:0];
                if (wr_hi) refresh_addr_o[13:8] <= wdata_i[13:8];
                // Only a double-byte write clears the hidden upper bits (p.C-28).
                if (wr_lo && wr_hi) refresh_addr_o[19:14] <= '0;
            end
        end
    end

    // Reserved bits, reserved registers and write-only commands read as zero (p.C-1).
    always_comb begin
        unique case (addr_i)
            5'h00: rdata_o = {log_permanent, log_count, log_type, log_bus, log_module};
            5'h01: rdata_o = device_type_o;
            5'h02: rdata_o = {5'b0, bus_id_o, 1'b0, id_parity, module_id_o};
            5'h05: rdata_o = {10'b0, spouse_id_o};
            5'h06: rdata_o = {5'b0, warm_start_o, force_staging_o, four_way_o, mem_enabled_o,
                              bus_state_o, 1'b0, shadow_o, married_o};
            5'h07: rdata_o = {2'b0, diagnostic_o};
            5'h08: rdata_o = {timeout_msb_i, timeout_duration_o};
            5'h09: rdata_o = {mem_end_o, mem_start_o};
            5'h0A: rdata_o = {10'b0, spare_select_o};
            5'h0B: rdata_o = array_addr_o[15:0];
            5'h0C: rdata_o = {12'b0, array_addr_o[19:16]};
            5'h0D: rdata_o = err_addr[15:0];
            5'h0E: rdata_o = {err_scrub, err_syndrome, err_fbe, err_more, err_uncorr, err_corr,
                              err_addr[19:16]};
            5'h0F: rdata_o = {8'b0, refresh_interval_o};
            5'h10: rdata_o = {8'b0, refresh_count_o};
            5'h11: rdata_o = {2'b0, array_size_o, 8'b0};
            5'h12: rdata_o = {2'b0, refresh_addr_o[13:0]};
            default: rdata_o = '0;
        endcase
    end

    // Only the documented direction of each command register starts a command.
    always_comb begin
        unique case (addr_i)
            5'h14, 5'h15, 5'h16: cmd_valid_o = req_i && !init_o;
            5'h1B:               cmd_valid_o = req_i && !write_i && !init_o;
            5'h17, 5'h18, 5'h19, 5'h1C, 5'h1D, 5'h1E, 5'h1F:
                                 cmd_valid_o = req_i && write_i && !init_o;
            default:             cmd_valid_o = 1'b0;
        endcase
    end

    logic unused_ok;
    assign unused_ok = &{1'b0, slad_i[19], slad_i[8], slad_i[0]};

endmodule
