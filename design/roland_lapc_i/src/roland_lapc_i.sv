// Roland LAPC-I (1989) 8-bit ISA Sound Card.
//
// Integrates the Roland MPU-401 (Intelligent + UART modes) at BASE_ADDR
// (default 330h/331h) with the CM-32L / MT-32 LA32 32-partial synthesizer
// and 4-mode digital reverb engine. Plug-compatible with ibm_ega / ibm_vga.
module roland_lapc_i #(
    parameter logic [9:0] BASE_ADDR = 10'h330
) (
    input  logic               clk,
    input  logic               rst_n,
    // ISA slot interface
    input  logic               reset_drv_i,
    input  logic [19:0]        a_i,
    input  logic [7:0]         d_i,
    output logic [7:0]         d_o,
    output logic               d_oe_o,
    input  logic               ior_n_i,
    input  logic               iow_n_i,
    input  logic               aen_i,
    input  logic               osc_ce_i,         // 14.31818 MHz ISA OSC enable
    output logic               irq_o,
    // Optional user-supplied external CM-32L PCM ROM interface (ASSUMPTION R1)
    input  logic               pcm_rom_present_i,
    output logic [19:0]        pcm_rom_addr_o,
    input  logic [7:0]         pcm_rom_data_i,
    // Debug observation of MT-32 LCD message & reverb/volume state
    input  logic [4:0]         dbg_lcd_idx_i,
    output logic [7:0]         dbg_lcd_char_o,
    output logic [1:0]         dbg_reverb_mode_o,
    output logic [6:0]         dbg_master_vol_o,
    output logic               dbg_uart_mode_o,
    // Stereo 16-bit signed PCM audio output (~31,960 Hz)
    output logic signed [15:0] sample_l_o,
    output logic signed [15:0] sample_r_o,
    output logic               sample_valid_o
);
    // 10-bit ISA I/O decode: BASE_ADDR..BASE_ADDR+1 when AEN == 0
    logic addr_hit;
    assign addr_hit = !aen_i && (a_i[9:1] == BASE_ADDR[9:1]);

    logic _unused_addr;
    assign _unused_addr = &{1'b0, a_i[19:10], BASE_ADDR[0]};

    // Edge-qualified ISA read & write strobes
    logic rd_act, rd_act_q, wr_act, wr_act_q;
    assign rd_act = addr_hit && !ior_n_i;
    assign wr_act = addr_hit && !iow_n_i;

    always_ff @(posedge clk) begin
        if (!rst_n || reset_drv_i) begin
            rd_act_q <= 1'b0;
            wr_act_q <= 1'b0;
        end else begin
            rd_act_q <= rd_act;
            wr_act_q <= wr_act;
        end
    end

    logic rd_edge, wr_edge;
    assign rd_edge = rd_act && !rd_act_q;
    assign wr_edge = wr_act && !wr_act_q;

    assign d_oe_o = addr_hit && !ior_n_i;

    logic       midi_valid;
    logic [7:0] midi_data;

    roland_mpu401 u_mpu401 (
        .clk             (clk),
        .rst_n           (rst_n && !reset_drv_i),
        .osc_ce_i        (osc_ce_i),
        .cs_i            (addr_hit),
        .rd_edge_i       (rd_edge),
        .wr_edge_i       (wr_edge),
        .a0_i            (a_i[0]),
        .d_i             (d_i),
        .d_o             (d_o),
        .irq_o           (irq_o),
        .midi_tx_valid_o (midi_valid),
        .midi_tx_data_o  (midi_data),
        .uart_mode_o     (dbg_uart_mode_o)
    );

    roland_la32 u_la32 (
        .clk               (clk),
        .rst_n             (rst_n && !reset_drv_i),
        .osc_ce_i          (osc_ce_i),
        .midi_valid_i      (midi_valid),
        .midi_data_i       (midi_data),
        .pcm_rom_present_i (pcm_rom_present_i),
        .pcm_rom_addr_o    (pcm_rom_addr_o),
        .pcm_rom_data_i    (pcm_rom_data_i),
        .dbg_lcd_idx_i     (dbg_lcd_idx_i),
        .dbg_lcd_char_o    (dbg_lcd_char_o),
        .dbg_reverb_mode_o (dbg_reverb_mode_o),
        .dbg_master_vol_o  (dbg_master_vol_o),
        .sample_l_o        (sample_l_o),
        .sample_r_o        (sample_r_o),
        .sample_valid_o    (sample_valid_o)
    );

`ifdef FORMAL
    logic f_past_valid;
    initial f_past_valid = 1'b0;
    always_ff @(posedge clk) f_past_valid <= 1'b1;

    always_comb begin
        if (!f_past_valid) assume(!rst_n);
        else               assume(rst_n);
        assert(d_oe_o == (!aen_i && (a_i[9:1] == BASE_ADDR[9:1]) && !ior_n_i));
        if (aen_i) assert(d_oe_o == 1'b0);
    end

    always_ff @(posedge clk) begin
        if (f_past_valid) begin
            if (!$past(rst_n) || $past(reset_drv_i)) begin
                assert(irq_o == 1'b0);
                assert(dbg_uart_mode_o == 1'b0);
                assert(sample_valid_o == 1'b0);
            end
            cover(d_oe_o && a_i[0]);
            cover(irq_o);
            cover(dbg_uart_mode_o);
        end
    end
`endif
endmodule
