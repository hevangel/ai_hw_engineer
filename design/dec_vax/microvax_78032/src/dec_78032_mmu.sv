// DEC MicroVAX 78032 (DC333) 512-byte 2-Level MMU + 8-Entry Translation Buffer
// Sources: EY-3459E-DP Ch. 4, Dobberpuhl et al. DTJ 1(2) 1986.
// Supports P0/P1 (2-level via S0), S0 (1-level physical), S1 length violation,
// 16-entry VAX K/E/S/U protection codes, M-bit update on write, TBIA/TBIS/TBCHK,
// and PROBER/PROBEW.

module dec_78032_mmu (
    input  logic        clk,
    input  logic        rst_n,

    // IPR state from CPU
    input  logic        mapen,
    input  logic [31:0] p0br,
    input  logic [21:0] p0lr,
    input  logic [31:0] p1br,
    input  logic [21:0] p1lr,
    input  logic [31:0] sbr,
    input  logic [21:0] slr,

    // Translation / maintenance command
    input  logic        cmd_valid,
    input  logic [2:0]  cmd_op,      // 0=XLATE, 1=PROBE, 2=TBIA, 3=TBIS, 4=TBCHK
    input  logic [31:0] cmd_va,
    input  logic [1:0]  cmd_mode,    // K=0, E=1, S=2, U=3
    input  logic        cmd_wr,
    output logic        cmd_done,
    output logic [29:0] res_pa,
    output logic        res_fault,
    output logic        res_is_acv,  // 1=ACV (0x20), 0=TNV (0x24)
    output logic [2:0]  res_param,   // {modify_or_write, pte_ref, length_viol}
    output logic        res_tb_hit,  // for TBCHK

    // Physical memory bus port (shared/arbitrated inside dec_78032)
    output logic        mem_req,
    output logic        mem_wr,
    output logic [29:0] mem_addr,
    output logic [31:0] mem_wdata,
    input  logic        mem_ack,
    input  logic [31:0] mem_rdata,
    input  logic        mem_err
);
    // VAX 4-bit PTE protection code evaluation (EY-3459E-DP Table 4-1)
    function automatic logic vax_prot_ok(
        input logic [3:0] prot,
        input logic [1:0] mode,
        input logic       is_wr
    );
        case (prot)
            4'd0, 4'd1: vax_prot_ok = 1'b0;                                // No access
            4'd2:       vax_prot_ok = (mode == 2'd0);                      // KW
            4'd3:       vax_prot_ok = (mode == 2'd0) && !is_wr;            // KR
            4'd4:       vax_prot_ok = 1'b1;                                // UW
            4'd5:       vax_prot_ok = (mode <= 2'd1);                      // EW
            4'd6:       vax_prot_ok = (mode == 2'd0) || ((mode == 2'd1) && !is_wr); // ERKW
            4'd7:       vax_prot_ok = (mode <= 2'd1) && !is_wr;            // ER
            4'd8:       vax_prot_ok = (mode <= 2'd2);                      // SW
            4'd9:       vax_prot_ok = (mode <= 2'd1) || ((mode == 2'd2) && !is_wr); // SREW
            4'd10:      vax_prot_ok = (mode == 2'd0) || ((mode <= 2'd2) && !is_wr); // SRKW
            4'd11:      vax_prot_ok = (mode <= 2'd2) && !is_wr;            // SR
            4'd12:      vax_prot_ok = (mode <= 2'd2) || !is_wr;            // URSW
            4'd13:      vax_prot_ok = (mode <= 2'd1) || !is_wr;            // UREW
            4'd14:      vax_prot_ok = (mode == 2'd0) || !is_wr;            // URKW
            4'd15:      vax_prot_ok = !is_wr;                              // UR
            default:    vax_prot_ok = 1'b0;
        endcase
    endfunction

    // 8-entry fully associative Translation Buffer
    logic        tb_valid [0:7];
    logic [22:0] tb_vpn   [0:7];
    logic [20:0] tb_pfn   [0:7];
    logic [3:0]  tb_prot  [0:7];
    logic        tb_m     [0:7];
    logic [2:0]  rr_ptr;

    typedef enum logic [2:0] {
        ST_IDLE     = 3'd0,
        ST_S0_PTE   = 3'd1,
        ST_PTE_RD   = 3'd2,
        ST_M_WR     = 3'd3,
        ST_DONE     = 3'd4
    } state_e;

    state_e      state;
    logic [2:0]  op_r;
    logic [31:0] va_r;
    logic [1:0]  mode_r;
    logic        wr_r;
    logic [29:0] pte_pa_r;
    logic [8:0]  pte_va_off_r;
    logic [31:0] pte_val_r;
    logic [2:0]  hit_idx_r;
    logic        was_hit_r;
    logic        _unused_mmu;

    // TB lookup combinational signals for cmd_va
    logic [22:0] cmd_vpn;
    logic        tb_hit;
    logic [2:0]  tb_hit_idx;
    logic [20:0] tb_hit_pfn;
    logic [3:0]  tb_hit_prot;
    logic        tb_hit_m;

    always_comb begin
        cmd_vpn     = cmd_va[31:9];
        tb_hit      = 1'b0;
        tb_hit_idx  = 3'd0;
        tb_hit_pfn  = 21'd0;
        tb_hit_prot = 4'd0;
        tb_hit_m    = 1'b0;
        _unused_mmu = mem_err | (|p0br[1:0]) | (|p1br[1:0]) | (|sbr[1:0]) | (|p0br[31:30]) | (|p1br[31:30]) | (|sbr[31:30]);
        for (int i = 0; i < 8; i = i + 1) begin
            if (tb_valid[i] && (tb_vpn[i] == cmd_vpn)) begin
                tb_hit      = 1'b1;
                tb_hit_idx  = i[2:0];
                tb_hit_pfn  = tb_pfn[i];
                tb_hit_prot = tb_prot[i];
                tb_hit_m    = tb_m[i];
            end
        end
    end

    // Region and length check for cmd_va
    logic [21:0] vpn_lo;
    logic        len_viol;
    logic [31:0] pte_va;
    logic        pte_va_len_viol;
    logic [29:0] s0_pte_pa_for_p01;
    logic [29:0] s0_pte_pa_direct;

    always_comb begin
        vpn_lo   = {1'b0, cmd_va[29:9]};
        len_viol = 1'b0;
        pte_va   = 32'd0;
        case (cmd_va[31:30])
            2'b00: begin
                len_viol = (vpn_lo >= p0lr);
                pte_va   = p0br + {9'd0, cmd_va[29:9], 2'b00};
            end
            2'b01: begin
                len_viol = (vpn_lo < p1lr);
                pte_va   = p1br + {9'd0, cmd_va[29:9], 2'b00};
            end
            2'b10: begin
                len_viol = (vpn_lo >= slr);
            end
            default: begin
                // S1 space always causes length violation
                len_viol = 1'b1;
            end
        endcase
        pte_va_len_viol   = (pte_va[31:30] != 2'b10) || ({1'b0, pte_va[29:9]} >= slr);
        s0_pte_pa_for_p01 = sbr[29:0] + {7'd0, pte_va[29:9], 2'b00};
        s0_pte_pa_direct  = sbr[29:0] + {7'd0, cmd_va[29:9], 2'b00};
    end

    // Memory bus drive
    always_comb begin
        mem_req   = (state == ST_S0_PTE) || (state == ST_PTE_RD) || (state == ST_M_WR);
        mem_wr    = (state == ST_M_WR);
        mem_addr  = pte_pa_r;
        mem_wdata = pte_val_r | 32'h0400_0000; // Set M bit (bit 26)
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state        <= ST_IDLE;
            cmd_done     <= 1'b0;
            res_pa       <= 30'd0;
            res_fault    <= 1'b0;
            res_is_acv   <= 1'b0;
            res_param    <= 3'd0;
            res_tb_hit   <= 1'b0;
            rr_ptr       <= 3'd0;
            op_r         <= 3'd0;
            va_r         <= 32'd0;
            mode_r       <= 2'd0;
            wr_r         <= 1'b0;
            pte_pa_r     <= 30'd0;
            pte_va_off_r <= 9'd0;
            pte_val_r    <= 32'd0;
            hit_idx_r    <= 3'd0;
            was_hit_r    <= 1'b0;
            for (int i = 0; i < 8; i = i + 1) begin
                tb_valid[i] <= 1'b0;
                tb_vpn[i]   <= 23'd0;
                tb_pfn[i]   <= 21'd0;
                tb_prot[i]  <= 4'd0;
                tb_m[i]     <= 1'b0;
            end
        end else begin
            cmd_done <= 1'b0;

            case (state)
                ST_IDLE: begin
                    if (cmd_valid) begin
                        op_r   <= cmd_op;
                        va_r   <= cmd_va;
                        mode_r <= cmd_mode;
                        wr_r   <= cmd_wr;

                        case (cmd_op)
                            3'd2: begin // TBIA
                                for (int i = 0; i < 8; i = i + 1) tb_valid[i] <= 1'b0;
                                res_fault <= 1'b0;
                                cmd_done  <= 1'b1;
                            end
                            3'd3: begin // TBIS
                                for (int i = 0; i < 8; i = i + 1) begin
                                    if (tb_valid[i] && (tb_vpn[i] == cmd_vpn)) begin
                                        tb_valid[i] <= 1'b0;
                                    end
                                end
                                res_fault <= 1'b0;
                                cmd_done  <= 1'b1;
                            end
                            3'd4: begin // TBCHK
                                res_tb_hit <= tb_hit;
                                res_fault  <= 1'b0;
                                cmd_done   <= 1'b1;
                            end
                            default: begin // XLATE (0) or PROBE (1)
                                if (!mapen) begin
                                    res_pa    <= cmd_va[29:0];
                                    res_fault <= 1'b0;
                                    cmd_done  <= 1'b1;
                                end else if (len_viol) begin
                                    res_fault  <= 1'b1;
                                    res_is_acv <= 1'b1;
                                    res_param  <= {cmd_wr, 1'b0, 1'b1};
                                    cmd_done   <= 1'b1;
                                end else if (tb_hit && (cmd_op == 3'd0)) begin
                                    if (!vax_prot_ok(tb_hit_prot, cmd_mode, cmd_wr)) begin
                                        res_fault  <= 1'b1;
                                        res_is_acv <= 1'b1;
                                        res_param  <= {cmd_wr, 1'b0, 1'b0};
                                        cmd_done   <= 1'b1;
                                    end else if (cmd_wr && !tb_hit_m) begin
                                        // Need to update M bit in memory PTE
                                        was_hit_r <= 1'b1;
                                        hit_idx_r <= tb_hit_idx;
                                        if (cmd_va[31:30] == 2'b10) begin
                                            pte_pa_r <= s0_pte_pa_direct;
                                            state    <= ST_PTE_RD;
                                        end else if (pte_va_len_viol) begin
                                            res_fault  <= 1'b1;
                                            res_is_acv <= 1'b1;
                                            res_param  <= {cmd_wr, 1'b1, 1'b1};
                                            cmd_done   <= 1'b1;
                                        end else begin
                                            pte_pa_r     <= s0_pte_pa_for_p01;
                                            pte_va_off_r <= pte_va[8:0];
                                            state        <= ST_S0_PTE;
                                        end
                                    end else begin
                                        res_pa    <= {tb_hit_pfn, cmd_va[8:0]};
                                        res_fault <= 1'b0;
                                        cmd_done  <= 1'b1;
                                    end
                                end else begin
                                    // TB miss (or PROBE always verifies live page tables)
                                    was_hit_r <= 1'b0;
                                    if (cmd_va[31:30] == 2'b10) begin
                                        pte_pa_r <= s0_pte_pa_direct;
                                        state    <= ST_PTE_RD;
                                    end else if (pte_va_len_viol) begin
                                        res_fault  <= 1'b1;
                                        res_is_acv <= 1'b1;
                                        res_param  <= {cmd_wr, 1'b1, 1'b1};
                                        cmd_done   <= 1'b1;
                                    end else begin
                                        pte_pa_r     <= s0_pte_pa_for_p01;
                                        pte_va_off_r <= pte_va[8:0];
                                        state        <= ST_S0_PTE;
                                    end
                                end
                            end
                        endcase
                    end
                end

                ST_S0_PTE: begin
                    if (mem_ack) begin
                        // S0 PTE translates P0/P1 page table page: check valid bit only (EY-3459E-DP Ch. 4)
                        if (!mem_rdata[31]) begin
                            res_fault  <= 1'b1;
                            res_is_acv <= 1'b0; // TNV
                            res_param  <= {wr_r, 1'b1, 1'b0};
                            state      <= ST_IDLE;
                            cmd_done   <= 1'b1;
                        end else begin
                            pte_pa_r <= {mem_rdata[20:0], pte_va_off_r};
                            state    <= ST_PTE_RD;
                        end
                    end
                end

                ST_PTE_RD: begin
                    if (mem_ack) begin
                        // Check protection FIRST (ACV), then Valid (TNV) per EY-3459E-DP Ch. 4
                        if (!vax_prot_ok(mem_rdata[30:27], mode_r, wr_r)) begin
                            res_fault  <= 1'b1;
                            res_is_acv <= 1'b1;
                            res_param  <= {wr_r, 1'b0, 1'b0};
                            state      <= ST_IDLE;
                            cmd_done   <= 1'b1;
                        end else if (!mem_rdata[31]) begin
                            res_fault  <= 1'b1;
                            res_is_acv <= 1'b0;
                            res_param  <= {wr_r, 1'b0, 1'b0};
                            state      <= ST_IDLE;
                            cmd_done   <= 1'b1;
                        end else if (op_r == 3'd1) begin
                            // PROBER/PROBEW does not set M bit or allocate TB
                            res_pa    <= {mem_rdata[20:0], va_r[8:0]};
                            res_fault <= 1'b0;
                            state     <= ST_IDLE;
                            cmd_done  <= 1'b1;
                        end else begin
                            pte_val_r <= mem_rdata;
                            res_pa    <= {mem_rdata[20:0], va_r[8:0]};
                            if (was_hit_r) begin
                                tb_m[hit_idx_r] <= wr_r ? 1'b1 : mem_rdata[26];
                            end else begin
                                tb_valid[rr_ptr] <= 1'b1;
                                tb_vpn[rr_ptr]   <= va_r[31:9];
                                tb_pfn[rr_ptr]   <= mem_rdata[20:0];
                                tb_prot[rr_ptr]  <= mem_rdata[30:27];
                                tb_m[rr_ptr]     <= wr_r ? 1'b1 : mem_rdata[26];
                                rr_ptr           <= rr_ptr + 3'd1;
                            end
                            if (wr_r && !mem_rdata[26]) begin
                                state <= ST_M_WR;
                            end else begin
                                res_fault <= 1'b0;
                                state     <= ST_IDLE;
                                cmd_done  <= 1'b1;
                            end
                        end
                    end
                end

                ST_M_WR: begin
                    if (mem_ack) begin
                        res_fault <= 1'b0;
                        state     <= ST_IDLE;
                        cmd_done  <= 1'b1;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

`ifdef FORMAL
    logic past_valid;
    initial past_valid = 1'b0;
    always_ff @(posedge clk) past_valid <= 1'b1;

    always_ff @(posedge clk) begin
        if (past_valid && $past(rst_n) && $past(state == ST_IDLE && cmd_valid)) begin
            // MAPEN=0 always bypasses cleanly in 1 cycle
            if ($past(cmd_op == 3'd0 && !mapen)) begin
                assert(cmd_done);
                assert(!res_fault);
                assert(res_pa == $past(cmd_va[29:0]));
            end
            // S1 space always faults ACV with length violation bit set
            if ($past(cmd_op == 3'd0 && mapen && cmd_va[31:30] == 2'b11)) begin
                assert(cmd_done);
                assert(res_fault);
                assert(res_is_acv);
                assert(res_param[0]);
            end
            // TBIA invalidates all 8 entries
            if ($past(cmd_op == 3'd2)) begin
                assert(!tb_valid[0] && !tb_valid[1] && !tb_valid[2] && !tb_valid[3] &&
                       !tb_valid[4] && !tb_valid[5] && !tb_valid[6] && !tb_valid[7]);
            end
        end
        // Protection table invariants
        assert(!vax_prot_ok(4'd0, mode_r, wr_r));
        assert(!vax_prot_ok(4'd1, mode_r, wr_r));
        assert(vax_prot_ok(4'd4, mode_r, wr_r));
        if (mode_r != 2'd0) assert(!vax_prot_ok(4'd2, mode_r, wr_r));
    end
`endif

endmodule
