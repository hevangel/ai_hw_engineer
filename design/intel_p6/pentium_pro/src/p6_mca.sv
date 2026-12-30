// V3 chapter 16 and table C-1. One event per clock from a hardware unit.
// The bank number is the MSR offset divided by four. Events are asynchronous
// to instruction execution, so a saved IP is a restart point, not an error IP.
module p6_mca (
    input  logic clk, rst_n, mce,
    input  logic [31:0] index,
    input  logic [63:0] data,
    input  logic writing, commit_wr,
    output logic selected, invalid,
    output logic [63:0] value,
    input  logic mc_valid, mc_uc, mc_pcc,
    input  logic [2:0] mc_bank,
    input  logic [35:0] mc_addr,
    input  logic [15:0] mc_code,
    input  logic mc_take,
    output logic mc_pending, mc_shutdown
);
    logic global_en;
    logic [2:0] mstatus;
    logic [4:0] enabled;
    logic [63:0] status [5];
    logic [35:0] address [5];
    logic [2:0] bank;
    logic bad_mask;
    assign bank = index[4:2];
    assign bad_mask = |data && !(&data);
    always_comb begin
        value = 0; invalid = 0; selected = 1;
        case (index) inside
            32'h179: begin value = 64'h105; invalid = writing; end
            32'h17a: begin value = {61'd0, mstatus}; invalid = writing && |data[63:3]; end
            32'h17b: begin value = {64{global_en}}; invalid = writing && bad_mask; end
            [32'h400:32'h413]: case (index[1:0])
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
            32'h17a: mstatus <= data[2:0];
            32'h17b: global_en <= data[0];
            default: if (index[1:0] == 0) enabled[bank] <= data[0];
                     else status[bank] <= 0;
        endcase
        if (mc_take) mc_pending <= 0;
        for (int i = 0; i < 5; i++) if (mc_valid && mc_bank == 3'(i)) begin
            // Retain the first uncorrected error. A corrected event may
            // replace an earlier disabled record when reporting is enabled.
            if (!status[i][63] || (!status[i][61] &&
                (mc_uc || (!status[i][60] && enabled[i])))) begin
                status[i] <= {1'b1, status[i][63], mc_uc, enabled[i],
                              1'b0, i != 3, mc_pcc, 41'b0, mc_code};
                address[i] <= mc_addr;
            end else status[i][62] <= 1;
            if (mc_uc && global_en && enabled[i]) begin
                if (!mce || mstatus[2] || mc_pending) mc_shutdown <= 1;
                else begin mc_pending <= 1; mstatus <= {2'b10, !mc_pcc}; end
            end
        end
        if (!rst_n) begin
            global_en <= 0; enabled <= 0; mstatus <= 0;
            mc_pending <= 0; mc_shutdown <= 0;
            for (int i = 0; i < 5; i++) begin status[i] <= 0; address[i] <= 0; end
        end
    end
endmodule
