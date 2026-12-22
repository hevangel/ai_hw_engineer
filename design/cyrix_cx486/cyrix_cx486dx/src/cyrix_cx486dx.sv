// Cyrix/TI Cx486DX on the repository's 486 word-transaction interface: the
// shared 486 integer, 8 KByte write-through cache and x87 engines, plus the
// Cyrix configuration and device-identification registers on ports 22h/23h.
module cyrix_cx486dx #(
    parameter logic [7:0] STEPPING = 8'h00     // DIR1
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         intr,
    input  logic         nmi,
    input  logic         ignne_n,
    input  logic         a20m_n,
    output logic         ferr_n,
    input  logic         flush,
    input  logic         snoop_valid,
    input  logic [31:4]  snoop_addr,

    output logic         mem_valid,
    output logic         mem_fill_first,
    output logic         mem_fill_follow,
    output logic         mem_fill_last,
    output logic [31:2]  mem_addr,
    output logic         mem_write,
    output logic [3:0]   mem_be,
    output logic [31:0]  mem_wdata,
    output logic         mem_io,
    output logic         mem_fetch,
    output logic         mem_locked,
    output logic         mem_inta,
    output logic         mem_special,
    output logic         mem_pcd,
    output logic         mem_pwt,
    input  logic         mem_ready,
    input  logic [31:0]  mem_rdata,
    input  logic         mem_cacheable,

    output logic         retire,
    output logic         halted,
    output logic         shutdown,
    output logic [1791:0] debug_state
);
    logic core_valid, core_ready, byte_io, start, serve, cfg_access, cfg_internal;
    logic [31:0] core_rdata;
    logic [1:0] lane;
    logic [7:0] cfg_wdata, cfg_rdata, serve_data;
    /* verilator lint_off UNUSEDSIGNAL */
    logic unused_nc, unused_a20m_en, unused_ken_en, unused_flush_en, unused_barb, unused_dm;
    /* verilator lint_on UNUSEDSIGNAL */

    // ASSUMPTION D1: the RESET value of EDX is 0400h plus DIR0 (1Ah).
    // ASSUMPTION D2: CR0 resets to 60000010h with ET fixed.
    // ASSUMPTION D3: other core behaviour follows the Intel 486 reference.
    i486_reference #(
        .RESET_ID(8'h1A), .HAS_FPU(1'b1), .FIXED_ET(1'b1)
    ) processor (
        .mem_valid(core_valid), .mem_ready(core_ready), .mem_rdata(core_rdata), .*
    );

    always_comb begin
        case (mem_be)
            4'b0001: lane = 2'd0;
            4'b0010: lane = 2'd1;
            4'b0100: lane = 2'd2;
            default: lane = 2'd3;
        endcase
        cfg_wdata = mem_wdata[8 * lane +: 8];
    end
    assign byte_io = core_valid && mem_io && !mem_special && !mem_inta && $onehot(mem_be);
    assign start = byte_io && !serve && cfg_internal;
    // External port 22h/23h cycles update the selection when they complete.
    assign cfg_access = start || (byte_io && !serve && !cfg_internal && mem_ready);

    cyrix_cx486_config #(.VARIANT(2), .STEPPING(STEPPING)) config_registers (
        .clk(clk), .rst_n(rst_n), .access(cfg_access), .we(mem_write),
        .port({mem_addr[15:2], lane}), .wdata(cfg_wdata), .internal(cfg_internal),
        .rdata(cfg_rdata), .addr(32'b0), .real_mode(1'b0), .nc(unused_nc),
        .a20m_en(unused_a20m_en), .ken_en(unused_ken_en), .flush_en(unused_flush_en),
        .barb(unused_barb), .direct_mapped(unused_dm));

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            serve <= 1'b0;
            serve_data <= 8'h00;
        end else begin
            serve <= start;
            if (start) serve_data <= cfg_rdata;
        end
    end

    assign mem_valid = core_valid && !start && !serve;
    assign core_ready = serve || (mem_valid && mem_ready);
    assign core_rdata = serve ? {4{serve_data}} : mem_rdata;
endmodule
