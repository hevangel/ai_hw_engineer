// MCM/70 keyboard matrix. Source: spec/spec.md "Keyboard".
//
// The MCM/70 keyboard is scanned by the firmware: the CPU writes a column
// mask to INP 0 (one bit per keyboard column, A bits 7..0) and reads back the
// row bits of the key that is pressed in that column. Each key is identified
// by the host character code it carries (MCM/APL code point) and maps to one
// (column mask, row bits) pair. One key is reported per read, like the
// original's single pending-key queue. As in the original's bouncing key
// contacts, one key press is presented for many consecutive reads (the
// firmware debounces by reading the same row repeatedly) and then released.
//
// The table is the key map of the MCM70E-derived model (see spec/spec.md,
// provenance); codes are the emulator's host character codes.
module mcm70_keyboard (
    input  logic       clk,
    input  logic       rst_n,
    // Firmware side: an INP 0 read with the column mask in `col`.
    input  logic       read,        // one-clock pulse
    input  logic [7:0] col,
    output logic [7:0] row,
    // Host side: queue a key by its host character code.
    input  logic       push,
    input  logic [7:0] code,
    output logic       full,
    output logic       empty
);
    localparam integer DEPTH = 64;

    logic [7:0] queue [0:DEPTH-1];
    logic [6:0] wr, rd;
    logic [7:0] pending;   // code at the head of the queue
    logic       pending_valid;
    logic [6:0] repeats;   // reads left for the held key (contact bounce)

    assign full  = wr[6] != rd[6] && wr[5:0] == rd[5:0];
    assign empty = !pending_valid;

    // Pull the next code into `pending` as soon as none is held.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr <= 7'd0;
            rd <= 7'd0;
            pending <= 8'd0;
            pending_valid <= 1'b0;
            repeats <= 7'd0;
        end else begin
            if (push && !full) begin
                queue[wr[5:0]] <= code;
                wr <= wr + 7'd1;
            end
            if (!pending_valid && rd != wr) begin
                pending <= queue[rd[5:0]];
                rd <= rd + 7'd1;
                pending_valid <= 1'b1;
                repeats <= 7'd100;   // the firmware debounces over many reads
            end
            if (read && pending_valid) begin
                if (repeats == 7'd1) pending_valid <= 1'b0;
                else repeats <= repeats - 7'd1;
            end
        end
    end

    logic [7:0] kcol, krow;
    always_comb begin
        kcol = 8'h00;
        krow = 8'h00;
        case (pending)
            8'd2:   begin kcol = 8'h08; krow = 8'h60; end  // INSERT
            8'd3:   begin kcol = 8'hFF; krow = 8'h40; end  // CONTROL
            8'd8:   begin kcol = 8'h01; krow = 8'h02; end  // BACKSPACE
            8'd10:  begin kcol = 8'h02; krow = 8'h01; end  // RETURN
            8'd13:  begin kcol = 8'h02; krow = 8'h01; end  // RETURN
            8'd32:  begin kcol = 8'h08; krow = 8'h20; end  // space
            8'd33:  begin kcol = 8'h40; krow = 8'hA0; end  // !
            8'd34:  begin kcol = 8'h04; krow = 8'h81; end  // "
            8'd35:  begin kcol = 8'h01; krow = 8'hA0; end  // #
            8'd36:  begin kcol = 8'h80; krow = 8'h90; end  // $
            8'd37:  begin kcol = 8'h01; krow = 8'h90; end  // %
            8'd38:  begin kcol = 8'h01; krow = 8'h88; end  // &
            8'd39:  begin kcol = 8'h04; krow = 8'h01; end  // '
            8'd40:  begin kcol = 8'h01; krow = 8'h84; end  // (
            8'd41:  begin kcol = 8'h80; krow = 8'h82; end  // )
            8'd42:  begin kcol = 8'h80; krow = 8'h84; end  // *
            8'd43:  begin kcol = 8'h80; krow = 8'h81; end  // +
            8'd44:  begin kcol = 8'h08; krow = 8'h02; end  // ,
            8'd45:  begin kcol = 8'h01; krow = 8'h01; end  // -
            8'd46:  begin kcol = 8'h10; krow = 8'h01; end  // .
            8'd47:  begin kcol = 8'h08; krow = 8'h01; end  // /
            8'd48:  begin kcol = 8'h80; krow = 8'h02; end  // 0
            8'd49:  begin kcol = 8'h40; krow = 8'h20; end  // 1
            8'd50:  begin kcol = 8'h20; krow = 8'h20; end  // 2
            8'd51:  begin kcol = 8'h01; krow = 8'h20; end  // 3
            8'd52:  begin kcol = 8'h80; krow = 8'h10; end  // 4
            8'd53:  begin kcol = 8'h01; krow = 8'h10; end  // 5
            8'd54:  begin kcol = 8'h80; krow = 8'h08; end  // 6
            8'd55:  begin kcol = 8'h01; krow = 8'h08; end  // 7
            8'd56:  begin kcol = 8'h80; krow = 8'h04; end  // 8
            8'd57:  begin kcol = 8'h01; krow = 8'h04; end  // 9
            8'd58:  begin kcol = 8'h20; krow = 8'h81; end  // :
            8'd59:  begin kcol = 8'h20; krow = 8'h01; end  // ;
            8'd60:  begin kcol = 8'h08; krow = 8'h82; end  // <
            8'd61:  begin kcol = 8'h80; krow = 8'h01; end  // =
            8'd62:  begin kcol = 8'h10; krow = 8'h81; end  // >
            8'd63:  begin kcol = 8'h08; krow = 8'h81; end  // ?
            8'd64:  begin kcol = 8'h20; krow = 8'hA0; end  // @
            8'd65:  begin kcol = 8'h04; krow = 8'hA0; end  // A
            8'd66:  begin kcol = 8'h10; krow = 8'h84; end  // B
            8'd67:  begin kcol = 8'h10; krow = 8'h88; end  // C
            8'd68:  begin kcol = 8'h04; krow = 8'h90; end  // D
            8'd69:  begin kcol = 8'h40; krow = 8'h90; end  // E
            8'd70:  begin kcol = 8'h20; krow = 8'h88; end  // F
            8'd71:  begin kcol = 8'h04; krow = 8'h88; end  // G
            8'd72:  begin kcol = 8'h20; krow = 8'h84; end  // H
            8'd73:  begin kcol = 8'h02; krow = 8'h84; end  // I
            8'd74:  begin kcol = 8'h04; krow = 8'h84; end  // J
            8'd75:  begin kcol = 8'h20; krow = 8'h82; end  // K
            8'd76:  begin kcol = 8'h04; krow = 8'h82; end  // L
            8'd77:  begin kcol = 8'h10; krow = 8'h82; end  // M
            8'd78:  begin kcol = 8'h08; krow = 8'h84; end  // N
            8'd79:  begin kcol = 8'h40; krow = 8'h82; end  // O
            8'd80:  begin kcol = 8'h02; krow = 8'h82; end  // P
            8'd81:  begin kcol = 8'h10; krow = 8'hA0; end  // Q
            8'd82:  begin kcol = 8'h02; krow = 8'h90; end  // R
            8'd83:  begin kcol = 8'h20; krow = 8'h90; end  // S
            8'd84:  begin kcol = 8'h40; krow = 8'h88; end  // T
            8'd85:  begin kcol = 8'h40; krow = 8'h84; end  // U
            8'd86:  begin kcol = 8'h08; krow = 8'h88; end  // V
            8'd87:  begin kcol = 8'h02; krow = 8'hA0; end  // W
            8'd88:  begin kcol = 8'h08; krow = 8'h90; end  // X
            8'd89:  begin kcol = 8'h02; krow = 8'h88; end  // Y
            8'd90:  begin kcol = 8'h10; krow = 8'h90; end  // Z
            8'd91:  begin kcol = 8'h40; krow = 8'h01; end  // [
            8'd94:  begin kcol = 8'h80; krow = 8'h88; end  // ^
            8'd95:  begin kcol = 8'h01; krow = 8'h81; end  // _
            8'd97:  begin kcol = 8'h04; krow = 8'h20; end  // a
            8'd98:  begin kcol = 8'h10; krow = 8'h04; end  // b
            8'd99:  begin kcol = 8'h10; krow = 8'h08; end  // c
            8'd100: begin kcol = 8'h04; krow = 8'h10; end  // d
            8'd101: begin kcol = 8'h40; krow = 8'h10; end  // e
            8'd102: begin kcol = 8'h20; krow = 8'h08; end  // f
            8'd103: begin kcol = 8'h04; krow = 8'h08; end  // g
            8'd104: begin kcol = 8'h20; krow = 8'h04; end  // h
            8'd105: begin kcol = 8'h02; krow = 8'h04; end  // i
            8'd106: begin kcol = 8'h04; krow = 8'h04; end  // j
            8'd107: begin kcol = 8'h20; krow = 8'h02; end  // k
            8'd108: begin kcol = 8'h04; krow = 8'h02; end  // l
            8'd109: begin kcol = 8'h10; krow = 8'h02; end  // m
            8'd110: begin kcol = 8'h08; krow = 8'h04; end  // n
            8'd111: begin kcol = 8'h40; krow = 8'h02; end  // o
            8'd112: begin kcol = 8'h02; krow = 8'h02; end  // p
            8'd113: begin kcol = 8'h10; krow = 8'h20; end  // q
            8'd114: begin kcol = 8'h02; krow = 8'h10; end  // r
            8'd115: begin kcol = 8'h20; krow = 8'h10; end  // s
            8'd116: begin kcol = 8'h40; krow = 8'h08; end  // t
            8'd117: begin kcol = 8'h40; krow = 8'h04; end  // u
            8'd118: begin kcol = 8'h08; krow = 8'h08; end  // v
            8'd119: begin kcol = 8'h02; krow = 8'h20; end  // w
            8'd120: begin kcol = 8'h08; krow = 8'h10; end  // x
            8'd121: begin kcol = 8'h02; krow = 8'h08; end  // y
            8'd122: begin kcol = 8'h10; krow = 8'h10; end  // z
            8'd123: begin kcol = 8'h40; krow = 8'h81; end  // {
            8'd127: begin kcol = 8'h01; krow = 8'h42; end  // DELETE
            default: begin kcol = 8'h00; krow = 8'h00; end
        endcase
    end

    assign row = (pending_valid && (col & kcol) != 8'h00) ? krow : 8'h00;
endmodule
