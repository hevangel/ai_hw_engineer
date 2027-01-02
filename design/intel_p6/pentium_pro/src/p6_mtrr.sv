// V3 11.11. MTRR programming is serialized by p6_sys. Software must
// flush the caches and TLBs around changes to a live range.
module p6_mtrr import p6_pkg::*; #(parameter bit POWER_ON = 0) (
    input logic clk, rst_n, writing, commit_wr,
    input logic [31:0] index,
    input logic [63:0] data,
    output logic selected, invalid,
    output logic [63:0] value,
    output mtrr_t cfg
);
    function automatic logic legal(input logic [7:0] kind);
        return kind inside {8'd0, 8'd1, 8'd4, 8'd5, 8'd6};
    endfunction
    logic [3:0] fixed_index;
    logic [2:0] variable_index;
    assign fixed_index = index == 'h250 ? 0 : index == 'h258 ? 1 :
                         index == 'h259 ? 2 : 4'(index - 'h268) + 3;
    assign variable_index = index[3:1];
    always_comb begin
        value = 0; invalid = 0; selected = 1;
        case (index) inside
            32'hfe: begin value = 64'h508; invalid = writing; end
            32'h2ff: begin
                value = {52'b0, cfg.enable, cfg.fixed_en, 7'b0, cfg.fallback};
                invalid = writing && (|data[63:12] || |data[9:8] || !legal(data[7:0]));
            end
            32'h250, 32'h258, 32'h259, [32'h268:32'h26f]: begin
                value = cfg.fixed_range[fixed_index];
                for (int i = 0; i < 8; i++) if (writing && !legal(data[8*i +: 8])) invalid = 1;
            end
            [32'h200:32'h20f]: begin
                value = {28'b0, index[0] ? cfg.mask[variable_index] : cfg.base[variable_index]};
                invalid = writing && (|data[63:36] || (index[0] ? |data[10:0] :
                                        (|data[11:8] || !legal(data[7:0]))));
            end
            default: selected = 0;
        endcase
    end
    always_ff @(posedge clk) begin
        if (commit_wr && selected && !invalid) case (index) inside
            32'h2ff: {cfg.enable, cfg.fixed_en, cfg.fallback} <= {data[11:10], data[2:0]};
            [32'h200:32'h20f]: if (index[0]) cfg.mask[variable_index] <= data[35:0];
                                else cfg.base[variable_index] <= data[35:0];
            default: cfg.fixed_range[fixed_index] <= data;
        endcase
        if (!rst_n) begin
            // The lockstep bench starts after firmware with WB RAM.
            cfg <= '0;
            cfg.enable <= !POWER_ON;
            cfg.fallback <= POWER_ON ? MT_UC : MT_WB;
        end
    end
endmodule
