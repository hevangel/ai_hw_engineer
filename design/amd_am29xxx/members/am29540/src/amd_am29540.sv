// amd_am29540.sv — AMD Am29540 Programmable FFT Address Sequencer
//
// Functional contract: AMD Am29540 datasheet (Order # 03567C, 1985 Bipolar
// Microprocessor Logic and Interface Data Book pp. 7-69..7-96; Order # 03567D,
// 1986 Array Processing & DSP Handbook).
//
// See spec/spec.md for the full assumption ledger covering:
// - CONST1.S (AS=11) [14:0] inversion preserving A15
// - Non-standard odd/minimal TL handling in Radix-4 and RVI
// - RVI sticky counter-mode tracking on AS=12..15 access

`default_nettype none

module amd_am29540 (
    input  wire        cp_i,
    input  wire        i1_i,
    input  wire        i0_i,
    input  wire [3:0]  tl_i,
    input  wire        tsel_n_i,
    input  wire        tstrb_n_i,
    input  wire        radix4_n2_i,
    input  wire        psd_n_i,
    input  wire        dit_ndif_i,
    input  wire        sel_n_i,
    input  wire        strb_n_i,
    input  wire [3:0]  as_i,
    input  wire        oe_i,       // active-LOW 3-state enable (HIGH -> A undriven)
    input  wire [15:0] a_i,        // offset bus sampled on RESET/LOAD (I1,I0 = 2'b10)
    output logic [15:0] a_o,
    output logic        a_oe_o,
    output logic        it_comp_o,
    output logic        fft_comp_o,
    output logic        even_odd_o
);

    // ------------------------------------------------------------------
    // Transparent configuration latches (TSEL#/TSTRB# and SEL#/STRB#)
    // ------------------------------------------------------------------
    logic [3:0] tl_q;
    logic       radix4_q;
    logic       psd_q;
    logic       dit_q;

    wire tl_en   = (~tsel_n_i) & (~tstrb_n_i);
    wire mode_en = (~sel_n_i)  & (~strb_n_i);

    always_latch begin
        if (tl_en) begin
            tl_q = tl_i;
        end
    end

    always_latch begin
        if (mode_en) begin
            radix4_q = radix4_n2_i;
            psd_q    = psd_n_i;
            dit_q    = dit_ndif_i;
        end
    end

    // ------------------------------------------------------------------
    // Clocked butterfly counters, offset register, and RVI mode tracker
    // ------------------------------------------------------------------
    logic [3:0]  col_q;
    logic [14:0] row_q;
    logic [15:0] offset_q;
    logic        rvi_sticky_q;

    // Transform size parameters derived from latched TL & mode
    logic [4:0] m_bits;      // 1..16 (N = 2^m_bits)
    logic [3:0] m4_stages;   // 1..8  (Radix-4 stages)
    logic [4:0] eff_m;       // Active data address width (m_bits in R2, 2*m4_stages in R4)
    logic [3:0] last_col;    // Last valid column index
    logic [14:0] n_rows_m1;  // Maximum valid row index (N/2 - 1 or N/4 - 1)
    logic [15:0] n_rows_full;

    always_comb begin
        m_bits    = {1'b0, tl_q} + 5'd1;
        // ASSUMPTION: Legal Radix-4 uses odd TL (even m_bits); odd TL >= 2 uses m_bits/2 stages; TL=0 uses 1 stage.
        m4_stages = (m_bits >= 5'd2) ? m_bits[4:1] : 4'd1;
        eff_m     = radix4_q ? {m4_stages, 1'b0} : m_bits;
        last_col  = radix4_q ? (m4_stages - 4'd1) : tl_q;

        if (radix4_q) begin
            n_rows_full = 16'd1 << ({1'b0, m4_stages, 1'b0} - 6'd2);
        end else begin
            n_rows_full = 16'd1 << (m_bits - 5'd1);
        end
        n_rows_m1 = n_rows_full[14:0] - 15'd1;
    end

    // RVI detection (Radix-2 only; ASSUMPTION ledger item 3)
    wire as_is_rvi  = (as_i[3:2] == 2'b11);
    wire rvi_active = (~radix4_q) & (rvi_sticky_q | as_is_rvi);

    // ------------------------------------------------------------------
    // Combinational helpers: bit/digit insertion & reversal & Bergland Table 3-1
    // ------------------------------------------------------------------
    function automatic logic [15:0] insert_bit(
        input logic [14:0] row_v,
        input logic [3:0]  pos_v,
        input logic        q_v
    );
        logic [15:0] lo_m;
        lo_m = (16'd1 << pos_v) - 16'd1;
        insert_bit = ({row_v, 1'b0} & ~({lo_m[14:0], 1'b1}))
                   | ({15'd0, q_v} << pos_v)
                   | ({1'b0, row_v} & lo_m);
    endfunction

    function automatic logic [15:0] insert_2bits(
        input logic [13:0] row_v,
        input logic [2:0]  pos2_v,
        input logic [1:0]  q_v
    );
        logic [3:0]  p2;
        logic [15:0] lo_m;
        p2   = {pos2_v, 1'b0};
        lo_m = (16'd1 << p2) - 16'd1;
        insert_2bits = ({row_v, 2'b00} & ~({lo_m[13:0], 2'b11}))
                     | ({14'd0, q_v} << p2)
                     | ({2'b00, row_v} & lo_m);
    endfunction

    function automatic logic [14:0] bitrev15(
        input logic [14:0] val,
        input logic [3:0]  width
    );
        logic [14:0] rev_all;
        integer b;
        rev_all = 15'd0;
        for (b = 0; b < 15; b = b + 1) begin
            rev_all[b] = val[14 - b];
        end
        bitrev15 = rev_all >> (4'd15 - width);
    endfunction

    function automatic logic [15:0] digitrev4_8(
        input logic [15:0] val,
        input logic [3:0]  width4
    );
        logic [15:0] drev_all;
        integer d;
        drev_all = 16'd0;
        for (d = 0; d < 8; d = d + 1) begin
            drev_all[(2*d) +: 2] = val[(2*(7 - d)) +: 2];
        end
        digitrev4_8 = drev_all >> (5'd16 - {1'b0, width4, 1'b0});
    endfunction

    function automatic logic [14:0] bergland_t31(
        input logic [3:0]  w_v,
        input logic [14:0] idx_v
    );
        logic [14:0] idx_top;
        logic        seen_one;
        logic [15:0] val;
        logic [4:0]  cur_w;
        logic [3:0]  lead_z;
        logic        bit_i;
        integer      s;
        idx_top  = idx_v << (4'd15 - w_v);
        seen_one = 1'b0;
        val      = 16'd0;
        cur_w    = 5'd0;
        lead_z   = 4'd0;
        for (s = 0; s < 15; s = s + 1) begin
            if (s < {28'd0, w_v}) begin
                bit_i = idx_top[14 - s];
                if (!seen_one) begin
                    if (bit_i) begin
                        seen_one = 1'b1;
                        cur_w    = 5'd1;
                        val      = 16'd1;
                    end else begin
                        lead_z = lead_z + 4'd1;
                    end
                end else begin
                    cur_w = cur_w + 5'd1;
                    if (bit_i) begin
                        val = (16'd1 << cur_w) - val;
                    end
                end
            end
        end
        if (w_v == 4'd0 || idx_v == 15'd0) begin
            bergland_t31 = 15'd0;
        end else begin
            bergland_t31 = val[14:0] << lead_z;
        end
    endfunction

    // ------------------------------------------------------------------
    // Effective stage/row view (clipped to current TL/mode bounds)
    // ------------------------------------------------------------------
    logic [3:0]  col_eff;
    logic [14:0] row_eff;

    always_comb begin
        col_eff = (col_q <= last_col) ? col_q : last_col;
        row_eff = row_q & n_rows_m1;
    end

    // ------------------------------------------------------------------
    // RVI schedule and addresses (shared between output MUX and COUNT step)
    // ------------------------------------------------------------------
    logic [3:0]  rvi_c;
    logic [3:0]  rvi_g_bits;
    logic [15:0] rvi_g_full;
    logic [14:0] rvi_g_mask;
    logic [14:0] rvi_g;
    logic [14:0] rvi_p;
    logic        rvi_knz;
    logic [15:0] rvi_base;
    logic [15:0] rvi_stride;
    logic [15:0] rvi_addr_raw;
    logic [14:0] rvi_k;
    logic [15:0] rvi_next_row;

    always_comb begin
        // Forward RVI uses DIT=1 (c ascends 0..m-1); Inverse RVI uses DIF (c descends m-1..0)
        rvi_c = dit_q ? col_eff : (last_col - col_eff);
        if (m_bits <= 5'd1) begin
            rvi_g_bits   = 4'd0;
            rvi_g_full   = 16'd1;
            rvi_g_mask   = 15'd0;
            rvi_g        = 15'd0;
            rvi_p        = 15'd0;
            rvi_knz      = 1'b0;
            rvi_base     = {1'b0, row_eff};
            rvi_stride   = 16'd1;
            rvi_k        = 15'd0;
            rvi_next_row = 16'd1;
        end else if (rvi_c == 4'd0) begin
            rvi_g_bits   = last_col; // m - 1
            rvi_g_full   = n_rows_full; // N/2
            rvi_g_mask   = n_rows_m1;
            rvi_g        = row_eff;
            rvi_p        = 15'd0;
            rvi_knz      = 1'b0;
            rvi_base     = {1'b0, row_eff};
            rvi_stride   = n_rows_full;
            rvi_k        = 15'd0;
            rvi_next_row = {1'b0, row_eff} + 16'd1;
        end else begin
            rvi_g_bits = last_col - rvi_c; // m - 1 - c
            rvi_g_full = 16'd1 << rvi_g_bits;
            rvi_g_mask = rvi_g_full[14:0] - 15'd1;
            rvi_g      = row_eff & rvi_g_mask;
            rvi_p      = row_eff >> rvi_g_bits;
            rvi_base   = {1'b0, rvi_g} + ({1'b0, rvi_p} << (m_bits - {1'b0, rvi_c}));
            rvi_stride = rvi_g_full;
            if (rvi_p < 15'd2) begin
                rvi_knz      = 1'b0;
                rvi_k        = 15'd0;
                rvi_next_row = {1'b0, row_eff} + 16'd1;
            end else begin
                rvi_knz      = 1'b1;
                rvi_k        = bergland_t31(rvi_c - 4'd1, rvi_p >> 1) << rvi_g_bits;
                if (rvi_g == rvi_g_mask) begin
                    rvi_next_row = {1'b0, row_eff} + 16'd1 + rvi_g_full;
                end else begin
                    rvi_next_row = {1'b0, row_eff} + 16'd1;
                end
            end
        end

        if (rvi_knz) begin
            case (as_i[1:0])
                2'd0: rvi_addr_raw = rvi_base;
                2'd1: rvi_addr_raw = rvi_base + rvi_stride;
                2'd2: rvi_addr_raw = rvi_base + {rvi_stride[14:0], 1'b0};
                2'd3: rvi_addr_raw = rvi_base + {rvi_stride[14:0], 1'b0} + rvi_stride;
            endcase
        end else begin
            // ASSUMPTION: AS=14..15 mirror AS=12..13 on 2-operand (KZ) steps
            rvi_addr_raw = as_i[0] ? (rvi_base + rvi_stride) : rvi_base;
        end
    end

    // ------------------------------------------------------------------
    // Complex R2 / R4 Address and Twiddle Generators
    // ------------------------------------------------------------------
    logic [3:0]  p_r2_bit;
    logic [2:0]  p_r4_dig;
    logic [15:0] adr_raw;
    logic [15:0] alt_adr_raw;
    logic [15:0] const1_raw;
    logic [15:0] const_sel_raw;
    logic [14:0] k_r2_base;
    logic [15:0] k_r4_base;
    logic [15:0] k_r4_scaled;
    logic [15:0] data_mask;
    logic [15:0] adr_masked;
    logic [15:0] alt_masked;
    logic [15:0] rvi_masked;

    always_comb begin
        p_r2_bit      = 4'd0;
        p_r4_dig      = 3'd0;
        adr_raw       = 16'd0;
        alt_adr_raw   = 16'd0;
        const1_raw    = 16'd0;
        const_sel_raw = 16'd0;
        k_r2_base     = 15'd0;
        k_r4_base     = 16'd0;
        k_r4_scaled   = 16'd0;

        // Active data bit mask covering [eff_m - 1 : 0]
        data_mask = (eff_m >= 5'd16) ? 16'hFFFF : ((16'd1 << eff_m) - 16'd1);

        // 1) ADR1..4 (AS = 0..3) & ALT.ADR1..4 (AS = 4..7)
        if (!radix4_q) begin
            p_r2_bit    = psd_q ? (last_col - col_eff) : col_eff;
            // ASSUMPTION: AS=2..3 mirror AS=0..1 in Radix-2 mode
            adr_raw     = insert_bit(row_eff, p_r2_bit, as_i[0]);
            alt_adr_raw = ({1'b0, row_eff} | ({15'd0, as_i[0]} << last_col));
        end else begin
            p_r4_dig    = psd_q ? (last_col[2:0] - col_eff[2:0]) : col_eff[2:0];
            adr_raw     = insert_2bits(row_eff[13:0], p_r4_dig, as_i[1:0]);
            alt_adr_raw = ({1'b0, row_eff} | ({14'd0, as_i[1:0]} << {last_col[2:0], 1'b0}));
        end

        // Apply base offset ONLY to upper unused address bits [15:eff_m]
        adr_masked = (offset_q & ~data_mask) | (adr_raw & data_mask);
        alt_masked = (offset_q & ~data_mask) | (alt_adr_raw & data_mask);
        rvi_masked = (offset_q & ~data_mask) | (rvi_addr_raw & data_mask);

        // 2) CONST1..3 (AS = 8..10) & CONST1.S (AS = 11)

        if (!radix4_q) begin
            if (rvi_active) begin
                k_r2_base = rvi_k;
            end else if (m_bits > 5'd1) begin
                case ({dit_q, psd_q})
                    2'b01: k_r2_base = (row_eff << col_eff) & n_rows_m1;
                    2'b00: k_r2_base = bitrev15(row_eff >> col_eff, last_col - col_eff) << col_eff;
                    2'b10: k_r2_base = (row_eff & ((15'd1 << col_eff) - 15'd1)) << (last_col - col_eff);
                    2'b11: k_r2_base = bitrev15(row_eff >> (last_col - col_eff), col_eff) << (last_col - col_eff);
                endcase
            end
            const1_raw    = {1'b0, k_r2_base} << (5'd16 - m_bits);
            const_sel_raw = const1_raw; // R2 uses CONST1 for all AS=8..10
        end else begin
            if (m4_stages > 4'd1) begin
                case ({dit_q, psd_q})
                    2'b01: k_r4_base = ({1'b0, row_eff} << {col_eff[2:0], 1'b0}) & {1'b0, n_rows_m1};
                    2'b00: k_r4_base = digitrev4_8({1'b0, row_eff} >> {col_eff[2:0], 1'b0}, (m4_stages - 4'd1) - col_eff) << {col_eff[2:0], 1'b0};
                    2'b10: k_r4_base = ({1'b0, row_eff} & ((16'd1 << {col_eff[2:0], 1'b0}) - 16'd1)) << {(last_col[2:0] - col_eff[2:0]), 1'b0};
                    2'b11: k_r4_base = digitrev4_8({1'b0, row_eff} >> {(last_col[2:0] - col_eff[2:0]), 1'b0}, col_eff) << {(last_col[2:0] - col_eff[2:0]), 1'b0};
                endcase
            end
            const1_raw = k_r4_base << (5'd16 - eff_m);
            case (as_i[1:0])
                2'd0: k_r4_scaled = k_r4_base;
                2'd1: k_r4_scaled = {k_r4_base[14:0], 1'b0};
                2'd2: k_r4_scaled = {k_r4_base[14:0], 1'b0} + k_r4_base;
                2'd3: k_r4_scaled = k_r4_base;
            endcase
            const_sel_raw = k_r4_scaled << (5'd16 - eff_m);
        end

        // Output Address Multiplexer
        case (as_i[3:2])
            2'b00: a_o = adr_masked;
            2'b01: a_o = alt_masked;
            2'b10: begin
                if (as_i[1:0] == 2'b11) begin
                    // CONST1.S: inverted CONST1[14:0], A15 preserved
                    a_o = {const1_raw[15], ~const1_raw[14:0]};
                end else begin
                    a_o = const_sel_raw;
                end
            end
            2'b11: a_o = rvi_masked;
        endcase
    end

    // ------------------------------------------------------------------
    // Flag Outputs and Next-Row Logic
    // ------------------------------------------------------------------
    logic [15:0] next_row_val;
    logic        row_at_last;

    always_comb begin
        next_row_val = rvi_active ? rvi_next_row : ({1'b0, row_eff} + 16'd1);
        row_at_last  = (next_row_val >= n_rows_full);

        a_oe_o     = ~oe_i;
        it_comp_o  = row_at_last;
        fft_comp_o = row_at_last & (col_eff == last_col);
        even_odd_o = as_is_rvi ? rvi_knz : (last_col[0] == col_eff[0]);
    end

    // ------------------------------------------------------------------
    // Instruction Execution on posedge cp_i
    // ------------------------------------------------------------------
    always_ff @(posedge cp_i) begin
        case ({i1_i, i0_i})
            2'b00: begin
                // HOLD
            end
            2'b01: begin
                // RESET
                col_q        <= 4'd0;
                row_q        <= 15'd0;
                offset_q     <= 16'h0000;
                rvi_sticky_q <= 1'b0;
            end
            2'b10: begin
                // RESET/LOAD
                col_q        <= 4'd0;
                row_q        <= 15'd0;
                offset_q     <= a_i;
                rvi_sticky_q <= 1'b0;
            end
            2'b11: begin
                // COUNT
                if (as_is_rvi && !radix4_q) begin
                    rvi_sticky_q <= 1'b1;
                end
                if (row_at_last) begin
                    row_q <= 15'd0;
                    if (col_eff == last_col) begin
                        col_q <= 4'd0;
                    end else begin
                        col_q <= col_eff + 4'd1;
                    end
                end else begin
                    row_q <= next_row_val[14:0];
                end
            end
        endcase
    end

`ifdef FORMAL
    `include "amd_am29540_props.sv"
`endif

endmodule

`default_nettype wire
