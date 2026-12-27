// MCM/70 digital cassette drive model. Source: spec/spec.md "Cassette".
//
// One MFE 250 drive: a linear tape of 9-bit cells (8 data bits plus a "noise"
// marker for cells never written), a write head, a read head 11 cells behind
// it, a USRT-style status byte and a speed/direction register. The firmware
// talks to the selected drive through:
//   OUT 10 (speed)  bit 4 write-enable, bits 2:0 movement
//   OUT 11 (data)   write the accumulator at the write head, then move
//   INP 2  (status) the status byte
//   INP 3  (data)   read the cell at the read head, clear "data available"
//
// Tape movement is driven by executed instructions (one move tick per
// retired instruction; a cell is crossed every 82 ticks), following the
// MCM70E-derived timing model: the original was software-timed against the
// 8008's speed, so this is an APPROXIMATION of the analog transport, not a
// model of it (spec/spec.md A4).
module mcm70_tape_drive #(
    parameter integer LENGTH = 16384
) (
    input  logic        clk,
    input  logic        rst_n,
    // selected drive
    input  logic        selected,
    // firmware writes
    input  logic        speed_write,
    input  logic [4:0]  speed_value,   // OUT 10 bits 4:0 (write enable, movement)
    input  logic        data_write,
    input  logic [7:0]  data_value,
    input  logic        data_read,
    output logic [7:0]  status_out,
    output logic [7:0]  data_out,
    // one tick per retired CPU instruction
    input  logic        move_tick,
    // host side
    input  logic        loaded,
    input  logic        host_write,
    input  logic [13:0] host_addr,
    input  logic [7:0]  host_data,
    output logic [7:0]  host_read,
    output logic [13:0] w_head,
    output logic [7:0]  status
);
    localparam [13:0] DELTA = 14'd11;
    localparam [14:0] LENGTH15 = LENGTH[14:0];
    localparam integer MOVE_MAX = 82;

    logic [8:0] cells [0:LENGTH-1];
    logic [4:0] speed_r;
    logic [7:0] status_r;
    logic [13:0] head;
    logic [6:0] move_clock;

    assign w_head = head;
    assign status = status_r;
    assign status_out = status_r;
    assign data_out = cells[head - DELTA][7:0];
    assign host_read = cells[host_addr][7:0];

    // Signed number of cells crossed per movement step. Speed codes in the
    // low three bits: 3 = forward, 5 = reverse; bit 3 selects fast (4 cells)
    // over slow (1 cell). Codes 0 and 0x10 halt the tape.
    logic signed [3:0] move_step;
    always_comb begin
        move_step = 4'sd0;
        if (speed_r[2:0] == 3'b011) move_step = speed_r[3] ? 4'sd4 : 4'sd1;
        if (speed_r[2:0] == 3'b101) move_step = speed_r[3] ? -4'sd4 : -4'sd1;
    end

    function automatic [13:0] tape_step(input [13:0] h,
                                       input signed [3:0] step);
        logic signed [16:0] next;
        begin
            next = $signed({3'b000, h}) + $signed({{13{step[3]}}, step});
            if (next < $signed(17'(DELTA))) tape_step = DELTA;
            else if (next >= $signed(17'(LENGTH15))) tape_step = LENGTH15[13:0] - 14'd1;
            else tape_step = next[13:0];
        end
    endfunction

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            speed_r <= 5'h00;
            status_r <= 8'h05;   // cassette unloaded + data pause
            head <= DELTA;
            move_clock <= 0;
        end else begin
            if (host_write) cells[host_addr] <= {1'b0, host_data};
            if (loaded && status_r[2]) begin
                status_r <= 8'hC0;   // mounted and ready
                head <= DELTA;
            end
            if (selected) begin
                if (speed_write) begin
                    speed_r <= speed_value[4:0];
                    if (speed_value[0]) begin
                        // reset USRT request: clear receive flags, set TBMT
                        status_r <= (status_r & 8'h87) | 8'h40;
                    end
                end
                if (data_write && speed_r[4] && speed_r[2:0] != 3'd0) begin
                    if ({1'b0, head} < LENGTH15[14:0]) cells[head] <= {1'b0, data_value};
                    move_clock <= 0;
                    head <= tape_step(head, move_step);
                end else if (move_tick && speed_r[2:0] != 3'd0) begin
                    if (move_clock >= 7'(MOVE_MAX - 1)) begin
                        move_clock <= 0;
                        if ({1'b0, head} >= {1'b0, DELTA} && {1'b0, head} < LENGTH15) begin
                            if (cells[head - DELTA][8])
                                status_r <= status_r | 8'h01;
                            else
                                status_r <= (status_r & 8'hFE) | 8'hC0;
                        end
                        head <= tape_step(head, move_step);
                    end else begin
                        move_clock <= move_clock + 1;
                    end
                end
                if (data_read) status_r <= status_r & 8'h7F;
            end
        end
    end
endmodule

