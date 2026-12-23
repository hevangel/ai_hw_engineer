// Display control logic (drawing 03-1-01-0011): 12 lines of 80 characters.
//
// The refresh memory is 1024 seven-bit cells of recirculating 1405s, so the
// processor can only change a cell as it passes: a write, an erase or a
// roll-up waits for the beam, and CRT WRITE READY stays false until then.
//
// Beam timing: 14.9 MHz / 2 dot clock; seven dots up and seven back make one
// column; seven columns (five shown) make a character of 13.15 us; 96
// character times make a line, the last 16 being horizontal retrace with the
// memory held. After line 12 the memory shifts the 64 spare cells round and
// the display waits for the next power-line zero crossing. A roll-up shifts 80
// cells more, and blanks all 144.
//
// The seven dots of a column are produced together instead of serially.
module dp_display #(
    parameter int CLK_HZ  = 4_920_000,
    parameter int LINE_HZ = 60           // 50 on export machines
) (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       running,          // the cursor is off while halted
    input  logic [7:0] data,
    input  logic       write,
    input  logic [3:1] com,              // COM1 control, COM2 horizontal, COM3 line
    output logic       ready,
    output logic       keyboard_light,
    output logic       display_light,
    output logic       cps_7_5,
    // beam
    output logic       beam_valid,       // one pulse per column
    output logic [6:0] beam_char,
    output logic [3:0] beam_line,
    output logic [2:0] beam_column,
    output logic [6:0] beam_dots,
    output logic [6:0] beam_code,        // refresh memory cell behind the column
    output logic       frame_start,
    // observation
    output logic [6:0] cursor_x,
    output logic [3:0] cursor_y,
    output logic       cursor_on
);
    localparam int COLUMN_HZ = 7_450_000 / 14;
    localparam logic [3:0] LAST_LINE = 4'd12;    // the pass over the spare cells

    logic [6:0] cells [1024] /* verilator public_flat_rd */;
    logic [9:0] head;                    // cell at the output of the registers
    logic [6:0] cell_out, rom_dots;

    // ---- column and power-line rate dividers ------------------------------
    logic [23:0] col_acc, line_acc;
    logic        col_tick, crossing;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            col_acc  <= 24'd0;
            line_acc <= 24'd0;
            col_tick <= 1'b0;
            crossing <= 1'b0;
        end else begin
            col_tick <= (col_acc >= 24'(CLK_HZ - COLUMN_HZ));
            col_acc  <= (col_acc >= 24'(CLK_HZ - COLUMN_HZ)) ? col_acc - 24'(CLK_HZ - COLUMN_HZ) : col_acc + 24'(COLUMN_HZ);
            crossing <= (line_acc >= 24'(CLK_HZ - LINE_HZ));
            line_acc <= (line_acc >= 24'(CLK_HZ - LINE_HZ)) ? line_acc - 24'(CLK_HZ - LINE_HZ) : line_acc + 24'(LINE_HZ);
        end
    end

    // ---- scan --------------------------------------------------------------
    logic [2:0] column;
    logic [6:0] x;
    logic [3:0] y;
    logic [7:0] spare;
    logic       scanning, waiting, spare_pass, char_end, line_end, shift, visible, match;
    logic [2:0] frames;

    assign spare_pass = (y == LAST_LINE);
    assign visible    = scanning && !spare_pass && (x < 7'd80);
    assign char_end   = scanning && col_tick && (column == 3'd6);
    assign line_end   = char_end && !spare_pass && (x == 7'd95);
    assign shift      = char_end && (visible || spare_pass);
    assign match      = visible && (x == cursor_x) && (y == cursor_y);

    // ---- pending operations ------------------------------------------------
    logic       write_pending, eol_pending, eof_pending, roll_pending, erasing_line, erasing_frame, rolling;
    logic [6:0] hold;
    logic       blank;

    assign ready = !(write_pending || eol_pending || eof_pending || roll_pending || erasing_line || erasing_frame || rolling);
    assign blank = (match && (eol_pending || eof_pending)) || (visible && erasing_line)
                || erasing_frame || (rolling && spare_pass);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            column         <= 3'd0;
            x              <= 7'd0;
            y              <= 4'd0;
            spare          <= 8'd0;
            head           <= 10'd0;
            scanning       <= 1'b0;
            waiting        <= 1'b0;
            frames         <= 3'd0;
            frame_start    <= 1'b0;
            cursor_x       <= 7'd0;
            cursor_y       <= 4'd0;
            cursor_on      <= 1'b0;
            keyboard_light <= 1'b0;
            display_light  <= 1'b0;
            hold           <= 7'd0;
            write_pending  <= 1'b0;
            eol_pending    <= 1'b0;
            eof_pending    <= 1'b1;       // CLEAR DISPLAY at power-on
            roll_pending   <= 1'b0;
            erasing_line   <= 1'b0;
            erasing_frame  <= 1'b0;
            rolling        <= 1'b0;
        end else begin
            frame_start <= 1'b0;
            if (crossing) waiting <= 1'b1;    // Z36 latch: remember the crossing
            if (!scanning && waiting) begin
                scanning    <= 1'b1;
                waiting     <= 1'b0;
                column      <= 3'd0;
                x           <= 7'd0;
                y           <= 4'd0;
                spare       <= 8'd0;
                frames      <= frames + 3'd1;
                frame_start <= 1'b1;
            end

            if (scanning && col_tick) column <= char_end ? 3'd0 : column + 3'd1;
            if (shift) begin
                head <= head + 10'd1;
                if (match) begin
                    write_pending <= 1'b0;
                    if (eol_pending) erasing_line  <= (x != 7'd79);
                    if (eof_pending) erasing_frame <= 1'b1;
                    eol_pending <= 1'b0;
                    eof_pending <= 1'b0;
                end
                if (visible && (x == 7'd79)) erasing_line <= 1'b0;
            end
            if (char_end && !spare_pass) x <= line_end ? 7'd0 : x + 7'd1;
            if (line_end) begin
                y <= y + 4'd1;
                if (y == LAST_LINE - 4'd1) begin
                    rolling      <= roll_pending;
                    roll_pending <= 1'b0;
                end
            end
            if (char_end && spare_pass) begin
                spare <= spare + 8'd1;
                if (spare == (rolling ? 8'd143 : 8'd63)) begin
                    scanning      <= 1'b0;
                    rolling       <= 1'b0;
                    erasing_frame <= 1'b0;
                end
            end

            if (write) begin
                hold          <= data[6:0];
                write_pending <= 1'b1;
            end
            if (com[2]) cursor_x <= data[6:0];
            if (com[3]) cursor_y <= data[3:0];
            if (com[1]) begin
                if (data[1]) eol_pending  <= 1'b1;
                if (data[2]) eof_pending  <= 1'b1;
                if (data[3]) roll_pending <= 1'b1;
                cursor_on      <= data[4];
                keyboard_light <= data[5];
                display_light  <= data[6];
            end
        end
    end

    // ---- refresh memory and character generator ----------------------------
`ifndef SYNTHESIS
`ifndef FORMAL
    initial for (int i = 0; i < 1024; i++) cells[i] = 7'o040;
`endif
`endif
    assign cell_out = cells[head];
    always_ff @(posedge clk) begin
        if (shift && blank) cells[head] <= 7'o040;
        else if (shift && match && write_pending) cells[head] <= hold;
    end

    dp_char_rom u_rom (.code(cell_out), .column, .dots(rom_dots));

    // The cursor is a solid block that alternates with the character.
    assign cps_7_5 = frames[2];
    always_ff @(posedge clk) begin
        beam_valid <= rst_n && visible && col_tick;
        if (visible && col_tick) begin
            beam_char   <= x;
            beam_line   <= y;
            beam_column <= column;
            beam_code   <= cell_out;
            beam_dots   <= (column > 3'd4) ? 7'd0
                         : (match && cursor_on && running && cps_7_5) ? 7'h7f : rom_dots;
        end
    end

    logic unused;
    assign unused = data[7];
`ifdef FORMAL
    logic past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_ff @(posedge clk) if (!past) assume (!rst_n);
    // Ghost: the cell at the outputs when the frame began.
    logic [9:0] base;
    always_ff @(posedge clk) begin
        if (!rst_n) base <= 10'd0;
        else if (!scanning && waiting) base <= head;
    end
    (* anyconst *) logic [9:0] any_cell;
    always_ff @(posedge clk) if (past && rst_n && $past(rst_n)) begin
        assert (column <= 3'd6 && x <= 7'd95 && y <= LAST_LINE);
        assert (spare <= 8'd144 && (spare_pass || spare == 8'd0));
        assert (!spare_pass || x == 7'd0);
        assert (!rolling || (scanning && spare_pass));
        assert (!scanning || spare <= (rolling ? 8'd143 : 8'd63));
        // Screen place (x, y) always shows cell base + 80 y + x.
        if (scanning) assert (head == 10'(base + 10'd80 * 10'(y) + (spare_pass ? 10'(spare) : 10'(x < 7'd80 ? x : 7'd80))));
        // A cell changes only as it passes the beam, for a write at the cursor or an erase.
        if (cells[any_cell] != $past(cells[any_cell])) begin
            assert ($past(shift) && $past(head) == any_cell);
            assert ($past(blank) || ($past(match) && $past(write_pending)));
            assert (!$past(ready) );
        end
        cover (match && shift && write_pending);
    end
`endif
endmodule
