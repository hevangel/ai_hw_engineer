// The PCI master posted write buffer (data book 5.6.2): one dword of a memory
// write, taken at once and then written to the ISA bus a byte or word at a
// time. Other accesses are retried while it is full.
`default_nettype none
module sio_pwb (
    input  wire logic        clk,
    input  wire logic        rst_n,

    input  wire logic        load,         // one clock
    input  wire logic [23:2] load_addr,
    input  wire logic [3:0]  load_be,
    input  wire logic [31:0] load_data,
    input  wire logic        load_bios,
    output logic             full,

    output logic             isa_req,      // held until isa_ack
    output logic             isa_word,
    output logic             isa_bios,
    output logic [23:0]      isa_addr,
    output logic [15:0]      isa_wdata,
    input  wire logic        isa_ack
);
    logic [23:2] addr;
    logic [3:0]  be;                       // lanes still to write
    logic [31:0] data;
    logic        bios, gap;

    logic [1:0] lane, hi;
    always_comb begin
        lane = 2'd0;
        for (int i = 3; i >= 0; i--)
            if (be[i]) lane = 2'(i);
    end
    assign hi = {lane[1], 1'b1};

    assign full      = be != 4'h0;
    assign isa_req   = full && !gap;
    assign isa_word  = !lane[0] && be[hi];
    assign isa_bios  = bios;
    assign isa_addr  = {addr, lane};
    assign isa_wdata = {data[8*hi +: 8], data[8*lane +: 8]};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            addr <= 22'h0; be <= 4'h0; data <= 32'h0; bios <= 1'b0; gap <= 1'b0;
        end else begin
            gap <= isa_ack && isa_req;
            if (load) begin
                addr <= load_addr; be <= load_be; data <= load_data;
                bios <= load_bios;
            end else if (isa_req && isa_ack) begin
                be[lane] <= 1'b0;
                if (isa_word) be[hi] <= 1'b0;
            end
        end
    end
`ifdef FORMAL
    // every enabled byte of a posted dword goes out exactly once, unchanged;
    // kept here so that induction can see the lanes
    (* anyconst *) logic [1:0] f_lane;
    logic       f_owed = 1'b0;
    logic [7:0] f_value;
    logic       f_writes;
    assign f_writes = isa_req && isa_ack
                      && (lane == f_lane || isa_word && hi == f_lane);
    always @(posedge clk) begin
        if (!rst_n) f_owed <= 1'b0;
        else if (load && load_be[f_lane]) begin
            f_owed <= 1'b1;
            f_value <= load_data[8*f_lane +: 8];
        end else if (f_writes && !load) f_owed <= 1'b0;
        if (rst_n) begin
            assert (f_owed == be[f_lane]);
            if (f_owed) assert (data[8*f_lane +: 8] == f_value);
        end
    end
`endif
endmodule
`default_nettype wire
