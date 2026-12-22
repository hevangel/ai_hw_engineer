// Pac-Man memory-mapped I/O devices at 0x5000-0x50FF. Each listed byte is its
// own register; adjacent bytes in a 64-byte region alias the same register
// because the hardware decodes only a few address lines. Writes are registered
// with the transfer edge (one-edge landing); latches hold their value until
// rewritten. Read data is muxed combinationally. All inputs (IN0/IN1/DIP) are
// driven raw by the host.
module pac_man_io (
    input  logic        clk,
    input  logic        rst_n,
    input  logic [15:0] addr,
    input  logic [7:0]  wdata,
    input  logic        we,          // asserted during the I/O write transfer
    input  logic [7:0]  in0,
    input  logic [7:0]  in1,
    input  logic [7:0]  dsw,
    output logic [7:0]  rdata,
    // Device latch outputs.
    output logic        irq_enable,
    output logic        sound_enable,
    output logic        flip_screen,
    output logic        lamp1,
    output logic        lamp2,
    output logic        coin_lockout,
    output logic        coin_counter_pulse,
    // Sound register write event.
    output logic        sound_wr,
    output logic [5:0]  sound_addr,
    output logic [7:0]  sound_wdata,
    // Sprite x/y write event: even address = y, odd = x, index = addr[3:1].
    output logic        sprite_wr,
    output logic [2:0]  sprite_index,
    output logic        sprite_is_x,
    output logic [7:0]  sprite_data,
    // Watchdog clear event.
    output logic        watchdog_clear
);
    logic coin_counter_q;

    // Read mux: each 64-byte region aliases one device.
    always_comb begin
        if (addr >= 16'h5000 && addr < 16'h5040)  rdata = in0;
        else if (addr >= 16'h5040 && addr < 16'h5080) rdata = in1;
        else if (addr >= 16'h5080 && addr < 16'h50c0) rdata = dsw;
        else                                         rdata = 8'hff;
    end

    always_ff @(posedge clk) begin
        // One-cycle event pulses default low; latches hold unless written.
        coin_counter_pulse <= 1'b0;
        sound_wr   <= 1'b0;
        sound_addr <= 6'd0;
        sound_wdata<= 8'd0;
        sprite_wr  <= 1'b0;
        sprite_index <= 3'd0;
        sprite_is_x  <= 1'b0;
        sprite_data  <= 8'd0;
        watchdog_clear <= 1'b0;

        if (!rst_n) begin
            irq_enable   <= 1'b0;
            sound_enable <= 1'b0;
            flip_screen  <= 1'b0;
            lamp1        <= 1'b0;
            lamp2        <= 1'b0;
            coin_lockout <= 1'b0;
            coin_counter_q <= 1'b0;
        end else if (we) begin
            unique case (addr)
                16'h5000: irq_enable   <= wdata[0];  // interrupt enable
                16'h5001: sound_enable <= wdata[0];  // sound enable
                16'h5003: flip_screen  <= wdata[0];  // flip screen
                16'h5004: lamp1        <= wdata[0];  // 1P start lamp
                16'h5005: lamp2        <= wdata[0];  // 2P start lamp
                16'h5006: coin_lockout <= wdata[0];  // coin lockout
                16'h5007: begin                      // coin counter (0->1)
                    coin_counter_pulse <= (wdata[0] && !coin_counter_q);
                    coin_counter_q     <= wdata[0];
                end
                default: begin
                    if (addr >= 16'h5040 && addr <= 16'h505f) begin
                        sound_wr   <= 1'b1;
                        sound_addr <= addr[5:0];
                        sound_wdata<= wdata;
                    end else if (addr >= 16'h5060 && addr <= 16'h506f) begin
                        sprite_wr   <= 1'b1;
                        sprite_index<= addr[3:1];
                        sprite_is_x <= addr[0];
                        sprite_data <= wdata;
                    end else if (addr >= 16'h50c0 && addr <= 16'h50ff) begin
                        watchdog_clear <= 1'b1;
                    end
                end
            endcase
        end
    end
endmodule
