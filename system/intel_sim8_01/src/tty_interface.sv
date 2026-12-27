// SIM8-01 teletype (ASR-33) interface model.
//
// The SIM8-01 TTY interface (manual section VII) is three transistor
// circuits: receive, transmit and tape-reader control, driving/reading
// the 20 mA current loop of an ASR-33 at 110 baud. The serial format is
// documented: idle (mark), start bit (space), 8 data bits LSB first,
// stop/idle; 9.09 ms per bit at 500 kHz (4545 clock periods).
//
// Software-visible contract (net effect of the transistor stages):
//   - INP 0 bit 0 returns the receive line level: 1 = mark, 0 = space.
//   - OUT 10 (port 2) bit 0 drives the transmit line: writing 1 = mark,
//     writing 0 = space. (The output latch itself stores complemented
//     data, per the manual; the transistor driver restores the polarity
//     seen by the loop.)
//   - OUT 11 (port 3) bit 0 is READER CONTROL (tape reader relay).
//   - The start character (falling edge) can be sensed as an interrupt:
//     jumper box B path through A15 gates it to the STOPPED state
//     (handled by the board top via `halted`).
//
// This module provides:
//   - a transmitter-side 110 baud UART receiver that reconstructs bytes
//     from the CPU-driven transmit line into `tx_byte`/`tx_byte_valid`;
//   - a receiver-side frame generator that serializes host-fed bytes
//     (`rx_push`/`rx_data`) onto `rx_line` at 110 baud.
module tty_interface #(
    // Clock divider for one 110 baud bit at the board clock (500 kHz).
    parameter int BIT_CLOCKS = 4545
) (
    input  logic clk,
    input  logic rst_n,
    // receive side (line -> CPU)
    input  logic rx_push,          // host pushes one byte
    input  logic [7:0] rx_data,
    output logic rx_line,           // 1 = mark, 0 = space
    output logic rx_busy,           // a frame is being transmitted on the line
    // transmit side (CPU -> line -> host)
    input  logic tx_line,           // line level driven by the output port
    output logic tx_byte_valid,
    output logic [7:0] tx_byte
);
    // Runtime-overridable divider (test/calibration hook; default = parameter)
    logic [15:0] bit_clk;
    initial begin
        bit_clk = BIT_CLOCKS[15:0];
        if ($value$plusargs("ttybits=%d", bit_clk)) begin
            if (bit_clk < 16'd64) bit_clk = 16'd64;
        end
    end
    // ---- receive serialization -------------------------------------
    logic [12:0] rx_clk_cnt;
    logic [3:0]  rx_bit_cnt;   // 0 idle, 1 start, 2..9 data, 10 stop
    logic        rx_frame;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rx_clk_cnt <= '0;
            rx_bit_cnt <= '0;
            rx_frame <= 1'b0;
        end else begin
            if (rx_frame) begin
                if (rx_clk_cnt == bit_clk[12:0] - 13'd1) begin
                    rx_clk_cnt <= '0;
                    if (rx_bit_cnt == 4'd10) begin
                        rx_frame <= 1'b0;
                        rx_bit_cnt <= '0;
                    end else begin
                        rx_bit_cnt <= rx_bit_cnt + 4'd1;
                    end
                end else begin
                    rx_clk_cnt <= rx_clk_cnt + 13'd1;
                end
            end else if (rx_push) begin
                rx_frame <= 1'b1;
                rx_bit_cnt <= 4'd1;
                rx_clk_cnt <= '0;
            end
        end
    end

    always_comb begin
        if (!rx_frame) begin
            rx_line = 1'b1;             // idle mark
        end else if (rx_bit_cnt == 4'd1) begin
            rx_line = 1'b0;             // start bit
        end else if (rx_bit_cnt <= 4'd9) begin
            rx_line = rx_data[rx_bit_cnt[2:0] - 3'd2];
        end else begin
            rx_line = 1'b1;             // stop/idle
        end
    end
    assign rx_busy = rx_frame;

    // ---- transmit frame reconstruction ------------------------------
    // A UART-style receiver watches the CPU-driven line and rebuilds
    // bytes at the documented bit timing, sampling mid-bit.
    logic [12:0] tx_clk_cnt;
    logic [3:0]  tx_bit_cnt;   // 0 idle, 1 start, 2..9 data, 10 stop
    logic [7:0]  tx_shift;
    logic        tx_started;
    logic [7:0]  tx_byte_r;
    logic        tx_valid_r;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            tx_clk_cnt <= '0;
            tx_bit_cnt <= '0;
            tx_shift <= '0;
            tx_started <= 1'b0;
            tx_byte_r <= '0;
            tx_valid_r <= 1'b0;
        end else begin
            tx_valid_r <= 1'b0;
            if (tx_started) begin
                if (tx_clk_cnt == bit_clk[12:0] - 13'd1) begin
                    tx_clk_cnt <= '0;
                    if (tx_bit_cnt == 4'd10) begin
                        tx_byte_r <= tx_shift;
                        tx_valid_r <= 1'b1;
                        tx_started <= 1'b0;
                        tx_bit_cnt <= '0;
                    end else begin
                        tx_bit_cnt <= tx_bit_cnt + 4'd1;
                    end
                end else begin
                    tx_clk_cnt <= tx_clk_cnt + 13'd1;
                    if (tx_bit_cnt >= 4'd2 && tx_bit_cnt <= 4'd9 &&
                        tx_clk_cnt == bit_clk[12:0] >> 1) begin
                        tx_shift <= {tx_line, tx_shift[7:1]};
                    end
                end
            end else if (!tx_line) begin
                // falling edge: start bit
                tx_started <= 1'b1;
                tx_bit_cnt <= 4'd1;
                tx_clk_cnt <= '0;
            end
        end
    end

    assign tx_byte = tx_byte_r;
    assign tx_byte_valid = tx_valid_r;
endmodule
