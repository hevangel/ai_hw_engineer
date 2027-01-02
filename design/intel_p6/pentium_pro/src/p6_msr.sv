// Pentium Pro identification and monitoring (V2 CPUID, V3 chapter 10).
// A serializing operation samples all source registers before writeback.
module p6_msr
    import p6_pkg::*;
#(parameter bit POWER_ON = 0, parameter int L2_KB = DEFAULT_L2_KB) (
`ifdef PENTIUM_II
    output logic [15:0] sep_cs,
    output logic [31:0] sep_esp, sep_eip,
`endif
    output mtrr_t mtrr,
    input  logic bus_error,
    input  logic [35:3] bus_error_pa,
    input  logic [5:0] bus_error_type,
    output logic berr, binit,
    input  logic mc_valid, mc_uc, mc_pcc,
    input  logic [2:0] mc_bank,
    input  logic [35:0] mc_addr,
    input  logic [15:0] mc_code,
    input logic clk, rst_n, watchdog_clear, execute, halted, mce, mc_take,
    output logic mc_pending, mc_shutdown,
    output logic apic_en, pmi,
    output logic [35:12] apic_page,
    input logic [9:0] op,
    input logic transfer, exception, debug_trap,
    input logic [31:0] source_ip, target_ip,
    output logic btf,
    input logic [31:0] eax, ecx, edx,
    input logic [1:0] cpl,
    input logic tsd, pce,
    input logic bsp,
    input decode_events_t decoded,
    input logic baclear, resource_stall, partial_stall, branch_miss, taken_miss,
    input logic branch_taken, masked, pending, received_irq, segment_load,
    input logic [1:0] insns, uops, branches,
    output logic gp,
    output logic [3:0][31:0] result             // EBX EDX ECX EAX
);
    logic wr, lbr;
    logic [1:0] overflow;
    assign pmi = |overflow;
    always_ff @(posedge clk) begin
        if (wr && ecx == 32'h1b) begin
            apic_page <= {edx[3:0], eax[31:12]};
            apic_en <= apic_en && eax[11];
        end
        if (!rst_n) begin apic_en <= 1; apic_page <= 24'h0fee00; end
    end
    logic [63:0] tsc, rd;
    logic [1:0][39:0] pmc;
    logic [1:0][31:0] sel;
    logic [1:0][1:0] events;
    logic [1:0] qualified, prev;
    logic [31:0] branch_from, branch_to, int_from, int_to;
    // V3 10.4.3. #DB freezes the previous pair before handler entry.
    always_ff @(posedge clk) begin
        if (wr) case (ecx)
            32'h1d9: {btf, lbr} <= eax[1:0];
            32'h1db: branch_from <= eax;
            32'h1dc: branch_to <= eax;
            32'h1dd: int_from <= eax;
            32'h1de: int_to <= eax;
            default: ;
        endcase
        if (debug_trap) begin lbr <= 0; btf <= 0; end
        else if (lbr && transfer) begin
            if (exception) begin int_from <= branch_from; int_to <= branch_to; end
            branch_from <= source_ip; branch_to <= target_ip;
        end
        if (!rst_n) begin
            lbr <= 0; btf <= 0; branch_from <= 0; branch_to <= 0;
            int_from <= 0; int_to <= 0;
        end
    end
    logic mt_selected, mt_invalid;
    logic [63:0] mt_value;
    p6_mtrr #(.POWER_ON(POWER_ON)) ranges (.clk, .rst_n, .index(ecx), .data({edx, eax}),
        .writing(op == V_WRMSR), .commit_wr(wr), .selected(mt_selected), .invalid(mt_invalid),
        .value(mt_value), .cfg(mtrr));
    logic mc_selected, mc_invalid;
    logic [63:0] mc_value;
    p6_mca mca (.watchdog_clear(watchdog_clear || halted || exception || |uops),
        .clk, .rst_n, .mce, .mc_take, .mc_pending, .mc_shutdown,
        .bus_error, .bus_error_pa, .bus_error_type, .berr, .binit, .mc_valid, .mc_uc, .mc_pcc, .mc_bank, .mc_addr, .mc_code,
        .index(ecx), .data({edx, eax}), .writing(op == V_WRMSR), .commit_wr(wr),
        .selected(mc_selected), .invalid(mc_invalid), .value(mc_value));
    assign wr = execute && op == V_WRMSR && !gp;
    always_comb begin
        gp = 0; rd = 0; result = 0;
        case (op)
            V_CPUID: case (eax)
                0: result = {32'h756e6547, 32'h49656e69, 32'h6c65746e, 32'd2};
                // Advertise implemented facilities.
                1: result = {32'd0, CPU_FEATURES | (apic_en ? 32'h200 : 32'd0), 32'd0, CPU_SIGNATURE};
                // V2 table 11-10. Keep Intel's descriptor order.
                default: result = {32'd0, L1_DESCRIPTORS, L2_KB == 512 ? 8'h43 : 8'h42,
                                   32'd0, 32'h03020101};
            endcase
            V_RDTSC: begin rd = tsc; gp = tsd && cpl != 0; end
            V_RDPMC: begin
                gp = (!pce && cpl != 0) || ecx > 1;
                rd = {24'b0, pmc[ecx[0]]};
            end
            V_RDMSR, V_WRMSR: begin
                gp = cpl != 0;
                case (ecx)
`ifdef PENTIUM_II
                    32'h174: rd = {48'b0, sep_cs};
                    32'h175: rd = {32'b0, sep_esp};
                    32'h176: rd = {32'b0, sep_eip};
`endif
                    32'h10: rd = tsc;
                    32'h1b: begin
                        rd = {28'b0, apic_page, apic_en, 2'b0, bsp, 8'b0};
                        if (op == V_WRMSR && (|edx[31:4] || |eax[10:9] || |eax[7:0])) gp = 1;
                    end
                    32'h1d9: begin
                        rd = {62'b0, btf, lbr};
                        if (op == V_WRMSR && (edx != 0 || eax[31:2] != 0)) gp = 1;
                    end
                    32'h1db: rd = {32'b0, branch_from};
                    32'h1dc: rd = {32'b0, branch_to};
                    32'h1dd: rd = {32'b0, int_from};
                    32'h1de: rd = {32'b0, int_to};
                    32'hc1, 32'hc2: rd = {24'b0, pmc[!ecx[0]]};
                    32'h186, 32'h187: begin
                        rd = {32'b0, sel[ecx[0]]};
                        if (op == V_WRMSR && (edx != 0 || (ecx[0] && eax[22]))) gp = 1;
                    end
                    default: if (mt_selected) begin rd = mt_value; gp |= mt_invalid; end
                             else begin rd = mc_value; gp |= !mc_selected || mc_invalid; end
                endcase
            end
            default: ;
        endcase
        if (op != V_CPUID) begin result[0] = rd[31:0]; result[2] = rd[63:32]; end
    end

`ifdef PENTIUM_II
    // ASSUMPTION: only the legacy selector and offset widths are stored.
    always_ff @(posedge clk) begin
        if (!rst_n) begin sep_cs <= 0; sep_esp <= 0; sep_eip <= 0; end
        else if (wr) case (ecx)
            32'h174: sep_cs <= eax[15:0];
            32'h175: sep_esp <= eax;
            32'h176: sep_eip <= eax;
            default: ;
        endcase
    end
`endif

    // Counter zero's EN drives both counters. A nonzero CMASK counts
    // qualifying clocks instead of occurrences. Edge mode counts transitions.
    for (genvar i = 0; i < 2; i++) begin : g_pmc
        always_comb begin
            case (sel[i][7:0])
                8'h06: events[i] = 2'(segment_load);
                8'h79: events[i] = {1'b0, !halted};             // CPU_CLK_UNHALTED
                8'hc0: events[i] = insns;
                8'hc2: events[i] = uops;
                8'hc4: events[i] = branches;
                8'hc5: events[i] = 2'(branch_miss);
                8'hc6: events[i] = 2'(masked);
                8'hc7: events[i] = 2'(masked && pending);
                8'hc8: events[i] = 2'(received_irq);
                8'hc9: events[i] = 2'(branch_taken);
                8'hca: events[i] = 2'(taken_miss);
                8'hd0: events[i] = decoded.instructions;
                8'hd2: events[i] = 2'(partial_stall);
                8'he0: events[i] = decoded.branches;
                8'he2: events[i] = decoded.misses;
                8'he4: events[i] = decoded.bogus;
                8'he6: events[i] = 2'(baclear);
                8'ha2: events[i] = 2'(resource_stall);
                default: events[i] = 0;
            endcase
            qualified[i] = sel[i][31:24] == 0 ? events[i] != 0 :
                           ((8'(events[i]) >= sel[i][31:24]) ^ sel[i][23]);
        end
        logic [40:0] incremented;
        assign incremented = {1'b0, pmc[i]} + (sel[i][18] || sel[i][31:24] != 0 ? 41'd1 : 41'(events[i]));
        always_ff @(posedge clk) begin
            overflow[i] <= 0;
            prev[i] <= qualified[i];
            if (wr && ecx == 32'h186 + i) begin sel[i] <= eax; prev[i] <= 0; end
            // P6 writes sign-extend the low 32 bits to the 40-bit counter.
            if (wr && ecx == 32'hc1 + i) pmc[i] <= {{8{eax[31]}}, eax};
            else if (sel[0][22] && (cpl != 3 ? sel[i][17] : sel[i][16]) && qualified[i] &&
                     (!sel[i][18] || !prev[i])) begin
                pmc[i] <= incremented[39:0];
                overflow[i] <= incremented[40] && sel[i][20];
            end
            if (!rst_n) begin overflow[i] <= 0; pmc[i] <= 0; sel[i] <= 0; prev[i] <= 0; end
        end
    end
    always_ff @(posedge clk) begin
        tsc <= wr && ecx == 32'h10 ? {edx, eax} : tsc + 64'd1;
        if (!rst_n) tsc <= 0;
    end
endmodule
