package dec_ssc_pkg;

    // Default physical base address (KA655 / MicroVAX 3500-3900)
    localparam logic [31:0] SSC_BASE_RST     = 32'h2014_0000;
    localparam logic [31:0] SSC_SSCBR_MASK   = 32'h3FFF_FC00;

    // SSCCR reset and write masks (verified on SIMH /usr/bin/vax V3.8-1 KA655)
    localparam logic [31:0] SSC_SSCCR_RST     = 32'h8000_0000;
    localparam logic [31:0] SSC_SSCCR_RW_MASK = 32'h0BF7_F777;
    localparam int          SSC_SSCCR_BTL_BIT = 31;

    // CDAL bus timeout & LED masks
    localparam logic [31:0] SSC_BTO_RW_MASK  = 32'h00FF_FFFF;
    localparam int          SSC_BTO_BTO_BIT  = 31;
    localparam int          SSC_BTO_RWT_BIT  = 30;
    localparam logic [31:0] SSC_LED_MASK     = 32'h0000_000F;

    // Programmable timer TCR bit definitions and masks
    localparam int          SSC_TCR_RUN_BIT  = 0;
    localparam int          SSC_TCR_STP_BIT  = 2;
    localparam int          SSC_TCR_XFR_BIT  = 4;
    localparam int          SSC_TCR_SGL_BIT  = 5;
    localparam int          SSC_TCR_IE_BIT   = 6;
    localparam int          SSC_TCR_INT_BIT  = 7;
    localparam int          SSC_TCR_ERR_BIT  = 31;
    localparam logic [31:0] SSC_TCR_RW_MASK  = 32'h0000_0045;
    localparam logic [31:0] SSC_TIVR_MASK    = 32'h0000_03FC;

    // Address-match comparator masks
    localparam logic [31:0] SSC_ADMAT_MASK   = 32'h3FFF_FFFC;

    // Byte offsets within the 2 KB SSC window
    localparam logic [10:0] SSC_OFF_SSCBR    = 11'h000;
    localparam logic [10:0] SSC_OFF_SSCCR    = 11'h010;
    localparam logic [10:0] SSC_OFF_BTO      = 11'h020;
    localparam logic [10:0] SSC_OFF_LED      = 11'h030;
    localparam logic [10:0] SSC_OFF_TCR0     = 11'h100;
    localparam logic [10:0] SSC_OFF_TIR0     = 11'h104;
    localparam logic [10:0] SSC_OFF_TNIR0    = 11'h108;
    localparam logic [10:0] SSC_OFF_TIVR0    = 11'h10C;
    localparam logic [10:0] SSC_OFF_TCR1     = 11'h110;
    localparam logic [10:0] SSC_OFF_TIR1     = 11'h114;
    localparam logic [10:0] SSC_OFF_TNIR1    = 11'h118;
    localparam logic [10:0] SSC_OFF_TIVR1    = 11'h11C;
    localparam logic [10:0] SSC_OFF_AD0MAT   = 11'h130;
    localparam logic [10:0] SSC_OFF_AD0MSK   = 11'h134;
    localparam logic [10:0] SSC_OFF_AD1MAT   = 11'h140;
    localparam logic [10:0] SSC_OFF_AD1MSK   = 11'h144;

    // Console IPR sideband selector
    localparam logic [2:0]  CONS_SEL_TODR    = 3'd0;
    localparam logic [2:0]  CONS_SEL_RXCS    = 3'd1;
    localparam logic [2:0]  CONS_SEL_RXDB    = 3'd2;
    localparam logic [2:0]  CONS_SEL_TXCS    = 3'd3;
    localparam logic [2:0]  CONS_SEL_TXDB    = 3'd4;

endpackage
