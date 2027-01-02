// Three electing packages, arbitrary interleaving of grants and stalls.
// Arbitration must deliver each pending BIPI before the winner's FIPI.
module mp_formal import p6_pkg::*; (
    input logic clk, rst_n, bus_error,
    input logic [1:0] choice
);
    logic [2:0] bsp, active, shutdown, request, hit, grant, receive_v;
    apic_msg_t [2:0] msg;
    apic_msg_t bus;
    logic [2:0] sent, winner;
    logic failed, complete;
    always_comb begin
        grant = 0;
        bus = '0;
        for (int i = 0; i < 3; i++) if (choice == i && request[i] && (!sent[i] || &sent)) begin
            grant[i] = 1;
            bus = msg[i];
        end
        receive_v = |grant ? ~grant : 0;
    end
    for (genvar i = 0; i < 3; i++) begin : agents
        p6_mp dut (.clk, .rst_n, .elect(1'b1), .application_processor(1'b0),
            .mp_error(bus_error), .apic_id(4'(i)), .bsp(bsp[i]), .active(active[i]),
            .mp_shutdown(shutdown[i]), .tx_valid(request[i]), .rx_hit(hit[i]),
            .tx_msg(msg[i]), .tx_ready(grant[i]), .rx_valid(receive_v[i]),
            .tx_status(2'b0), .rx_msg(bus));
    end
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sent <= 0; winner <= 0; failed <= 0; complete <= 0;
        end else if (!complete && !failed) begin
            if (bus_error) failed <= 1;
            else if (|grant) begin
                if (!sent) winner <= grant;
                if (&sent) complete <= 1;
                sent <= sent | grant;
            end
        end
    end
    always_comb if (rst_n) begin
        assert (shutdown == {3{failed}});
        assert (active == {3{!complete}});
        assert (hit == receive_v);
        if (complete || failed) assert (!request);
        else assert (request == (~sent | winner));
        if (!failed) assert (bsp == winner);
        if (complete) assert ($onehot(bsp) && &sent);
    end
endmodule
