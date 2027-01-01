package dec_cmctl_pkg;

    // CMCTL register window: 0x20080100..0x20080144
    localparam logic [29:0] CMCTL_BASE_ADDR   = 30'h2008_0100;
    localparam int          CMCTL_MAX_BANKS   = 16;

    // CMCNF0..15 (offsets 0x00..0x3C) — verified on host SIMH /usr/bin/vax V3.8-1 KA655
    localparam logic [31:0] CMCNF_RW_MASK     = 32'h9FF0_0000;
    localparam int          CMCNF_ENB_BIT     = 31;
    localparam int          CMCNF_SIZ_REQ_BIT = 5;

    // CMERR (offset 0x40) — W1C error register
    localparam logic [7:0]  CMCTL_OFF_CMERR   = 8'h40;
    localparam int          CMERR_RDS_BIT     = 31;
    localparam int          CMERR_FRQ_BIT     = 30;
    localparam int          CMERR_CRD_BIT     = 29;
    localparam int          CMERR_PG_LSB      = 9;
    localparam int          CMERR_PG_MSB      = 28;

    // CMCSR (offset 0x44) — verified on host SIMH /usr/bin/vax V3.8-1 KA655
    localparam logic [7:0]  CMCTL_OFF_CMCSR   = 8'h44;
    localparam logic [31:0] CMCSR_RW_MASK     = 32'h0000_36FF;
    localparam int          CMCSR_CRD_IE_BIT  = 13;
    localparam int          CMCSR_DIAG_EN_BIT = 12;
    localparam int          CMCSR_DIAG_CHK_LSB = 0;
    localparam int          CMCSR_DIAG_CHK_MSB = 6;

    // Standard systematic Hamming(38,32) + overall parity = 39-bit SEC-DED positions
    // Positions 1,2,4,8,16,32 hold check bits c[0..5]; remaining 32 hold data bits d[0..31].
    function automatic logic [5:0] ecc_data_pos(input int idx);
        case (idx)
            0:  ecc_data_pos = 6'd3;
            1:  ecc_data_pos = 6'd5;
            2:  ecc_data_pos = 6'd6;
            3:  ecc_data_pos = 6'd7;
            4:  ecc_data_pos = 6'd9;
            5:  ecc_data_pos = 6'd10;
            6:  ecc_data_pos = 6'd11;
            7:  ecc_data_pos = 6'd12;
            8:  ecc_data_pos = 6'd13;
            9:  ecc_data_pos = 6'd14;
            10: ecc_data_pos = 6'd15;
            11: ecc_data_pos = 6'd17;
            12: ecc_data_pos = 6'd18;
            13: ecc_data_pos = 6'd19;
            14: ecc_data_pos = 6'd20;
            15: ecc_data_pos = 6'd21;
            16: ecc_data_pos = 6'd22;
            17: ecc_data_pos = 6'd23;
            18: ecc_data_pos = 6'd24;
            19: ecc_data_pos = 6'd25;
            20: ecc_data_pos = 6'd26;
            21: ecc_data_pos = 6'd27;
            22: ecc_data_pos = 6'd28;
            23: ecc_data_pos = 6'd29;
            24: ecc_data_pos = 6'd30;
            25: ecc_data_pos = 6'd31;
            26: ecc_data_pos = 6'd33;
            27: ecc_data_pos = 6'd34;
            28: ecc_data_pos = 6'd35;
            29: ecc_data_pos = 6'd36;
            30: ecc_data_pos = 6'd37;
            31: ecc_data_pos = 6'd38;
            default: ecc_data_pos = 6'd0;
        endcase
    endfunction

endpackage
