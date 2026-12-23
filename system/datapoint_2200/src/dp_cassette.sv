// Cassette unit: modulator (drawing 03-1-01-0042), demodulator (03-1-01-0032)
// and the two tape decks (03-1-01-0037).
//
// The tape is a row of bit cells, 3840 per second at 7.5 inches per second.
// The interface clock divided by 40 is the cell clock. Every character is
// eleven cells, sync code 0 1 0 and eight data bits, least significant first;
// gaps are ones. The cells themselves are outside this module: `tape_*` is the
// head of the selected deck, so recording, rewinding and reverse reading act
// on real positions. The FSK carrier is not modelled, only its bits.
//
// ASSUMPTION: a rewind stops just inside the leader. Original software writes
// the boot block straight after a rewind, so the lead-in must reach the tape.
//
// ASSUMPTION: motion is full speed or stopped. The start and stop times of the
// mechanism (280 ms, 2 inches together) appear as delays with the tape moving.
module dp_cassette #(
    parameter int READ_DELAY = 269,      // 70 ms before the read circuits are enabled
    parameter int WRITE_LEAD = 538,      // 140 ms of ones before the first character
    parameter int WRITE_TAIL = 538,      // 140 ms of ones after the last one
    parameter int COAST      = 384,      // 100 ms from the stop command to standstill
    parameter int REWIND_OVERRUN = 96,   // 0.2 inch past the edge of the leader
    parameter int LEADER     = 3072      // 6 inches of clear leader at each end
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        int_face_clk,
    input  logic        cpu_halt,        // the HALT line stops the tape
    input  logic        deck1, deck2, rbk, wbk, bsp, sf, sb, rewind, tstop,
    input  logic        write,
    input  logic [7:0]  write_data,
    input  logic        taken,
    input  logic        restart,         // from the restart logic: rewind deck 1 and read
    input  logic        restarting,
    output logic [7:0]  status,
    output logic [7:0]  data,
    output logic        read_ready,
    output logic        gap,
    // decks: index 0 = deck 1 (rear), 1 = deck 2 (front)
    input  logic [1:0]  in_place,
    input  logic [1:0]  write_protect,
    input  logic [21:0] tape_length [2], // cells, including both leaders
    output logic        deck,
    output logic [21:0] position,        // cell under the head of the selected deck
    output logic [21:0] position1, position2,
    input  logic        tape_bit,
    output logic        tape_write,
    output logic        tape_write_bit,
    output logic        moving,
    output logic        reverse,
    output logic        fast
);
    typedef enum logic [2:0] {IDLE, READ, WLEAD, WDATA, WTAIL, STOPPING, REWIND} mode_t;
    mode_t       mode;
    logic [21:0] pos [2];
    logic [5:0]  div;
    logic [9:0]  timer;
    logic        cell_tick, stop_at_gap, boot_read, on_leader, at_start, at_end, was_leader;
    logic        write_ready, hold_full, seen;
    logic [7:0]  hold;
    logic [13:1] window;                 // newest cell at bit 13
    logic [13:0] next_window;
    logic [3:0]  count;                  // cells since the last framed character
    logic        locked, frame_ok, ones;
    logic [10:0] out_shift;
    logic [3:0]  out_count;
    logic        out_last;
    logic [7:0]  next_data;

    // ---- cell clock --------------------------------------------------------
    assign cell_tick = int_face_clk && (div == 6'd39);
    always_ff @(posedge clk) begin
        if (!rst_n)            div <= 6'd0;
        else if (int_face_clk) div <= (div == 6'd39) ? 6'd0 : div + 6'd1;
    end

    // ---- position ----------------------------------------------------------
    assign position  = pos[deck];
    assign position1 = pos[0];
    assign position2 = pos[1];
    assign at_start  = (position == 22'd0);
    assign at_end    = (position + 22'd1 >= tape_length[deck]);
    assign on_leader = (position < 22'(LEADER)) || (position + 22'(LEADER) >= tape_length[deck]);
    assign moving    = (mode != IDLE);
    assign fast      = (mode == REWIND);

    assign tape_write     = cell_tick && in_place[deck] && !on_leader && !write_protect[deck]
                          && (mode == WLEAD || mode == WDATA || mode == WTAIL);
    assign tape_write_bit = (mode != WDATA) || out_shift[0];

    // ---- framing -----------------------------------------------------------
    // The sync code reads the same in both directions; the data bits do not.
    assign next_window = {tape_bit && !on_leader, window};
    assign next_data   = next_window[10:3];
    assign frame_ok    = (next_window[2:0] == 3'b010) && (next_window[13:11] == 3'b010);
    assign ones        = &next_window[13:3];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            mode        <= IDLE;
            pos[0]      <= 22'(LEADER + 64);
            pos[1]      <= 22'(LEADER + 64);
            deck        <= 1'b0;
            timer       <= 10'd0;
            reverse     <= 1'b0;
            stop_at_gap <= 1'b0;
            boot_read   <= 1'b0;
            was_leader  <= 1'b0;
            write_ready <= 1'b0;
            hold_full   <= 1'b0;
            hold        <= 8'd0;
            seen        <= 1'b0;
            window      <= 13'd0;
            count       <= 4'd0;
            locked      <= 1'b0;
            read_ready  <= 1'b0;
            gap         <= 1'b0;
            data        <= 8'd0;
            out_shift   <= 11'd0;
            out_count   <= 4'd0;
            out_last    <= 1'b0;
        end else begin
            if (taken) read_ready <= 1'b0;

            if (cell_tick && moving) begin
                was_leader <= on_leader;
                if (mode == REWIND) pos[deck] <= (position < 22'd12) ? 22'd0 : position - 22'd12;
                else if (reverse) begin
                    if (!at_start) pos[deck] <= position - 22'd1;
                end else if (!at_end) pos[deck] <= position + 22'd1;
                if (timer != 10'd0) timer <= timer - 10'd1;

                unique case (mode)
                    READ: if (timer == 10'd0) begin
                        window <= next_window[13:1];
                        count  <= (count == 4'd11) ? 4'd11 : count + 4'd1;
                        // First character anywhere, later ones eleven cells apart.
                        if (frame_ok && (!locked || count == 4'd10)) begin
                            data       <= next_data;
                            read_ready <= 1'b1;
                            gap        <= 1'b0;
                            seen       <= 1'b1;
                            locked     <= 1'b1;
                            count      <= 4'd0;
                        end else if (locked && count == 4'd10) begin
                            locked <= 1'b0;
                        end
                        if (seen && ones && !frame_ok) begin
                            gap    <= 1'b1;
                            seen   <= 1'b0;
                            locked <= 1'b0;
                            if (stop_at_gap) begin
                                mode      <= STOPPING;
                                timer     <= 10'(COAST);
                                boot_read <= 1'b0;
                            end
                        end
                    end
                    WLEAD: if (timer == 10'd0) begin
                        if (hold_full) begin
                            mode        <= WDATA;
                            out_shift   <= {hold, 3'b010};
                            out_count   <= 4'd10;
                            out_last    <= 1'b0;
                            hold_full   <= 1'b0;
                            write_ready <= 1'b1;
                        end else begin
                            mode        <= WTAIL;
                            timer       <= 10'(WRITE_TAIL);
                            write_ready <= 1'b0;
                        end
                    end
                    WDATA: if (out_count != 4'd0) begin
                        out_shift <= {1'b1, out_shift[10:1]};
                        out_count <= out_count - 4'd1;
                    end else if (out_last) begin
                        mode  <= WTAIL;
                        timer <= 10'(WRITE_TAIL);
                    end else if (hold_full) begin
                        out_shift   <= {hold, 3'b010};
                        out_count   <= 4'd10;
                        hold_full   <= 1'b0;
                        write_ready <= 1'b1;
                    end else begin
                        // No character in time: close the frame and end the record.
                        out_shift   <= {8'hff, 3'b010};
                        out_count   <= 4'd2;
                        out_last    <= 1'b1;
                        write_ready <= 1'b0;
                    end
                    WTAIL, STOPPING: if (timer == 10'd0) mode <= IDLE;
                    REWIND: if (position < 22'(LEADER - REWIND_OVERRUN)) begin
                        if (boot_read) begin
                            mode    <= READ;
                            reverse <= 1'b0;
                            timer   <= 10'(READ_DELAY);
                        end else mode <= IDLE;
                    end
                    default: mode <= IDLE;
                endcase

                // Running onto the leader stops the tape.
                if (on_leader && !was_leader && mode != REWIND && mode != STOPPING) begin
                    mode        <= STOPPING;
                    timer       <= 10'(COAST);
                    boot_read   <= 1'b0;
                    write_ready <= 1'b0;
                    hold_full   <= 1'b0;
                end
            end

            if (write && write_ready) begin
                hold        <= write_data;
                hold_full   <= 1'b1;
                write_ready <= 1'b0;
            end

            if (tstop || (cpu_halt && !restarting)) begin
                if (mode == READ || mode == REWIND || mode == WLEAD || mode == WDATA) begin
                    mode  <= STOPPING;
                    timer <= 10'(COAST);
                end
                write_ready <= 1'b0;
                hold_full   <= 1'b0;
                boot_read   <= 1'b0;
            end
            if (deck1) deck <= 1'b0;
            if (deck2) deck <= 1'b1;
            if ((rbk || sf || bsp || sb) && in_place[deck]) begin
                mode        <= READ;
                reverse     <= bsp || sb;
                stop_at_gap <= rbk || bsp;
                timer       <= 10'(READ_DELAY);
            end
            if (wbk && in_place[deck] && !write_protect[deck]) begin
                mode        <= WLEAD;
                reverse     <= 1'b0;
                timer       <= 10'(WRITE_LEAD);
                write_ready <= 1'b1;
                hold_full   <= 1'b0;
            end
            if (rewind && in_place[deck]) begin
                mode    <= REWIND;
                reverse <= 1'b1;
            end
            if (restart) begin
                deck        <= 1'b0;
                boot_read   <= 1'b1;
                stop_at_gap <= 1'b1;
                reverse     <= 1'b1;
                mode        <= in_place[0] ? REWIND : IDLE;
            end
            if (rbk || sf || bsp || sb || wbk || rewind || restart) begin
                was_leader <= 1'b1;      // a move off the leader is allowed
                read_ready <= 1'b0;
                gap        <= 1'b0;
                seen       <= 1'b0;
                locked     <= 1'b0;
                window     <= 13'd0;
                count      <= 4'd0;
            end
            for (int i = 0; i < 2; i++) if (!in_place[i]) pos[i] <= 22'(LEADER + 64);
            if (!in_place[deck]) mode <= IDLE;
        end
    end

    // The manual says DECK READY is false on the clear leader. The gate on the
    // demodulator drawing has no such input, and the 1971 operating system waits
    // for DECK READY after a rewind before it writes, so it is true here.
    assign status = {1'b0, in_place[deck], 1'b0, gap, write_ready, read_ready,
                     in_place[deck] && on_leader,
                     in_place[deck] && !moving};
endmodule
