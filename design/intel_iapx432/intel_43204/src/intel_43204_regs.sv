// iAPX 43204 interconnect registers 00 to 0D and 1A, INIT loading and command decode.
// Source: 172487-001 App. B and D; fields as in spec/biu_registers.tsv. J numbers refer
// to spec/spec.md, K numbers to the 43205 specification, where a rule is shared.
//
// The chip has no reset other than INIT. State that survives INIT has no reset here
// either, and is undefined after power-up until it is first loaded.
//
// Software accesses take one clock: rdata_o is combinational, and a write takes effect at
// the clock edge. The same port serves the processor and requests from the memory bus.
module intel_43204_regs #(
    // ASSUMPTION: K17. Fixed at manufacture; the manual gives no value.
    parameter logic [1:0] DeviceVersion = 2'b00
) (
    input  logic        clk,

    // INIT. ASSUMPTION: J29. The pins are taken in every clock of INIT, so the last one
    // counts.
    input  logic        init_i,
    input  logic [15:0] acd_i,
    input  logic [15:0] macd_i,
    input  logic        macd_parity_err_i,
    output logic        init_o,            // internal INIT: pin, or locked by bad parity

    // Register access. Bit 1 of be_i is the high byte.
    input  logic        req_i,
    input  logic        write_i,
    input  logic        own_i,             // "my-BIU" or P-local: not over the memory bus
    input  logic [4:0]  addr_i,
    input  logic [1:0]  be_i,
    input  logic [15:0] wdata_i,
    output logic [15:0] rdata_o,
    output logic        cmd_valid_o,       // commands 18 and 1B to 1F
    output logic        ipc_send_o,        // a destination ID was written to 0C

    // Hardware updates, one clock each
    input  logic        log_valid_i,       // an error report was received
    input  logic [3:0]  log_type_i,
    input  logic [2:0]  log_bus_i,
    input  logic [5:0]  log_module_i,
    input  logic        log_permanent_i,
    input  logic        divorce_i,         // spouse failed: clear Married
    input  logic        module_off_i,      // own module failed: no more requests
    input  logic        bus_state_we_i,
    input  logic [3:0]  bus_state_i,       // BEB BEN EB EN
    input  logic        bad_access_i,
    input  logic [2:0]  ipc_set_i,         // reconfigure, global, local
    input  logic [2:0]  ipc_clear_i,       // the bit that the processor has just read
    input  logic        merl_sent_i,       // a MERL report was passed on
    input  logic        prq_i,
    input  logic [7:0]  timeout_msb_i,     // top of the running timeout decrementer

    // Register contents
    output logic [12:0] log_last_o,        // type, bus and module of the latest report
    output logic        master_o,          // from the pin; Diagnostic bit 2 not applied
    output logic        bchk_enable_o,
    output logic        redundant_o,
    output logic [5:0]  module_id_o,
    output logic [2:0]  bus_id_o,
    output logic [5:0]  logical_id_o,
    output logic [5:0]  spouse_id_o,
    output logic        married_o,
    output logic        shadow_o,
    output logic        dis_retry_o,
    output logic [3:0]  bus_state_o,
    output logic        disable_o,
    output logic [6:0]  diagnostic_o,
    output logic [7:0]  timeout_duration_o,
    output logic [7:0]  mem_start_o,
    output logic [7:0]  mem_end_o,
    output logic [7:0]  processor_id_o,
    output logic [15:0] test_data_o,
    output logic [2:0]  ipc_o,
    output logic [2:0]  mask_o
);

    localparam logic [3:0] ReportInterchange = 4'h3;

    logic        locked, id_parity;
    logic [4:0]  type_pins;                // board type, processor type
    logic [3:0]  log_type;
    logic [2:0]  log_bus;
    logic [5:0]  log_module;
    logic [1:0]  log_count;
    logic        log_permanent;
    logic        merl_seen, prq_seen;

    logic        wr, wr_lo, wr_hi;
    assign init_o = init_i || locked;
    assign wr     = req_i && write_i && !init_o;
    assign wr_lo  = wr && be_i[0];
    assign wr_hi  = wr && be_i[1];

    // Bad parity keeps the chip in INIT until INIT is asserted again (p.9-1).
    always_ff @(posedge clk) begin
        if (init_i) locked <= macd_parity_err_i || (^{acd_i[13:8], acd_i[1]});
        else if (^{id_parity, module_id_o}) locked <= 1'b1;
    end

    // Registers 01 and 02, and the master flip-flop (pp.D-2, D-3).
    always_ff @(posedge clk) begin
        if (init_i) begin
            type_pins   <= acd_i[7:3];
            id_parity   <= acd_i[1];
            master_o    <= acd_i[0];
            module_id_o <= acd_i[13:8];
            bus_id_o    <= macd_i[10:8];
        end
    end
    assign bchk_enable_o = type_pins[3];
    assign redundant_o   = type_pins[4];

    // Register 00, error report log.
    // ASSUMPTION: K15. Interchange sets the permanent bit. The bit is sticky until the
    // count is cleared.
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

    // Everything else.
    always_ff @(posedge clk) begin
        if (init_o) begin
            spouse_id_o        <= '0;
            {dis_retry_o, shadow_o, married_o} <= '0;
            // ASSUMPTION: J5. 1 stops memory and interconnect requests.
            disable_o          <= 1'b1;
            diagnostic_o       <= '0;
            timeout_duration_o <= '0;
            {mem_end_o, mem_start_o} <= '0;
            ipc_o              <= '0;
            mask_o             <= '0;
            {prq_seen, merl_seen} <= '0;
            if (init_i) begin
                for (int i = 0; i < 6; i++) logical_id_o[i] <= acd_i[13 - i];
                bus_state_o    <= {1'b0, acd_i[7], 1'b0, acd_i[7]};
                processor_id_o <= acd_i[15:8];
                test_data_o    <= macd_i;
            end
        end else begin
            if (wr_lo) begin
                unique case (addr_i)
                    5'h04: logical_id_o <= wdata_i[5:0];
                    5'h05: spouse_id_o  <= wdata_i[5:0];
                    5'h06: {disable_o, bus_state_o, dis_retry_o, shadow_o, married_o} <= wdata_i[7:0];
                    5'h07: diagnostic_o <= wdata_i[6:0];
                    5'h08: timeout_duration_o <= wdata_i[7:0];
                    5'h09: mem_start_o  <= wdata_i[7:0];
                    5'h0A: processor_id_o <= wdata_i[7:0];
                    5'h0B: test_data_o[7:0] <= wdata_i[7:0];
                    5'h0D: mask_o       <= wdata_i[2:0];
                    5'h1A: begin
                        merl_seen <= wdata_i[0];
                        // ASSUMPTION: J6. Only a 0 has an effect (p.B-24).
                        if (!wdata_i[1]) prq_seen <= 1'b0;
                    end
                    default: ;
                endcase
            end
            if (wr_hi) begin
                unique case (addr_i)
                    5'h09: mem_end_o         <= wdata_i[15:8];
                    5'h0B: test_data_o[15:8] <= wdata_i[15:8];
                    default: ;
                endcase
            end
            // ASSUMPTION: J30. A hardware change wins over a write in the same clock, and a
            // new event over the clearing of an old one.
            if (divorce_i) married_o <= 1'b0;
            if (module_off_i) disable_o <= 1'b1;
            if (bus_state_we_i) bus_state_o <= bus_state_i;
            if (bad_access_i) diagnostic_o[6] <= 1'b1;
            // The reconfigure bit is never set while recovery is disabled (p.10-1).
            ipc_o <= (ipc_o & ~ipc_clear_i) | {ipc_set_i[2] && !diagnostic_o[1], ipc_set_i[1:0]};
            if (merl_sent_i) merl_seen <= !merl_seen;
            if (prq_i) prq_seen <= 1'b1;
        end
    end

    // Reserved bits, reserved registers and write-only commands read as zero (p.B-1).
    always_comb begin
        unique case (addr_i)
            5'h00: rdata_o = {log_permanent, log_count, log_type, log_bus, log_module};
            5'h01: rdata_o = {3'b0, type_pins, 2'b0, DeviceVersion, 4'b1001};
            5'h02: rdata_o = {5'b0, bus_id_o, 2'b0, module_id_o};
            5'h04: rdata_o = {10'b0, logical_id_o};
            5'h05: rdata_o = {10'b0, spouse_id_o};
            5'h06: rdata_o = {8'b0, disable_o, bus_state_o, dis_retry_o, shadow_o, married_o};
            5'h07: rdata_o = {9'b0, diagnostic_o};
            5'h08: rdata_o = {timeout_msb_i, timeout_duration_o};
            5'h09: rdata_o = {mem_end_o, mem_start_o};
            5'h0A: rdata_o = {8'b0, processor_id_o};
            5'h0B: rdata_o = test_data_o;
            5'h0C: rdata_o = {13'b0, ipc_o};
            5'h0D: rdata_o = {13'b0, mask_o};
            5'h1A: rdata_o = {14'b0, prq_seen, merl_seen};
            // Test Detection returns this register over the memory bus (p.B-25).
            5'h1B: rdata_o = own_i ? 16'b0 : test_data_o;
            default: rdata_o = '0;
        endcase
    end

    assign ipc_send_o = wr_lo && addr_i == 5'h0C;

    // Only the documented direction of each command register starts a command.
    always_comb begin
        unique case (addr_i)
            5'h1B:   cmd_valid_o = req_i && !write_i && !own_i && !init_o;
            5'h18, 5'h1C, 5'h1D, 5'h1E, 5'h1F:
                     cmd_valid_o = req_i && write_i && !init_o;
            default: cmd_valid_o = 1'b0;
        endcase
    end

endmodule
