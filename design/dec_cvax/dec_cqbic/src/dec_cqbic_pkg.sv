package dec_cqbic_pkg;

    // CQBIC register physical addresses (KA655 / MicroVAX 3500-3900)
    localparam logic [29:0] CQBIC_ADDR_SCR   = 30'h2008_0000;
    localparam logic [29:0] CQBIC_ADDR_DSER  = 30'h2008_0004;
    localparam logic [29:0] CQBIC_ADDR_QBEAR = 30'h2008_0008;
    localparam logic [29:0] CQBIC_ADDR_DEAR  = 30'h2008_000C;
    localparam logic [29:0] CQBIC_ADDR_QBMBR = 30'h2008_0010;
    localparam logic [29:0] CQBIC_ADDR_IPCR  = 30'h2000_1F40;

    // Register masks (verified on host SIMH /usr/bin/vax V3.8-1 KA655)
    localparam int          SCR_POK_BIT      = 15;
    localparam logic [31:0] SCR_RW_MASK      = 32'h0000_400C;
    localparam logic [31:0] QBMBR_RW_MASK    = 32'h1FFF_8000;
    localparam logic [15:0] IPCR_RW_MASK     = 16'h0161;
    localparam int          IPCR_LMEAE_BIT   = 5;

    // DSER error flags (W1C)
    localparam int          DSER_QNXM_BIT    = 7;
    localparam int          DSER_QBM_BIT     = 5;
    localparam int          DSER_DMAM_BIT    = 4;
    localparam logic [31:0] DSER_W1C_MASK    = 32'h0000_00B0;

    // Q22-to-CVAX IPL priority mapping
    localparam logic [4:0]  IPL_BR7          = 5'h17;
    localparam logic [4:0]  IPL_BR6          = 5'h16;
    localparam logic [4:0]  IPL_BR5          = 5'h15;
    localparam logic [4:0]  IPL_BR4          = 5'h14;

endpackage
