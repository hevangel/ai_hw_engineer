// Fast Intel 80286 + ISA Bus + Sound Blaster 16 (OPL3 + AdLib 388h/389h +
// CT1745 Mixer + DSP v4.05) simulation harness for running real 16-bit x86
// game music code and recording stereo 49,716 Hz WAV audio directly from RTL.
module at_sound_game_top (
    input  logic               clk,
    input  logic               rst_n,
    // External 16-bit memory interface (RAM + ROM backed in C++ runner)
    output logic               mem_req_o,
    output logic               mem_wr_o,
    output logic [23:0]        mem_addr_o,
    output logic [15:0]        mem_wdata_o,
    input  logic [15:0]        mem_rdata_i,
    // CPU status
    output logic               halted_o,
    output logic               fault_o,
    output logic               retire_o,
    output logic [23:0]        retire_pc_o,
    // Sound Blaster 16 / AdLib stereo 16-bit PCM output (~49,716 Hz)
    output logic signed [15:0] audio_l_o,
    output logic signed [15:0] audio_r_o,
    output logic               audio_valid_o
);
    logic        bus_req, bus_write, bus_io;
    logic [23:0] bus_addr;
    logic [15:0] bus_wdata, bus_rdata;
    logic        bus_ready;

    logic [7:0]  sb_do;
    logic        sb_doe, sb_irq, sb_dreq8, sb_dreq16;

    // 2-cycle ISA I/O strobe so sound_blaster edge-detects cleanly and returns read data
    logic        io_phase;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            io_phase <= 1'b0;
        end else if (bus_req && bus_io) begin
            io_phase <= ~io_phase;
        end else begin
            io_phase <= 1'b0;
        end
    end

    assign mem_req_o   = bus_req && !bus_io;
    assign mem_wr_o    = bus_write;
    assign mem_addr_o  = bus_addr;
    assign mem_wdata_o = bus_wdata;

    assign bus_ready   = bus_io ? io_phase : 1'b1;
    assign bus_rdata   = bus_io ? {8'h00, (sb_doe ? sb_do : 8'hFF)} : mem_rdata_i;

    /* verilator lint_off PINMISSING */
    intel_80286 #(.NATIVE_BEATS(1'b0)) u_cpu (
        .clk           (clk),
        .rst_n         (rst_n),
        .bus_ready_i   (bus_ready),
        .bus_rdata_i   (bus_rdata),
        .intr_i        (1'b0),
        .nmi_i         (1'b0),
        .inta_ready_i  (1'b0),
        .busy_i        (1'b0),
        .error_n_i     (1'b1),
        .pereq_i       (1'b0),
        .inta_vector_i (8'h00),
        .bus_req_o     (bus_req),
        .bus_addr_o    (bus_addr),
        .bus_write_o   (bus_write),
        .bus_io_o      (bus_io),
        .bus_wdata_o   (bus_wdata),
        .halted_o      (halted_o),
        .fault_o       (fault_o),
        .retire_o      (retire_o),
        .retire_pc_o   (retire_pc_o)
    );
    /* verilator lint_on PINMISSING */

    sound_blaster #(
        .CARD_MODE(3),
        .BASE_ADDR(10'h220)
    ) u_sb16 (
        .clk            (clk),
        .rst_n          (rst_n),
        .reset_drv_i    (!rst_n),
        .a_i            (bus_addr[19:0]),
        .d_i            (bus_wdata[7:0]),
        .d_o            (sb_do),
        .d_oe_o         (sb_doe),
        .ior_n_i        (!(bus_req && bus_io && !bus_write)),
        .iow_n_i        (!(bus_req && bus_io &&  bus_write && !io_phase)),
        .aen_i          (1'b0),
        .osc_ce_i       (1'b1),
        .dreq8_o        (sb_dreq8),
        .dack8_n_i      (1'b1),
        .dma_wr_i       (1'b0),
        .dreq16_o       (sb_dreq16),
        .dack16_n_i     (1'b1),
        .dma_d16_i      (16'd0),
        .irq_o          (sb_irq),
        .sample_l_o     (audio_l_o),
        .sample_r_o     (audio_r_o),
        .sample_valid_o (audio_valid_o)
    );

    logic _unused_top;
    assign _unused_top = &{1'b0, sb_irq, sb_dreq8, sb_dreq16};
endmodule
