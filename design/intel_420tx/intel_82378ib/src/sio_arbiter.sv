// 82378IB internal PCI arbiter (data book 5.2): two requesters per bank,
// banks 0 and 1 feeding bank 2. Each bank is fixed (42h bits 2-0) or
// rotating (bits 6-4).
//   req/gnt bit 0: the SIO itself, 1: REQ0#, 2: CPUREQ#, 3: REQ1#
`default_nettype none
module sio_arbiter (
    input  wire logic       clk,
    input  wire logic       rst_n,
    input  wire logic [7:0] papc,        // register 42h
    input  wire logic       park,        // 41h bit 2: park on the CPU
    input  wire logic [3:0] req,
    input  wire logic       frame,       // FRAME# asserted
    input  wire logic       irdy,        // IRDY# asserted
    output logic [3:0]      gnt
);
    logic [2:0] sel;                     // current priority of banks 2, 1, 0
    logic [3:0] win;

    logic [1:0] w0, w1;                  // one-hot winners inside a bank
    always_comb begin
        w0 = req[1:0];
        if (&req[1:0]) w0 = sel[0] ? 2'b10 : 2'b01;
        w1 = req[3:2];
        if (&req[3:2]) w1 = sel[1] ? 2'b10 : 2'b01;
        if (|w0 && (!sel[2] || !(|w1))) win = {2'b00, w0};
        else win = {w1, 2'b00};
        if (win == 4'h0 && park) win = 4'b0100;
    end

    // A transaction starts when FRAME# goes active.
    logic frame_q, start;
    assign start = frame && !frame_q;

    logic [2:0] toggle;
    assign toggle = {|gnt, |gnt[3:2], |gnt[1:0]} & {3{start}};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sel <= 3'b100; gnt <= 4'h0; frame_q <= 1'b0;
        end else begin
            frame_q <= frame;
            for (int k = 0; k < 3; k++)
                if (!papc[4 + k]) sel[k] <= papc[k];
                // ASSUMPTION A5: a rotating bank toggles whenever a grant
                // through it is used, whichever of its inputs won.
                else if (toggle[k]) sel[k] <= !sel[k];
            // Moving the grant on an idle bus takes one clock with none.
            if (gnt == 4'h0 || gnt == win) gnt <= win;
            else if (frame || irdy) gnt <= win;
            else gnt <= 4'h0;
        end
    end
endmodule
`default_nettype wire
