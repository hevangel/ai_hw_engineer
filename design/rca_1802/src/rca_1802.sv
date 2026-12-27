`timescale 1ns/1ps

// RCA CDP1802 ("COSMAC") 8-bit CMOS Microprocessor
// Unmultiplexed synchronous digital bus model (see spec/spec.md assumptions A1-A5).
module rca_1802 (
    input  logic        clk,
    input  logic        rst_n,

    // Control / mode pins (active-low per CDP1802)
    input  logic        clear_n_i,
    input  logic        wait_n_i,
    input  logic        dma_in_n_i,
    input  logic        dma_out_n_i,
    input  logic        int_n_i,
    input  logic [3:0]  ef_n_i,

    // Memory / I/O bus
    output logic [15:0] addr_o,
    output logic [7:0]  dout_o,
    input  logic [7:0]  din_i,
    output logic        mrd_n_o,
    output logic        mwr_n_o,

    // State and I/O control outputs
    output logic [1:0]  sc_o,
    output logic [2:0]  n_o,
    output logic        q_o,

    // Observable debug/verification state
    output logic [7:0]  dbg_d_o,
    output logic        dbg_df_o,
    output logic [3:0]  dbg_x_o,
    output logic [3:0]  dbg_p_o,
    output logic [7:0]  dbg_t_o,
    output logic        dbg_ie_o,
    output logic [15:0] dbg_rp_o,
    output logic [15:0] dbg_r0_o,
    output logic        dbg_idle_o,
    output logic        dbg_instr_done_o
);

    localparam logic [1:0] SC_FETCH = 2'b00;
    localparam logic [1:0] SC_EXEC  = 2'b01;
    localparam logic [1:0] SC_DMA   = 2'b10;
    localparam logic [1:0] SC_INT   = 2'b11;

    typedef enum logic [2:0] {
        ST_FETCH = 3'd0,
        ST_EXEC  = 3'd1,
        ST_MEM2  = 3'd2,
        ST_IDLE  = 3'd3,
        ST_DMA   = 3'd4,
        ST_INT   = 3'd5
    } state_t;

    state_t      state;
    logic [15:0] r [0:15];
    logic [7:0]  d_reg;
    logic        df_reg;
    logic [3:0]  x_reg;
    logic [3:0]  p_reg;
    logic [7:0]  t_reg;
    logic        q_reg;
    logic        ie_reg;
    logic [7:0]  ir_reg;
    logic [7:0]  hi_reg;
    logic        idle_reg;
    logic        instr_done_reg;

    // Decoded mode
    logic mode_load, mode_reset, mode_pause, mode_run;
    assign mode_load  = !clear_n_i && !wait_n_i;
    assign mode_reset = !clear_n_i &&  wait_n_i;
    assign mode_pause =  clear_n_i && !wait_n_i;
    assign mode_run   =  clear_n_i &&  wait_n_i;

    // Active-high external flag convenience (ef_n_i[0] = EF1#)
    logic [3:0] ef;
    assign ef = ~ef_n_i;

    // Decode nibbles of IR
    logic [3:0] ir_hi, ir_lo;
    assign ir_hi = ir_reg[7:4];
    assign ir_lo = ir_reg[3:0];

    // Helper: short branch condition (ir_reg[7:4] == 4'h3)
    logic sbr_cond;
    always_comb begin
        unique case (ir_lo)
            4'h0: sbr_cond = 1'b1;          // BR
            4'h1: sbr_cond = q_reg;         // BQ
            4'h2: sbr_cond = (d_reg == 8'h00); // BZ
            4'h3: sbr_cond = df_reg;        // BDF
            4'h4: sbr_cond = ef[0];         // B1
            4'h5: sbr_cond = ef[1];         // B2
            4'h6: sbr_cond = ef[2];         // B3
            4'h7: sbr_cond = ef[3];         // B4
            4'h8: sbr_cond = 1'b0;          // NBR / SKP
            4'h9: sbr_cond = !q_reg;        // BNQ
            4'hA: sbr_cond = (d_reg != 8'h00); // BNZ
            4'hB: sbr_cond = !df_reg;       // BNF
            4'hC: sbr_cond = !ef[0];        // BN1
            4'hD: sbr_cond = !ef[1];        // BN2
            4'hE: sbr_cond = !ef[2];        // BN3
            4'hF: sbr_cond = !ef[3];        // BN4
        endcase
    end

    // Helper: long branch condition (C0..C3, C9..CB)
    logic lbr_cond;
    always_comb begin
        unique case (ir_lo)
            4'h0: lbr_cond = 1'b1;             // LBR
            4'h1: lbr_cond = q_reg;            // LBQ
            4'h2: lbr_cond = (d_reg == 8'h00); // LBZ
            4'h3: lbr_cond = df_reg;           // LBDF
            4'h9: lbr_cond = !q_reg;           // LBNQ
            4'hA: lbr_cond = (d_reg != 8'h00); // LBNZ
            4'hB: lbr_cond = !df_reg;          // LBNF
            default: lbr_cond = 1'b0;
        endcase
    end

    // Helper: long skip condition (C5..C8, CC..CF)
    logic lskp_cond;
    always_comb begin
        unique case (ir_lo)
            4'h5: lskp_cond = !q_reg;           // LSNQ
            4'h6: lskp_cond = (d_reg != 8'h00); // LSNZ
            4'h7: lskp_cond = !df_reg;          // LSNF
            4'h8: lskp_cond = 1'b1;             // LSKP
            4'hC: lskp_cond = ie_reg;           // LSIE
            4'hD: lskp_cond = q_reg;            // LSQ
            4'hE: lskp_cond = (d_reg == 8'h00); // LSZ
            4'hF: lskp_cond = df_reg;           // LSDF
            default: lskp_cond = 1'b0;
        endcase
    end

    // ALU combinational helper
    logic [8:0] alu_sum;
    always_comb begin
        alu_sum = 9'd0;
        unique case (ir_reg)
            8'hF4: alu_sum = {1'b0, r_x_data} + {1'b0, d_reg};               // ADD
            8'hFC: alu_sum = {1'b0, d_reg} + {1'b0, din_i};                  // ADI
            8'h74: alu_sum = {1'b0, din_i} + {1'b0, d_reg} + {8'd0, df_reg}; // ADC
            8'h7C: alu_sum = {1'b0, d_reg} + {1'b0, din_i} + {8'd0, df_reg}; // ADCI
            8'hF5: alu_sum = {1'b0, din_i} + {1'b0, ~d_reg} + 9'd1;          // SD: M - D
            8'hFD: alu_sum = {1'b0, din_i} + {1'b0, ~d_reg} + 9'd1;          // SDI: imm - D
            8'h75: alu_sum = {1'b0, din_i} + {1'b0, ~d_reg} + {8'd0, df_reg};// SDB: M - D - ~DF
            8'h7D: alu_sum = {1'b0, din_i} + {1'b0, ~d_reg} + {8'd0, df_reg};// SDBI: imm - D - ~DF
            8'hF7: alu_sum = {1'b0, d_reg} + {1'b0, ~din_i} + 9'd1;          // SM: D - M
            8'hFF: alu_sum = {1'b0, d_reg} + {1'b0, ~din_i} + 9'd1;          // SMI: D - imm
            8'h77: alu_sum = {1'b0, d_reg} + {1'b0, ~din_i} + {8'd0, df_reg};// SMB: D - M - ~DF
            8'h7F: alu_sum = {1'b0, d_reg} + {1'b0, ~din_i} + {8'd0, df_reg};// SMBI: D - imm - ~DF
            default: alu_sum = 9'd0;
        endcase
    end

    // Alias to keep alu_sum readable (always uses din_i on memory read)
    logic [7:0] r_x_data;
    assign r_x_data = din_i;

    // Bus outputs (combinational from current state/IR)
    always_comb begin
        addr_o  = r[p_reg];
        dout_o  = 8'h00;
        mrd_n_o = 1'b1;
        mwr_n_o = 1'b1;
        sc_o    = SC_FETCH;
        n_o     = 3'b000;

        if (mode_load) begin
            sc_o   = SC_DMA;
            addr_o = r[0];
            if (!dma_in_n_i) begin
                dout_o  = din_i;
                mwr_n_o = 1'b0;
            end
        end else if (mode_run) begin
            unique case (state)
                ST_FETCH: begin
                    sc_o    = SC_FETCH;
                    addr_o  = r[p_reg];
                    mrd_n_o = 1'b0;
                end

                ST_EXEC: begin
                    sc_o = SC_EXEC;
                    unique case (ir_hi)
                        4'h0: begin
                            if (ir_lo != 4'h0) begin
                                addr_o  = r[ir_lo];
                                mrd_n_o = 1'b0;
                            end
                        end
                        4'h3: begin
                            addr_o  = r[p_reg];
                            mrd_n_o = 1'b0;
                        end
                        4'h4: begin
                            addr_o  = r[ir_lo];
                            mrd_n_o = 1'b0;
                        end
                        4'h5: begin
                            addr_o  = r[ir_lo];
                            dout_o  = d_reg;
                            mwr_n_o = 1'b0;
                        end
                        4'h6: begin
                            if (ir_lo >= 4'h1 && ir_lo <= 4'h7) begin
                                addr_o  = r[x_reg];
                                mrd_n_o = 1'b0;
                                n_o     = ir_lo[2:0];
                            end else if (ir_lo >= 4'h9) begin
                                addr_o  = r[x_reg];
                                mwr_n_o = 1'b0;
                                n_o     = ir_lo[2:0];
                            end
                        end
                        4'h7: begin
                            unique case (ir_lo)
                                4'h0, 4'h1, 4'h2, 4'h4, 4'h5, 4'h7: begin
                                    addr_o  = r[x_reg];
                                    mrd_n_o = 1'b0;
                                end
                                4'h3: begin
                                    addr_o  = r[x_reg];
                                    dout_o  = d_reg;
                                    mwr_n_o = 1'b0;
                                end
                                4'h8: begin
                                    addr_o  = r[x_reg];
                                    dout_o  = t_reg;
                                    mwr_n_o = 1'b0;
                                end
                                4'h9: begin
                                    addr_o  = r[2];
                                    dout_o  = {x_reg, p_reg};
                                    mwr_n_o = 1'b0;
                                end
                                4'hC, 4'hD, 4'hF: begin
                                    addr_o  = r[p_reg];
                                    mrd_n_o = 1'b0;
                                end
                                default: ;
                            endcase
                        end
                        4'hC: begin
                            if (ir_lo <= 4'h3 || (ir_lo >= 4'h9 && ir_lo <= 4'hB)) begin
                                addr_o  = r[p_reg];
                                mrd_n_o = 1'b0;
                            end
                        end
                        4'hF: begin
                            if (ir_lo <= 4'h5 || ir_lo == 4'h7) begin
                                addr_o  = r[x_reg];
                                mrd_n_o = 1'b0;
                            end else if (ir_lo >= 4'h8 && ir_lo != 4'hE) begin
                                addr_o  = r[p_reg];
                                mrd_n_o = 1'b0;
                            end
                        end
                        default: ;
                    endcase
                end

                ST_MEM2: begin
                    sc_o    = SC_EXEC;
                    addr_o  = r[p_reg];
                    mrd_n_o = 1'b0;
                end

                ST_DMA: begin
                    sc_o   = SC_DMA;
                    addr_o = r[0];
                    if (!dma_in_n_i) begin
                        dout_o  = din_i;
                        mwr_n_o = 1'b0;
                    end else if (!dma_out_n_i) begin
                        mrd_n_o = 1'b0;
                    end
                end

                ST_INT: begin
                    sc_o = SC_INT;
                end

                ST_IDLE: begin
                    sc_o = SC_EXEC;
                end

                default: ;
            endcase
        end
    end

    integer i;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state          <= ST_FETCH;
            for (i = 0; i < 16; i = i + 1) begin
                r[i] <= 16'h0000;
            end
            d_reg          <= 8'h00;
            df_reg         <= 1'b0;
            x_reg          <= 4'h0;
            p_reg          <= 4'h0;
            t_reg          <= 8'h00;
            q_reg          <= 1'b0;
            ie_reg         <= 1'b1;
            ir_reg         <= 8'h00;
            hi_reg         <= 8'h00;
            idle_reg       <= 1'b0;
            instr_done_reg <= 1'b0;
        end else begin
            instr_done_reg <= 1'b0;

            if (mode_reset) begin
                // ASSUMPTION A4: soft RESET preserves R[1..15] per CDP1802 manual
                state    <= ST_FETCH;
                r[0]     <= 16'h0000;
                x_reg    <= 4'h0;
                p_reg    <= 4'h0;
                q_reg    <= 1'b0;
                ie_reg   <= 1'b1;
                ir_reg   <= 8'h00;
                idle_reg <= 1'b0;
            end else if (mode_load) begin
                state    <= ST_FETCH;
                idle_reg <= 1'b0;
                if (!dma_in_n_i) begin
                    r[0] <= r[0] + 16'd1;
                end
            end else if (mode_pause) begin
                // Hold state
            end else begin
                // RUN mode
                unique case (state)
                    ST_FETCH: begin
                        ir_reg   <= din_i;
                        r[p_reg] <= r[p_reg] + 16'd1;
                        state    <= ST_EXEC;
                    end

                    ST_EXEC: begin
                        // Default: return to FETCH (or DMA/INT) unless 2nd operand cycle needed
                        if (ir_hi == 4'hC && (ir_lo <= 4'h3 || (ir_lo >= 4'h9 && ir_lo <= 4'hB))) begin
                            if (lbr_cond) begin
                                hi_reg   <= din_i;
                                r[p_reg] <= r[p_reg] + 16'd1;
                                state    <= ST_MEM2;
                            end else begin
                                r[p_reg]       <= r[p_reg] + 16'd2;
                                instr_done_reg <= 1'b1;
                                state          <= (!dma_in_n_i || !dma_out_n_i) ? ST_DMA :
                                                  (!int_n_i && ie_reg)          ? ST_INT : ST_FETCH;
                            end
                        end else begin
                            // Execute single-cycle instruction body
                            unique case (ir_hi)
                                4'h0: begin
                                    if (ir_lo == 4'h0) begin
                                        idle_reg <= 1'b1; // IDL
                                    end else begin
                                        d_reg <= din_i;   // LDN N
                                    end
                                end
                                4'h1: r[ir_lo] <= r[ir_lo] + 16'd1; // INC N
                                4'h2: r[ir_lo] <= r[ir_lo] - 16'd1; // DEC N
                                4'h3: begin
                                    if (sbr_cond) begin
                                        r[p_reg][7:0] <= din_i;
                                    end else begin
                                        r[p_reg] <= r[p_reg] + 16'd1;
                                    end
                                end
                                4'h4: begin
                                    d_reg    <= din_i;              // LDA N
                                    r[ir_lo] <= r[ir_lo] + 16'd1;
                                end
                                4'h5: ; // STR N (handled on bus)
                                4'h6: begin
                                    if (ir_lo == 4'h0) begin
                                        r[x_reg] <= r[x_reg] + 16'd1; // IRX
                                    end else if (ir_lo <= 4'h7) begin
                                        r[x_reg] <= r[x_reg] + 16'd1; // OUT N
                                    end else if (ir_lo >= 4'h9) begin
                                        d_reg <= din_i;               // INP N
                                    end
                                    // 68h: NOP (ASSUMPTION A3)
                                end
                                4'h7: begin
                                    unique case (ir_lo)
                                        4'h0: begin // RET
                                            x_reg    <= din_i[7:4];
                                            p_reg    <= din_i[3:0];
                                            r[x_reg] <= r[x_reg] + 16'd1;
                                            ie_reg   <= 1'b1;
                                        end
                                        4'h1: begin // DIS
                                            x_reg    <= din_i[7:4];
                                            p_reg    <= din_i[3:0];
                                            r[x_reg] <= r[x_reg] + 16'd1;
                                            ie_reg   <= 1'b0;
                                        end
                                        4'h2: begin // LDXA
                                            d_reg    <= din_i;
                                            r[x_reg] <= r[x_reg] + 16'd1;
                                        end
                                        4'h3: r[x_reg] <= r[x_reg] - 16'd1; // STXD
                                        4'h4, 4'h5, 4'h7: begin // ADC, SDB, SMB
                                            {df_reg, d_reg} <= alu_sum;
                                        end
                                        4'h6: begin // SHRC / RSHR
                                            df_reg <= d_reg[0];
                                            d_reg  <= {df_reg, d_reg[7:1]};
                                        end
                                        4'h8: ; // SAV (handled on bus)
                                        4'h9: begin // MARK
                                            t_reg <= {x_reg, p_reg};
                                            x_reg <= p_reg;
                                            r[2]  <= r[2] - 16'd1;
                                        end
                                        4'hA: q_reg <= 1'b0; // REQ
                                        4'hB: q_reg <= 1'b1; // SEQ
                                        4'hC, 4'hD, 4'hF: begin // ADCI, SDBI, SMBI
                                            {df_reg, d_reg} <= alu_sum;
                                            r[p_reg]        <= r[p_reg] + 16'd1;
                                        end
                                        4'hE: begin // SHLC / RSHL
                                            df_reg <= d_reg[7];
                                            d_reg  <= {d_reg[6:0], df_reg};
                                        end
                                        default: ;
                                    endcase
                                end
                                4'h8: d_reg <= r[ir_lo][7:0];  // GLO N
                                4'h9: d_reg <= r[ir_lo][15:8]; // GHI N
                                4'hA: r[ir_lo][7:0]  <= d_reg; // PLO N
                                4'hB: r[ir_lo][15:8] <= d_reg; // PHI N
                                4'hC: begin
                                    if (ir_lo == 4'h4) begin
                                        // NOP
                                    end else if (lskp_cond) begin
                                        r[p_reg] <= r[p_reg] + 16'd2;
                                    end
                                end
                                4'hD: p_reg <= ir_lo; // SEP N
                                4'hE: x_reg <= ir_lo; // SEX N
                                4'hF: begin
                                    unique case (ir_lo)
                                        4'h0: d_reg <= din_i;            // LDX
                                        4'h1: d_reg <= d_reg | din_i;    // OR
                                        4'h2: d_reg <= d_reg & din_i;    // AND
                                        4'h3: d_reg <= d_reg ^ din_i;    // XOR
                                        4'h4, 4'h5, 4'h7: begin          // ADD, SD, SM
                                            {df_reg, d_reg} <= alu_sum;
                                        end
                                        4'h6: begin                      // SHR
                                            df_reg <= d_reg[0];
                                            d_reg  <= {1'b0, d_reg[7:1]};
                                        end
                                        4'h8: begin                      // LDI
                                            d_reg    <= din_i;
                                            r[p_reg] <= r[p_reg] + 16'd1;
                                        end
                                        4'h9: begin                      // ORI
                                            d_reg    <= d_reg | din_i;
                                            r[p_reg] <= r[p_reg] + 16'd1;
                                        end
                                        4'hA: begin                      // ANI
                                            d_reg    <= d_reg & din_i;
                                            r[p_reg] <= r[p_reg] + 16'd1;
                                        end
                                        4'hB: begin                      // XRI
                                            d_reg    <= d_reg ^ din_i;
                                            r[p_reg] <= r[p_reg] + 16'd1;
                                        end
                                        4'hC, 4'hD, 4'hF: begin          // ADI, SDI, SMI
                                            {df_reg, d_reg} <= alu_sum;
                                            r[p_reg]        <= r[p_reg] + 16'd1;
                                        end
                                        4'hE: begin                      // SHL
                                            df_reg <= d_reg[7];
                                            d_reg  <= {d_reg[6:0], 1'b0};
                                        end
                                        default: ;
                                    endcase
                                end
                                default: ;
                            endcase

                            instr_done_reg <= 1'b1;
                            if (ir_reg == 8'h00) begin
                                state <= (!dma_in_n_i || !dma_out_n_i) ? ST_DMA :
                                         (!int_n_i && ie_reg)          ? ST_INT : ST_IDLE;
                            end else begin
                                state <= (!dma_in_n_i || !dma_out_n_i) ? ST_DMA :
                                         (!int_n_i && ie_reg)          ? ST_INT : ST_FETCH;
                            end
                        end
                    end

                    ST_MEM2: begin
                        r[p_reg]       <= {hi_reg, din_i};
                        instr_done_reg <= 1'b1;
                        state          <= (!dma_in_n_i || !dma_out_n_i) ? ST_DMA :
                                          (!int_n_i && ie_reg)          ? ST_INT : ST_FETCH;
                    end

                    ST_IDLE: begin
                        if (!dma_in_n_i || !dma_out_n_i) begin
                            state <= ST_DMA;
                        end else if (!int_n_i && ie_reg) begin
                            idle_reg <= 1'b0;
                            state    <= ST_INT;
                        end
                    end

                    ST_DMA: begin
                        r[0] <= r[0] + 16'd1;
                        if (!dma_in_n_i || !dma_out_n_i) begin
                            // Stay in DMA while request stays asserted on next cycle if desired;
                            // returning via arbitration allows clean single-cycle DMA handshakes.
                            state <= idle_reg ? ST_IDLE : ST_FETCH;
                        end else begin
                            state <= idle_reg ? ST_IDLE :
                                     (!int_n_i && ie_reg) ? ST_INT : ST_FETCH;
                        end
                    end

                    ST_INT: begin
                        t_reg    <= {x_reg, p_reg};
                        p_reg    <= 4'h1;
                        x_reg    <= 4'h2;
                        ie_reg   <= 1'b0;
                        idle_reg <= 1'b0;
                        state    <= ST_FETCH;
                    end

                    default: state <= ST_FETCH;
                endcase
            end
        end
    end

    assign q_o              = q_reg;
    assign dbg_d_o          = d_reg;
    assign dbg_df_o         = df_reg;
    assign dbg_x_o          = x_reg;
    assign dbg_p_o          = p_reg;
    assign dbg_t_o          = t_reg;
    assign dbg_ie_o         = ie_reg;
    assign dbg_rp_o         = r[p_reg];
    assign dbg_r0_o         = r[0];
    assign dbg_idle_o       = idle_reg;
    assign dbg_instr_done_o = instr_done_reg;

`ifdef FORMAL
    `include "rca_1802_props.sv"
`endif

endmodule
