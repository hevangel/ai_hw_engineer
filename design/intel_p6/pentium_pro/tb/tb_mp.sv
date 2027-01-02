// All 15 legal physical IDs share one atomic, round-robin APIC bus.
// The sender consumes its grant locally and every other agent sees it.
module tb_mp;
    import p6_pkg::*;
    logic clk = 0, rst_n, error;
    logic [14:0] bsp, active, shutdown, request, hit, grant, receive_v;
    apic_msg_t [14:0] msg;
    apic_msg_t bus;
    logic [1:0] status;
    for (genvar i = 0; i < 15; i++) begin : agents
        p6_mp dut (.clk, .rst_n, .elect(1'b1), .application_processor(1'b0),
            .mp_error(error), .apic_id(4'(i)), .bsp(bsp[i]), .active(active[i]),
            .mp_shutdown(shutdown[i]), .tx_valid(request[i]), .rx_hit(hit[i]),
            .tx_msg(msg[i]), .tx_ready(grant[i]), .rx_valid(receive_v[i]),
            .tx_status(status), .rx_msg(bus));
    end
    task automatic tick;
        #1; clk = 1; #1; clk = 0; #1;
    endtask
    task automatic init;
        rst_n = 0; error = 0; status = 0; grant = 0; receive_v = 0; bus = '0;
        tick(); rst_n = 1; tick();
        if (!(&request) || !(&active) || |shutdown || |bsp) $fatal(1, "initial state");
    endtask
    task automatic send(input int sender, input logic last);
        grant = 15'b1 << sender;
        receive_v = ~grant;
        bus = msg[sender];
        #1;
        if (!request[sender] || bus != {7'b0, 8'h0f, last ? 4'h1 : 4'h4, 4'(sender)})
            $fatal(1, "bad boot command from %d", sender);
        if (hit != receive_v) $fatal(1, "unacknowledged broadcast");
        tick(); grant = 0; receive_v = 0;
    endtask
    task automatic check_failure;
        grant = '1; receive_v = 0; error = 0; status = 0;
        repeat (3) begin
            tick();
            if (!(&shutdown) || !(&active) || |request) $fatal(1, "shutdown escaped");
        end
    endtask
    initial begin
        for (int first = 0; first < 15; first++) begin
            init();
            for (int j = 0; j < 15; j++) begin
                repeat (j % 4) tick();
                send((first + j) % 15, 0);
                if (bsp != (15'b1 << first) || !(&active) || |shutdown)
                    $fatal(1, "premature completion or wrong bootstrap role");
            end
            if (request != bsp) $fatal(1, "only the winner can send FIPI");
            repeat (5) tick();
            send(first, 1);
            tick();
            if (|active || |request || |shutdown || bsp != (15'b1 << first))
                $fatal(1, "final role assignment");
        end
        // Checksum failure at FIPI, including the winning sender.
        init();
        for (int j = 0; j < 15; j++) send(j, 0);
        error = 1; send(0, 1); check_failure();
        // Replayed BIPI and FIPI from an agent other than the winner.
        init(); send(3, 0); receive_v = '1; tick(); check_failure();
        init();
        for (int j = 0; j < 15; j++) send(j, 0);
        bus.vector = 8'h11; receive_v = '1; tick(); check_failure();
        // No acceptance on the transmit side, with a global error
        // indication to the other agents.
        init(); status = 2; error = 1; send(4, 0); check_failure();
        $display("PASS: 15 MP election orders and four shutdown cases");
        $finish;
    end
endmodule
