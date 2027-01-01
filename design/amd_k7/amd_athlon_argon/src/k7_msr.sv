// Model-specific registers as RDMSR and WRMSR see them: time stamp, machine check, and the way to the memory types and the counters.
// Also WBINVD and INVD (specification 8.17 and 8.18). EFER, STAR and those of SYSENTER are in k7_sreg.sv.
//
// Microcode writes the number and the value, asks if that is allowed, and then writes the register.
module k7_msr
    import k7_pkg::*;
(
    input  logic         clk, rst_n,
    input  sr_t          ri,
    input  logic         rv,                    // it is read
    output logic [31:0]  rd,                    // 0 if the register is not here
    input  logic         we,
    input  sr_t          wi,
    input  logic [31:0]  wd,
    // Registers in other places: memory types, counters
    output logic         to_we,
    output logic [31:0]  to_a,
    output logic [63:0]  to_d,
    input  logic [63:0]  ty_q, pc_q,
    input  logic         ty_known, ty_bad, pc_known,
    // Every line of the caches leaves
    output logic         all_v, all_drop,
    input  logic         all_done,
    // Machine check
    input  err_t         err,
    input  logic         mce,                   // CR4
    output logic         mc, mc_dead,           // an exception waits; it is a shutdown
    input  logic         mc_take
);
    logic [31:0] a, hi, high;                   // high: of the value whose low half was read last
    logic [31:0] lo;
    logic [63:0] tsc, q, v;
    logic [1:0]  ctl;                           // MC2_CTL
    logic [3:0]  banks;                         // MCG_CTL
    logic [2:0]  status;                        // MCG_STATUS
    typedef struct packed {logic val, over, uc, en; logic [15:0] code;} log_t;
    log_t        lg;
    logic        known, bad, mine;
    assign v = {hi, lo};
    assign to_a = a; assign to_d = v;
    assign to_we = we && wi == S_MSRW && wd[1];

    // ASSUMPTION A7: four banks. ASSUMPTION A111: only bank 2 reports, without an address
    always_comb begin
        mine = 1'b1; bad = 1'b0; q = '0;
        unique case (a) inside
            32'h010: q = tsc;
            32'h179: begin q = 64'h104; bad = 1'b1; end
            32'h17a: begin q = 64'(status); bad = v[63:3] != '0; end
            32'h17b: q = 64'(banks);
            32'h408: q = 64'(ctl);
            32'h409: begin
                q   = {lg.val, lg.over, lg.uc, lg.en, 2'b00, lg.uc, 41'd0, lg.code};
                bad = v != '0;
            end
            [32'h400:32'h407], [32'h40a:32'h40f]: bad = a[1:0] != 2'd0 && v != '0;
            default: mine = 1'b0;
        endcase
        known = mine || ty_known || pc_known;
        if (ty_known) begin q = ty_q; bad = ty_bad; end
        if (pc_known) q = pc_q;
        unique case (ri)
            S_TSCL:  rd = tsc[31:0];
            S_TSCH:  rd = high;
            S_MSRA:  rd = {29'd0, all_v, bad || !known, !known};
            S_MSRL:  rd = q[31:0];
            S_MSRH:  rd = high;
            default: rd = '0;
        endcase
    end

    // What goes wrong: with check bits, for good
    logic       one, two, sys;
    logic       fatal;
    assign two = err.l2_two || err.bus_two || err.bus_data;
    assign one = err.l2_one || err.bus_one;
    assign sys = two ? !err.l2_two : !err.l2_one;
    assign fatal = two && ctl[sys] && banks[2];
    assign mc_dead = !mce || status[2];
    always_ff @(posedge clk) begin
        tsc <= tsc + 64'd1;
        if (rv && ri == S_TSCL) high <= tsc[63:32];
        if (rv && ri == S_MSRL) high <= q[63:32];
        if (all_done) all_v <= 1'b0;
        if (one || two) begin
            // An error for good takes the place of a corrected one
            if (!lg.val || (two && !lg.uc)) lg <= '{val: 1'b1, over: lg.val, uc: two, en: ctl[sys], code: sys ? 16'h0800 : 16'h010a};
            else lg.over <= 1'b1;
        end
        if (mc_take) begin mc <= 1'b0; status <= 3'b100; end
        if (fatal) mc <= 1'b1;
        if (we)
            unique case (wi)
                S_MSRA: a  <= wd;
                S_MSRL: lo <= wd;
                S_MSRH: hi <= wd;
                S_MSRW: begin
                    if (wd[1]) unique case (a)
                        32'h010: tsc    <= v;
                        32'h17a: status <= v[2:0];
                        32'h17b: banks  <= v[3:0];
                        32'h408: ctl    <= v[1:0];
                        32'h409: lg     <= '0;
                        default: ;
                    endcase
                    if (wd[2]) begin all_v <= 1'b1; all_drop <= 1'b0; end
                    if (wd[3]) begin all_v <= 1'b1; all_drop <= 1'b1; end
                end
                default: ;
            endcase
        if (!rst_n) begin
            tsc <= '0; a <= '0; hi <= '0; lo <= '0; high <= '0; all_v <= 1'b0; all_drop <= 1'b0; ctl <= '0; banks <= '0; status <= '0; lg <= '0; mc <= 1'b0;
        end
    end
endmodule
