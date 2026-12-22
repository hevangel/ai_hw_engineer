// Pin-level bench for the Cx486SLC (define SLC) and Cx486DLC tops.
module tb_m05;
    logic clk = 0, rst_n = 0;
    always #5 clk = !clk;

    logic ads_n, mio_o, dc_o, wr_o, lock_n, d_oe, hlda, halted_o, shutdown_o;
    logic ready_n = 1, hold = 0, ken_n = 1, flush_n = 1, a20m_n = 1;
    logic [1791:0] dbg_state_o;
    logic [31:0] bus_addr;       // byte address of the addressed word
    logic [3:0] lanes;           // active byte lanes of a 32-bit word at bus_addr
    logic [31:0] wr_data, rd_data;

`ifdef SLC
    logic [23:1] a_o;
    logic bhe_n, ble_n;
    logic [15:0] d_o, d_i;
    cyrix_cx486slc dut (
        .cp_present_i(1'b0), .pereq_i(1'b0), .busy_n(1'b1), .error_n(1'b1),
        .intr_i(1'b0), .nmi_i(1'b0), .*);
    assign bus_addr = {8'b0, a_o[23:2], 2'b00};
    assign lanes = a_o[1] ? {!bhe_n, !ble_n, 2'b00} : {2'b00, !bhe_n, !ble_n};
    assign wr_data = {d_o, d_o};
    // The part ignores BHE#/BLE# for fills, so drive the whole word.
    assign d_i = a_o[1] ? rd_data[31:16] : rd_data[15:0];
`else
    logic [31:2] a_o;
    logic [3:0] be_n;
    logic [31:0] d_o, d_i;
    cyrix_cx486dlc dut (
        .bs16_n(1'b1), .cp_present_i(1'b0), .pereq_i(1'b0), .busy_n(1'b1), .error_n(1'b1),
        .intr_i(1'b0), .nmi_i(1'b0), .*);
    assign bus_addr = {a_o, 2'b00};
    assign lanes = ~be_n;
    assign wr_data = d_o;
    assign d_i = rd_data;
`endif

    logic [7:0] ram [0:(1 << 21) - 1];
    logic [7:0] rom [0:65535];
    logic [31:0] watch_addr;
    logic [15:0] watch_count;
    int results, hold_left, flush_left;
    string rom_path;

    wire is_rom = bus_addr[23:16] == 8'hFF || bus_addr[31:16] == 16'h000F;
    function automatic logic [7:0] mem_byte(input int k);
        mem_byte = is_rom ? rom[{bus_addr[15:2], 2'(k)}] : ram[{bus_addr[20:2], 2'(k)}];
    endfunction

    wire [15:0] io_port = {bus_addr[15:2], lanes[0] ? 2'd0 : lanes[1] ? 2'd1 : lanes[2] ? 2'd2 : 2'd3};

    always_comb begin
        rd_data = {mem_byte(3), mem_byte(2), mem_byte(1), mem_byte(0)};
        if (!mio_o) begin
            rd_data = 32'hA5A5_A5A5;
            if (bus_addr[15:0] == 16'h00E4) rd_data = {watch_count, watch_count};
        end
    end

`ifdef SLC
    // Expected reports: a dword takes two word cycles on the 16-bit bus.
    localparam int N = 40;
    logic [31:0] expected [N] = '{
        32'h0000_0410, 32'h6000_0010, 32'h02, 32'h0D00_0000, 32'h00, 32'h0F, 32'hA5, 32'hA5,
        32'd4, 32'h00, 32'd2, 32'h5566_7788, 32'd0, 32'h5566_7788, 32'hCAFE_F00D, 32'd2,
        32'd0, 32'd4, 32'd3, 32'hCAFE_F00D, 32'h0102_0304, 32'd4, 32'd4, 32'd4,
        32'd4, 32'd1, 32'd1, 32'd3, 32'd2, 32'd0, 32'd2, 32'd4,
        32'h0BAD_CAFE, 32'h1234_5678, 32'h9999_0000, 32'hAAAA_5555,
        32'h4433_2211, 32'h0005_0008, 32'h09, 32'h600D_C0DE};
`else
    localparam int N = 40;
    logic [31:0] expected [N] = '{
        32'h0000_0420, 32'h0000_0010, 32'h02, 32'h0D00_0000, 32'h00, 32'h0F, 32'hA5, 32'hA5,
        32'd2, 32'h00, 32'd1, 32'h5566_7788, 32'd0, 32'h5566_7788, 32'hCAFE_F00D, 32'd1,
        32'd0, 32'd2, 32'd2, 32'hCAFE_F00D, 32'h0102_0304, 32'd2, 32'd2, 32'd2,
        32'd2, 32'd1, 32'd1, 32'd1, 32'd1, 32'd0, 32'd1, 32'd2,
        32'h0BAD_CAFE, 32'h1234_5678, 32'h9999_0000, 32'hAAAA_5555,
        32'h4433_2211, 32'h0005_0008, 32'h09, 32'h600D_C0DE};
`endif

    logic in_t2;
    logic [2:0] waits;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            in_t2 <= 0; ready_n <= 1; watch_count <= 0; watch_addr <= '1;
            results <= 0; hold_left <= 0; flush_left <= 0; hold <= 0; flush_n <= 1;
            ken_n <= 1; a20m_n <= 1; waits <= 0;
        end else begin
            if (hold_left != 0) begin
                if (hlda) begin
                    hold_left <= hold_left - 1;
                    if (hold_left == 1) hold <= 0;
                end
            end
            if (flush_left != 0) begin
                flush_left <= flush_left - 1;
                if (flush_left == 1) flush_n <= 1;
            end
            ready_n <= 1;
            if (!ads_n) in_t2 <= 1;
            // One wait state on every cycle.
            if (in_t2 && ready_n) begin
                waits <= waits + 1;
                if (waits == 1) begin ready_n <= 0; waits <= 0; end
            end
            if (in_t2 && !ready_n) begin
                in_t2 <= 0;
                if (mio_o && !wr_o && bus_addr == watch_addr) watch_count <= watch_count + 1;
                if (mio_o && wr_o && dc_o && !is_rom)
                    for (int k = 0; k < 4; k++)
                        if (lanes[k]) ram[{bus_addr[20:2], 2'(k)}] <= wr_data[8 * k +: 8];
                if (!mio_o && wr_o) io_write();
            end
        end
    end

    logic [31:0] io_acc;
    task automatic io_write();
        // 32-bit values arrive as one cycle (DLC) or two word cycles (SLC).
        logic [31:0] value;
        logic complete;
        value = wr_data;
        complete = 1;
`ifdef SLC
        if (lanes == 4'b0011) begin io_acc[15:0] <= d_o; complete = 0; end
        if (lanes == 4'b1100) value = {d_o, io_acc[15:0]};
`endif
        if (lanes == 4'b0100 && io_port == 16'h00EA) begin
            ken_n <= value[16];
            a20m_n <= !value[18];
            if (value[17]) begin flush_n <= 0; flush_left <= 4; end
            if (value[19]) begin hold <= 1; hold_left <= 4; end
        end else if (complete && bus_addr[15:0] == 16'h00E0) begin
            if (results >= N) $fatal(1, "extra report %08x", value);
            if (value !== expected[results])
                $fatal(1, "report %0d: got %08x expected %08x", results + 1, value, expected[results]);
            results <= results + 1;
        end else if (complete && bus_addr[15:0] == 16'h00E4) begin
            watch_addr <= value; watch_count <= 0;
        end else if (complete && bus_addr[15:0] == 16'h00E8) begin
            for (int k = 0; k < 4; k++) ram[21'(watch_addr) + 21'(k)] <= value[8 * k +: 8];
        end
    endtask

    initial begin
        if (!$value$plusargs("rom=%s", rom_path)) $fatal(1, "+rom is required");
        $readmemh(rom_path, rom);
        for (int i = 0; i < (1 << 21); i++) ram[i] = 8'h00;
        repeat (4) @(posedge clk);
        @(negedge clk) rst_n = 1;
        for (int i = 0; i < 400000 && !halted_o; i++) @(posedge clk);
        if (!halted_o || shutdown_o || results != N)
            $fatal(1, "stopped with %0d of %0d reports, halted=%0d shutdown=%0d eip=%08x",
                   results, N, halted_o, shutdown_o, dbg_state_o[8*32 +: 32]);
        $display("PASS: %0d pin-level reports", N);
        $finish;
    end
endmodule
