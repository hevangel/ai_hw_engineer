// Decoder board (drawing 03-1-01-0017), external command decoding, and the
// interface bus: device selection and the status/data choice each device makes.
//
// Every command is one pulse at the start of the execution word; the
// accumulator holds its value on the output bus for the whole word.
module dp_interface (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        ex_strobe,
    input  logic [4:0]  ex_code,
    input  logic        input_strobe,
    input  logic [7:0]  a,
    // commands to the addressed screen/keyboard
    output logic        crt_write,
    output logic [3:1]  crt_com,
    // cassette commands (not qualified by the address on the original)
    output logic        tape_write,
    output logic        deck1, deck2, rbk, wbk, bsp, sf, sb, rewind, tstop,
    // speaker
    output logic        beep, click,
    // INPUT
    input  logic [7:0]  tape_status, tape_data, crt_status, key_data,
    output logic        tape_data_taken,
    output logic        key_data_taken,
    output logic [7:0]  a_in,
    // other addresses
    output logic [7:0]  ext_address,
    output logic        ext_command,   // any command, for external devices
    input  logic [7:0]  ext_in
);
    localparam logic [7:0] TAPE_ADDRESS = 8'o360, CRT_ADDRESS = 8'o341;

    logic strobe_q, input_q, sense_data, go, taken, tape_sel, crt_sel;
    logic [31:0] cmd;

    assign go    = ex_strobe && !strobe_q;
    assign taken = input_q && !input_strobe;          // end of the read strobe
    assign cmd   = go ? (32'd1 << ex_code) : 32'd0;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            strobe_q    <= 1'b0;
            input_q     <= 1'b0;
            sense_data  <= 1'b0;
            ext_address <= 8'd0;
        end else begin
            strobe_q <= ex_strobe;
            input_q  <= input_strobe;
            if (cmd[8]) begin              // EX ADR also returns the device to status
                ext_address <= a;
                sense_data  <= 1'b0;
            end
            if (cmd[9])  sense_data <= 1'b0;
            if (cmd[10]) sense_data <= 1'b1;
        end
    end

    assign tape_sel = (ext_address == TAPE_ADDRESS);
    assign crt_sel  = (ext_address == CRT_ADDRESS);

    assign crt_write  = cmd[11] && crt_sel;
    assign tape_write = cmd[11] && tape_sel;
    assign crt_com    = crt_sel ? cmd[14:12] : 3'd0;
    assign beep   = cmd[20];
    assign click  = cmd[21];
    assign deck1  = cmd[22];
    assign deck2  = cmd[23];
    assign rbk    = cmd[24];
    assign wbk    = cmd[25];
    assign bsp    = cmd[27];
    assign sf     = cmd[28];
    assign sb     = cmd[29];
    assign rewind = cmd[30];
    assign tstop  = cmd[31];
    assign ext_command = go;

    assign tape_data_taken = taken && tape_sel && sense_data;
    assign key_data_taken  = taken && crt_sel && sense_data;
    assign a_in = tape_sel ? (sense_data ? tape_data : tape_status)
                : crt_sel  ? (sense_data ? key_data : crt_status)
                : ext_in;

    // Codes 0-7 decode to INPUT or to spare outputs, 15 is COM4 (no use in
    // this machine) and 26 the WRITE EOF strobe, wired but undocumented.
    logic unused;
    assign unused = ^{cmd[7:0], cmd[19:15], cmd[26]};
`ifdef FORMAL
    logic past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_ff @(posedge clk) if (!past) assume (!rst_n);
    always_ff @(posedge clk) if (past && rst_n) begin
        assert ($onehot0({crt_write, tape_write, crt_com, deck1, deck2, rbk, wbk, bsp, sf, sb, rewind, tstop, beep, click}));
        assert (!(crt_write || |crt_com) || ext_address == CRT_ADDRESS);
        assert (!tape_write || ext_address == TAPE_ADDRESS);
        assert (!(tape_data_taken && key_data_taken));
        // A command is one clock long however long the strobe lasts.
        if ($past(rst_n) && $past(ext_command)) assert (!ext_command);
        if ($past(rst_n) && ext_address != $past(ext_address)) assert ($past(ext_command) && $past(ex_code) == 5'd8);
        cover (tape_data_taken);
        cover (crt_com[3]);
    end
`endif
endmodule
