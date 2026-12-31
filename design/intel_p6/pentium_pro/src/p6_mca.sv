// V3 chapter 16 and table C-1. External bus errors and one additional event per clock.
// The bank number is the MSR offset divided by four. Events are asynchronous
// to instruction execution, so a saved IP is a restart point, not an error IP.
module p6_mca (
    input  logic clk, rst_n, mce, watchdog_clear,
    input  logic [31:0] index,
    input  logic [63:0] data,
    input  logic writing, commit_wr,
    output logic selected, invalid,
    output logic [63:0] value,
    input  logic bus_error,
    input  logic [35:3] bus_error_pa,
    input  logic [5:0] bus_error_type,
    output logic berr, binit,
    input  logic mc_valid, mc_uc, mc_pcc,
    input  logic [2:0] mc_bank,
    input  logic [35:0] mc_addr,
    input  logic [15:0] mc_code,
    input  logic mc_take,
    output logic mc_pending, mc_shutdown
);
    logic global_en;
    logic [2:0] mstatus;
    logic [3:0] unit_en;
    logic [4:0] enabled;
    // V3 16.3.2.1 and C-1. Bank zero aliases the platform controls.
    // Only writable fields are modeled. The BERR initiator disable
    // controls hard response reporting. Reset with checking disabled.
    logic [7:0] poweron;
    assign enabled = {unit_en, !poweron[4]};
    // V3 table 16-7. At 150 MHz with a 60 MHz bus, 128 bus clocks
    // span 320 core clocks. The timeout uses the carry of a 15-bit
    // counter. Suppress the carry if progress coincides with expiry.
    logic [8:0] prescale;
    logic [14:0] stalled;
    assign berr = rst_n && bus_error && enabled[0];
    assign binit = rst_n && !poweron[7] && !watchdog_clear && prescale == 319 && &stalled;
    always_ff @(posedge clk) begin
        if (!rst_n || poweron[7] || watchdog_clear) begin
            prescale <= 0; stalled <= 0;
        end else if (prescale == 319) begin
            prescale <= 0; stalled <= stalled + 1'b1;
        end else prescale <= prescale + 1'b1;
    end

    logic [63:0] status [5];
    logic [35:0] address [5];
    logic [2:0] bank;
    logic bad_mask;
    assign bank = index[4:2];
    assign bad_mask = |data && !(&data);
    always_comb begin
        value = 0; invalid = 0; selected = 1;
        case (index) inside
            32'h0: begin value = {28'd0, address[0]}; invalid = writing; end
            32'h1: begin value = status[0]; invalid = writing; end
            32'h2a, 32'h400: begin
                value = {56'b0, poweron};
                invalid = writing && (index == 32'h400 ? bad_mask : |data[63:8] || data[5]);
            end
            32'h179: begin value = 64'h105; invalid = writing; end
            32'h17a: begin value = {61'd0, mstatus}; invalid = writing && |data[63:3]; end
            32'h17b: begin value = {64{global_en}}; invalid = writing && bad_mask; end
            [32'h401:32'h413]: case (index[1:0])
                0: begin value = {64{enabled[bank]}}; invalid = writing && bad_mask; end
                1: begin value = status[bank]; invalid = writing && |data; end
                2: begin value = {28'd0, address[bank]}; invalid = writing || bank == 3; end
                default: invalid = 1; // No MCi_MISC on this processor.
            endcase
            default: selected = 0;
        endcase
    end

    always_ff @(posedge clk) begin
        if (commit_wr && selected) case (index)
            32'h2a, 32'h400: poweron <= data[7:0] & 8'hdf;
            32'h17a: mstatus <= data[2:0];
            32'h17b: global_en <= data[0];
            default: if (index[1:0] == 0) unit_en[2'(bank - 1)] <= data[0];
                     else status[bank] <= 0;
        endcase
        if (mc_take) mc_pending <= 0;
        for (int i = 0; i < 5; i++) begin
            logic hard, timeout_event, other, uncorrected, valid, collision;
            hard = i == 0 && bus_error;
            timeout_event = i == 0 && binit;
            other = mc_valid && mc_bank == 3'(i);
            uncorrected = hard || timeout_event || mc_uc;
            valid = status[i][63] && !(commit_wr && index == 32'h401 + 4*i);
            collision = (hard && timeout_event) || (other && (hard || timeout_event));
            if (hard || timeout_event || other) begin
                // Preserve the first uncorrected record and accumulate
                // sticky indications even when the bank is occupied.
                if (!valid || (!status[i][61] &&
                    (uncorrected || (!status[i][60] && enabled[i])))) begin
                    logic [63:0] record;
                    record = 0;
                    record[63:60] = {1'b1, valid || collision, uncorrected, timeout_event || enabled[i]};
                    record[58] = i != 3 && !timeout_event;
                    record[57] = hard || timeout_event || mc_pcc;
                    record[42] = hard;
                    record[38] = timeout_event;
                    record[30] = timeout_event;
                    record[29] = hard && berr;
                    if (hard && !timeout_event) record[24:19] = bus_error_type;
                    record[15:0] = timeout_event ? 16'h0400 : hard ? 16'h0810 : mc_code;
                    status[i] <= record;
                    address[i] <= timeout_event ? 0 : hard ? {bus_error_pa, 3'b0} : mc_addr;
                end else begin
                    status[i][62] <= 1;
                    if (hard) status[i][42] <= 1;
                    if (timeout_event) status[i][38] <= 1;
                end
            end
        end
        if (global_en) begin
            logic other_enabled;
            other_enabled = mc_valid && mc_bank < 5 && mc_uc && enabled[mc_bank];
            if (berr || binit || other_enabled) begin
                if (!mce || mstatus[2] || mc_pending || (berr && binit) ||
                    ((berr || binit) && other_enabled))
                    mc_shutdown <= 1;
                else begin
                    mc_pending <= 1;
                    mstatus <= {2'b10, !(berr || binit || mc_pcc)};
                end
            end
        end
        if (!rst_n) begin
            global_en <= 0; unit_en <= 0; poweron <= 8'hde; mstatus <= 0;
            mc_pending <= 0; mc_shutdown <= 0;
            for (int i = 0; i < 5; i++) begin status[i] <= 0; address[i] <= 0; end
        end
    end
endmodule
