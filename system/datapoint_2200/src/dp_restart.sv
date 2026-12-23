// Keyboard logic (drawing 03-1-01-0021 sheet 2), RESTART and reboot loader.
//
// RESTART, or a halt or power-up with the automatic-restart tab punched out,
// halts the processor, clears P, rewinds deck 1 and reads its first record
// into memory from address 0 as it passes, with no program involved. The end
// of the record clears P again and starts the processor.
module dp_restart (
    input  logic clk,
    input  logic rst_n,
    input  logic restart_key,
    input  logic auto_tab,        // tab punched on the cassette in deck 1
    input  logic halted,
    // cassette
    output logic start,           // one pulse: select deck 1, rewind, read a block
    output logic active,          // REBOOT
    input  logic tape_flag,       // a character is in the tape data register
    input  logic tape_gap,        // end of the record
    output logic tape_taken,
    input  logic [7:0] tape_data,
    // processor and memory
    input  logic word_select,
    input  logic phi_reg,
    input  logic strobe2,
    output logic reset_p,
    output logic halt,
    output logic mem_write,       // MEMORY WRITE READY
    output logic mem_data,
    output logic inc_p,
    output logic eor
);
    logic key_q, pending, ws_q, trigger;
    logic [2:0] eor_q;            // the processor starts just after EOR REBOOT
    logic [7:0] shift;

    assign trigger = (restart_key && !key_q) || (auto_tab && halted && !active && !eor && eor_q == 3'd0);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            key_q     <= 1'b0;
            eor_q     <= 3'd0;
            active    <= 1'b0;
            start     <= 1'b0;
            pending   <= 1'b0;
            mem_write <= 1'b0;
            ws_q      <= 1'b0;
            shift     <= 8'd0;
            eor       <= 1'b0;
            tape_taken <= 1'b0;
        end else begin
            key_q      <= restart_key;
            eor_q      <= {eor_q[1:0], eor};
            ws_q       <= word_select;
            start      <= trigger;
            eor        <= 1'b0;
            tape_taken <= 1'b0;
            if (trigger) begin
                active    <= 1'b1;
                pending   <= 1'b0;
                mem_write <= 1'b0;
            end else if (active) begin
                if (tape_flag && !pending && !mem_write) begin
                    pending    <= 1'b1;
                    shift      <= tape_data;
                    tape_taken <= 1'b1;
                end
                // Store in the next word that passes at address P.
                if (word_select && !ws_q && pending) begin
                    mem_write <= 1'b1;
                    pending   <= 1'b0;
                end
                if (mem_write && phi_reg) shift <= {1'b0, shift[7:1]};
                if (!word_select) mem_write <= 1'b0;
                if (tape_gap && !pending && !mem_write && !tape_flag) begin
                    active <= 1'b0;
                    eor    <= 1'b1;
                end
            end
        end
    end

    assign reset_p  = start;
    assign halt     = restart_key || active;
    assign mem_data = mem_write && shift[0];
    assign inc_p    = mem_write && strobe2;
`ifdef FORMAL
    logic past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_ff @(posedge clk) if (!past) assume (!rst_n);
    always_ff @(posedge clk) if (past && rst_n && $past(rst_n)) begin
        assert (active || !(mem_write || pending));            // memory is written only while rebooting
        assert (!(mem_write && pending));
        if (eor) assert ($past(active) && !active);            // the processor starts only from a finished load
        if (inc_p) assert (mem_write);
        if ($fell(active)) assert (eor);
        if ($past(eor) && !$past(restart_key)) assert (!start || $past(trigger));
        if ($past(eor, 1) && !(restart_key)) assert (!trigger);    // no new restart before the program starts
        cover (eor && $past(tape_gap));
        cover (inc_p);
    end
`endif
endmodule
