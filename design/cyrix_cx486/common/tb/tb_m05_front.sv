// Replays the reference model's transactions against cyrix_cx486_m05.
module tb_m05_front #(
    parameter int VARIANT = 0
);
    logic clk = 0, rst_n = 0;
    always #5 clk = !clk;

    logic req_i = 0, we_i = 0, io_i = 0, fetch_i = 0, inta_i = 0, special_i = 0, lock_i = 0;
    logic [31:0] addr_i = 0, wdata_i = 0, rdata_o, b_addr_o, b_wdata_o, b_rdata_i = 0;
    logic [2:0] size_i = 1, b_size_o;
    logic ack_o, b_req_o, b_we_o, b_io_o, b_fetch_o, b_inta_o, b_special_o, b_lock_o;
    logic b_ack_i = 0, cap_valid_i = 0, ken_n_i = 1;
    logic [3:0] cap_mask_i = 0;
    logic [31:0] cap_data_i = 0;
    logic a20m_n_i = 1, flush_n_i = 1, hlda_i = 0, paging_i = 0, cache_disable_i = 0;
    logic real_mode_i = 1;

    cyrix_cx486_m05 #(.VARIANT(VARIANT)) dut (.*);

    logic [7:0] memory [int unsigned];
    function automatic logic [7:0] read_byte(input int unsigned a);
        read_byte = memory.exists(a) ? memory[a] : 8'(a * 7 + (a >> 8) * 13 + 5);
    endfunction

    // Bus responder: capture one clock, acknowledge the next.
    int phase;
    int external;
    always_ff @(posedge clk) begin
        b_ack_i <= 0;
        cap_valid_i <= 0;
        if (!rst_n) phase <= 0;
        else if (b_req_o && !b_ack_i) begin
            phase <= phase + 1;
            if (phase == 1 && !b_we_o && !b_io_o) begin
                logic [3:0] mask;
                logic [31:0] data;
                mask = VARIANT == 0 ? 4'hF : 4'h0;
                for (int k = 0; k < int'(b_size_o); k++)
                    if (VARIANT == 1 && int'(b_addr_o[1:0]) + k < 4)
                        mask |= (int'(b_addr_o[1:0]) + k < 2) ? 4'b0011 : 4'b1100;
                for (int k = 0; k < 4; k++)
                    data[8 * k +: 8] = read_byte({b_addr_o[31:2], 2'(k)});
                cap_valid_i <= 1;
                cap_mask_i <= mask;
                cap_data_i <= data;
            end
            if (phase == 2) begin
                phase <= 0;
                b_ack_i <= 1;
                external <= external + 1;
                if (b_io_o) b_rdata_i <= 32'h5A;
                else begin
                    logic [31:0] data;
                    data = 0;
                    for (int k = 0; k < int'(b_size_o); k++) begin
                        if (b_we_o) memory[b_addr_o + k] = b_wdata_o[8 * k +: 8];
                        else data[8 * k +: 8] = read_byte(b_addr_o + k);
                    end
                    b_rdata_i <= data;
                end
            end
        end
    end

    initial begin
        int file, fields, lines_done, start_count;
        int unsigned kind, addr, size, we, value, pins, want_external, want_data;
        string path;
        if (!$value$plusargs("vectors=%s", path)) $fatal(1, "+vectors is required");
        file = $fopen(path, "r");
        if (file == 0) $fatal(1, "cannot open vectors");
        external = 0;
        lines_done = 0;
        repeat (4) @(posedge clk);
        @(negedge clk) rst_n = 1;
        while (!$feof(file)) begin
            fields = $fscanf(file, "%h %h %h %h %h %h %h %h\n",
                             kind, addr, size, we, value, pins, want_external, want_data);
            if (fields != 8) $fatal(1, "bad vector line %0d", lines_done + 1);
            @(negedge clk);
            a20m_n_i = pins[0]; ken_n_i = pins[1]; flush_n_i = pins[2];
            cache_disable_i = pins[3]; paging_i = pins[4]; real_mode_i = pins[5];
            if (kind == 1) begin
                for (int k = 0; k < 4; k++) memory[addr + k] = value[8 * k +: 8];
                @(negedge clk);
            end else begin
                start_count = external;
                io_i = addr == 'h22 || addr == 'h23;
                lock_i = pins[6] && !io_i;
                addr_i = addr; size_i = 3'(size); we_i = we[0]; wdata_i = value; req_i = 1;
                #1;
                while (!ack_o) @(negedge clk);
                if (!we[0] && rdata_o !== want_data)
                    $fatal(1, "line %0d addr %h: read %h expected %h",
                           lines_done + 1, addr, rdata_o, want_data);
                @(negedge clk);
                req_i = 0; lock_i = 0; io_i = 0;
                if (external - start_count != int'(want_external))
                    $fatal(1, "line %0d addr %h we %0d: %0d bus transactions, expected %0d",
                           lines_done + 1, addr, we, external - start_count, want_external);
            end
            lines_done++;
        end
        $display("PASS: %0d transactions match the reference model", lines_done);
        $finish;
    end
endmodule
