// Both drives plus the device-address decode (OUT 9: 01 printer, C8 tape 0,
// C9 tape 1).
module mcm70_tapes (
    input  logic        clk,
    input  logic        rst_n,
    input  logic [7:0]  selected_device,
    input  logic        speed_write,
    input  logic [4:0]  speed_value,
    input  logic        data_write,
    input  logic [7:0]  data_value,
    input  logic        data_read,
    output logic [7:0]  status_out,
    output logic [7:0]  data_out,
    input  logic        move_tick,
    input  logic        tape0_loaded,
    input  logic        tape1_loaded,
    input  logic        tape0_host_write,
    input  logic [13:0] tape0_host_addr,
    input  logic [7:0]  tape0_host_data,
    output logic [7:0]  tape0_host_read,
    input  logic        tape1_host_write,
    input  logic [13:0] tape1_host_addr,
    input  logic [7:0]  tape1_host_data,
    output logic [7:0]  tape1_host_read,
    output logic [7:0]  tape0_status,
    output logic [7:0]  tape1_status,
    output logic [13:0] tape0_head,
    output logic [13:0] tape1_head
);
    logic sel0, sel1;
    logic [7:0] st0, st1, d0, d1;

    assign sel0 = selected_device == 8'hC8;
    assign sel1 = selected_device == 8'hC9;

    mcm70_tape_drive tape0 (
        .clk, .rst_n, .selected(sel0),
        .speed_write, .speed_value, .data_write, .data_value,
        .data_read,
        .status_out(st0), .data_out(d0), .move_tick,
        .loaded(tape0_loaded),
        .host_write(tape0_host_write), .host_addr(tape0_host_addr),
        .host_data(tape0_host_data), .host_read(tape0_host_read),
        .w_head(tape0_head), .status(tape0_status)
    );

    mcm70_tape_drive tape1 (
        .clk, .rst_n, .selected(sel1),
        .speed_write, .speed_value, .data_write, .data_value,
        .data_read,
        .status_out(st1), .data_out(d1), .move_tick,
        .loaded(tape1_loaded),
        .host_write(tape1_host_write), .host_addr(tape1_host_addr),
        .host_data(tape1_host_data), .host_read(tape1_host_read),
        .w_head(tape1_head), .status(tape1_status)
    );

    always_comb begin
        status_out = 8'h00;
        data_out = 8'h00;
        if (sel0) begin status_out = st0; data_out = d0; end
        if (sel1) begin status_out = st1; data_out = d1; end
    end
endmodule
