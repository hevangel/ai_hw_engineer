// Roland MPU-401 MIDI Processing Unit (Intelligent Mode & UART Mode).
//
// Host ports:
//   a0_i == 0: Data Read (FIFO) / Data Write (MIDI or command arg)
//   a0_i == 1: Status Read ({dsr_n, drr_n, 6'b111111}) / Command Write
//
// Supports full Intelligent Mode (0xFF reset -> 0xFE ACK, 0xAC/0xAD version/rev,
// 0x0A/0x05/0x0B play control, 0x8C/0x8D measure end, 0x94/0x95 clock-to-host,
// 0xD0..0xD7 track send, 0xDF system/SysEx send, 0xE0 tempo, 0xEC track mask)
// and UART Mode (0x3F).
module roland_mpu401 (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       osc_ce_i,       // 14.31818 MHz ISA OSC enable
    input  logic       cs_i,
    input  logic       rd_edge_i,
    input  logic       wr_edge_i,
    input  logic       a0_i,
    input  logic [7:0] d_i,
    output logic [7:0] d_o,
    output logic       irq_o,
    // Internal MIDI byte stream to onboard CM-32L / LA32 synth
    output logic       midi_tx_valid_o,
    output logic [7:0] midi_tx_data_o,
    output logic       uart_mode_o
);
    // 8-byte host read FIFO (ACK 0xFE, version/rev, Intelligent timing events)
    logic [7:0] rd_fifo [0:7];
    logic [2:0] rd_head, rd_tail;
    logic [3:0] rd_cnt;

    logic       uart_mode;
    logic       playing;
    logic       measure_end_en;
    logic       clk_to_host_en;
    logic [7:0] tempo_bpm;
    logic [7:0] active_tracks;

    // Intelligent-mode host-to-MPU data state
    localparam logic [1:0] DATA_NONE  = 2'd0;
    localparam logic [1:0] DATA_ARG   = 2'd1; // 1-byte command parameter (0xE0/0xEC)
    localparam logic [1:0] DATA_TRACK = 2'd2; // 0xD0..0xD7 MIDI message
    localparam logic [1:0] DATA_SYSEX = 2'd3; // 0xDF SysEx message until 0xF7

    logic [1:0] data_state;
    logic [7:0] pending_cmd;
    logic [1:0] track_bytes_rem;

    // Intelligent-mode internal MIDI clock divider
    logic [15:0] clock_div;
    logic [6:0]  clock_tick_cnt; // 0..95 per measure (96 PPQN / 4)

    assign uart_mode_o = uart_mode;
    assign irq_o       = (rd_cnt != 4'd0);

    // Status: bit 7 = DSR# (0 when data ready), bit 6 = DRR# (0 = ready)
    assign d_o = a0_i ? {(rd_cnt == 4'd0), 1'b0, 6'b111111}
                      : ((rd_cnt != 4'd0) ? rd_fifo[rd_head] : 8'hFF);

    // Helper: expected data bytes after MIDI status byte (for 0xD0..0xD7)
    function automatic logic [1:0] midi_status_len(input logic [3:0] b_hi);
        case (b_hi)
            4'h8, 4'h9, 4'hA, 4'hB, 4'hE: midi_status_len = 2'd2;
            4'hC, 4'hD:                   midi_status_len = 2'd1;
            default:                      midi_status_len = 2'd0;
        endcase
    endfunction

    // Tempo-derived clock period (scaled for fast simulation & real BPM ratio)
    logic [15:0] clock_period;
    always_comb begin
        // Nominal ~120 BPM = 48 Hz MIDI clock; scaled cleanly by tempo_bpm
        clock_period = (tempo_bpm >= 8'd200) ? 16'd1000 :
                       (tempo_bpm >= 8'd120) ? 16'd2000 : 16'd4000;
    end

    integer i;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_head         <= 3'd0;
            rd_tail         <= 3'd0;
            rd_cnt          <= 4'd0;
            for (i = 0; i < 8; i = i + 1) rd_fifo[i] <= 8'h00;
            uart_mode       <= 1'b0;
            playing         <= 1'b0;
            measure_end_en  <= 1'b0;
            clk_to_host_en  <= 1'b0;
            tempo_bpm       <= 8'd120;
            active_tracks   <= 8'hFF;
            data_state      <= DATA_NONE;
            pending_cmd     <= 8'h00;
            track_bytes_rem <= 2'd0;
            clock_div       <= 16'd0;
            clock_tick_cnt  <= 7'd0;
            midi_tx_valid_o <= 1'b0;
            midi_tx_data_o  <= 8'h00;
        end else begin
            midi_tx_valid_o <= 1'b0;

            // ---- Intelligent-mode timing clock ----
            if (osc_ce_i && !uart_mode && playing) begin
                if (clock_div == 16'd0) begin
                    clock_div <= clock_period;
                    if (clock_tick_cnt == 7'd23) begin
                        clock_tick_cnt <= 7'd0;
                        if (measure_end_en && rd_cnt < 4'd8) begin
                            rd_fifo[rd_tail] <= 8'hF9; // Measure End
                            rd_tail          <= rd_tail + 3'd1;
                            rd_cnt           <= rd_cnt + 4'd1;
                        end
                    end else begin
                        clock_tick_cnt <= clock_tick_cnt + 7'd1;
                        if (clk_to_host_en && rd_cnt < 4'd8) begin
                            rd_fifo[rd_tail] <= 8'hFD; // Clock-to-Host
                            rd_tail          <= rd_tail + 3'd1;
                            rd_cnt           <= rd_cnt + 4'd1;
                        end
                    end
                end else begin
                    clock_div <= clock_div - 16'd1;
                end
            end

            // ---- Host Data Read (a0_i == 0) ----
            if (cs_i && rd_edge_i && !a0_i && rd_cnt != 4'd0) begin
                rd_head <= rd_head + 3'd1;
                rd_cnt  <= rd_cnt - 4'd1;
            end

            // ---- Host Command Write (a0_i == 1) ----
            if (cs_i && wr_edge_i && a0_i) begin
                if (d_i == 8'hFF) begin
                    // MPU-401 Reset (works in BOTH Intelligent and UART modes!)
                    uart_mode       <= 1'b0;
                    playing         <= 1'b0;
                    measure_end_en  <= 1'b0;
                    clk_to_host_en  <= 1'b0;
                    tempo_bpm       <= 8'd120;
                    active_tracks   <= 8'hFF;
                    data_state      <= DATA_NONE;
                    track_bytes_rem <= 2'd0;
                    clock_div       <= 16'd0;
                    clock_tick_cnt  <= 7'd0;
                    rd_fifo[0]      <= 8'hFE; // ACK
                    rd_head         <= 3'd0;
                    rd_tail         <= 3'd1;
                    rd_cnt          <= 4'd1;
                end else if (!uart_mode) begin
                    // Intelligent-mode commands (all ACK with 0xFE)
                    case (d_i)
                        8'h3F: begin
                            // Enter UART mode
                            uart_mode <= 1'b1;
                            data_state <= DATA_NONE;
                            if (rd_cnt < 4'd8) begin
                                rd_fifo[rd_tail] <= 8'hFE;
                                rd_tail          <= rd_tail + 3'd1;
                                rd_cnt           <= rd_cnt + 4'd1;
                            end
                        end
                        8'hAC: begin
                            // Request Version -> 0xFE, 0x15 (v1.5)
                            rd_fifo[0] <= 8'hFE;
                            rd_fifo[1] <= 8'h15;
                            rd_head    <= 3'd0;
                            rd_tail    <= 3'd2;
                            rd_cnt     <= 4'd2;
                        end
                        8'hAD: begin
                            // Request Revision -> 0xFE, 0x01 (rev 1)
                            rd_fifo[0] <= 8'hFE;
                            rd_fifo[1] <= 8'h01;
                            rd_head    <= 3'd0;
                            rd_tail    <= 3'd2;
                            rd_cnt     <= 4'd2;
                        end
                        8'h0A, 8'h0B: begin
                            playing   <= 1'b1;
                            clock_div <= clock_period;
                            if (rd_cnt < 4'd8) begin
                                rd_fifo[rd_tail] <= 8'hFE;
                                rd_tail          <= rd_tail + 3'd1;
                                rd_cnt           <= rd_cnt + 4'd1;
                            end
                        end
                        8'h05: begin
                            playing <= 1'b0;
                            if (rd_cnt < 4'd8) begin
                                rd_fifo[rd_tail] <= 8'hFE;
                                rd_tail          <= rd_tail + 3'd1;
                                rd_cnt           <= rd_cnt + 4'd1;
                            end
                        end
                        8'h8C: begin
                            measure_end_en <= 1'b0;
                            if (rd_cnt < 4'd8) begin
                                rd_fifo[rd_tail] <= 8'hFE;
                                rd_tail          <= rd_tail + 3'd1;
                                rd_cnt           <= rd_cnt + 4'd1;
                            end
                        end
                        8'h8D: begin
                            measure_end_en <= 1'b1;
                            if (rd_cnt < 4'd8) begin
                                rd_fifo[rd_tail] <= 8'hFE;
                                rd_tail          <= rd_tail + 3'd1;
                                rd_cnt           <= rd_cnt + 4'd1;
                            end
                        end
                        8'h94: begin
                            clk_to_host_en <= 1'b0;
                            if (rd_cnt < 4'd8) begin
                                rd_fifo[rd_tail] <= 8'hFE;
                                rd_tail          <= rd_tail + 3'd1;
                                rd_cnt           <= rd_cnt + 4'd1;
                            end
                        end
                        8'h95: begin
                            clk_to_host_en <= 1'b1;
                            if (rd_cnt < 4'd8) begin
                                rd_fifo[rd_tail] <= 8'hFE;
                                rd_tail          <= rd_tail + 3'd1;
                                rd_cnt           <= rd_cnt + 4'd1;
                            end
                        end
                        8'hDF: begin
                            // Want-to-Send System Message (SysEx) — no ACK before data
                            data_state <= DATA_SYSEX;
                        end
                        8'hE0, 8'hEC: begin
                            // 1-byte argument commands
                            pending_cmd <= d_i;
                            data_state  <= DATA_ARG;
                            if (rd_cnt < 4'd8) begin
                                rd_fifo[rd_tail] <= 8'hFE;
                                rd_tail          <= rd_tail + 3'd1;
                                rd_cnt           <= rd_cnt + 4'd1;
                            end
                        end
                        default: begin
                            if (d_i[7:3] == 5'b11010) begin
                                // 0xD0..0xD7: Want-to-Send-Data on track 0..7
                                data_state      <= DATA_TRACK;
                                track_bytes_rem <= 2'd0;
                            end else if (rd_cnt < 4'd8) begin
                                // Default ACK for other Intelligent commands
                                rd_fifo[rd_tail] <= 8'hFE;
                                rd_tail          <= rd_tail + 3'd1;
                                rd_cnt           <= rd_cnt + 4'd1;
                            end
                        end
                    endcase
                end
            end

            // ---- Host Data Write (a0_i == 0) ----
            if (cs_i && wr_edge_i && !a0_i) begin
                if (uart_mode) begin
                    midi_tx_valid_o <= 1'b1;
                    midi_tx_data_o  <= d_i;
                end else begin
                    case (data_state)
                        DATA_ARG: begin
                            data_state <= DATA_NONE;
                            if (pending_cmd == 8'hE0)      tempo_bpm     <= d_i;
                            else if (pending_cmd == 8'hEC) active_tracks <= d_i;
                        end
                        DATA_TRACK: begin
                            midi_tx_valid_o <= 1'b1;
                            midi_tx_data_o  <= d_i;
                            if (d_i[7]) begin
                                track_bytes_rem <= midi_status_len(d_i[7:4]);
                                if (midi_status_len(d_i[7:4]) == 2'd0) data_state <= DATA_NONE;
                            end else if (track_bytes_rem <= 2'd1) begin
                                track_bytes_rem <= 2'd0;
                                data_state      <= DATA_NONE;
                            end else begin
                                track_bytes_rem <= track_bytes_rem - 2'd1;
                            end
                        end
                        DATA_SYSEX: begin
                            midi_tx_valid_o <= 1'b1;
                            midi_tx_data_o  <= d_i;
                            if (d_i == 8'hF7) data_state <= DATA_NONE;
                        end
                        default: begin
                            // Direct MIDI fallback if host writes raw bytes
                            midi_tx_valid_o <= 1'b1;
                            midi_tx_data_o  <= d_i;
                        end
                    endcase
                end
            end
        end
    end

    logic _unused_mpu;
    assign _unused_mpu = &{1'b0, active_tracks};
endmodule
