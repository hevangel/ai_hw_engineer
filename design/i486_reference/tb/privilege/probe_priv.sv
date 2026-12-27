// One DUT, 1 MB of memory, always-ready bus. Loads +img, runs, dumps 500h-55Fh.
module probe_priv;
    logic clk = 0, rst_n = 0;
    logic [7:0] mem [1048576];
    logic halted, stopped;
    int ios = 0;
    function automatic logic [31:0] rd(input logic [31:0] a);
        if (a >= 32'hffff_fff0) return 32'(128'hf4f4f4f4_f4f4f4f4_00000000_008000ea >> (8 * a[3:0]));
        return {mem[a[19:0]+3], mem[a[19:0]+2], mem[a[19:0]+1], mem[a[19:0]]};
    endfunction
`ifdef I286
    logic bus_req, bus_we, bus_io, fault, shut; logic [23:0] a; logic [15:0] wd; logic [7:0] rb;
    // Reset vector FFFFF0h: JMP 0000:8000. One byte per bus request.
    assign rb = a >= 24'hfffff0 ? 8'(128'h00_00_80_00_ea >> (8 * a[3:0])) : mem[a[19:0]];
    intel_80286 dut (.clk, .rst_n, .bus_ready_i(bus_req), .bus_rdata_i(bus_io ? 16'h5a5a : {8'b0, rb}), .intr_i(1'b0), .nmi_i(1'b0), .inta_ready_i(1'b0),
        .busy_i(1'b0), .error_n_i(1'b1), .pereq_i(1'b0), .inta_vector_i('0), .bus_req_o(bus_req), .bus_addr_o(a), .bus_write_o(bus_we), .bus_io_o(bus_io),
        .bus_wdata_o(wd), .halted_o(halted), .fault_o(fault), .shutdown_o(shut));
    assign stopped = fault || shut;
    always @(posedge clk) if (bus_req && bus_io) ios++;
    always @(posedge clk) if (bus_req && bus_we && !bus_io) mem[a[19:0]] <= wd[7:0];
`elsif PIPE
    logic mem_valid, mem_write, io_valid; logic [31:2] mem_addr; logic [3:0] mem_be; logic [31:0] mem_wdata;
    intel_80486dx_cached dut (.clk, .rst_n, .flush_l1(1'b0), .snoop_valid(1'b0), .snoop_addr('0), .mem_valid, .mem_addr, .mem_be, .mem_write,
        .mem_wdata, .mem_rdata(rd({mem_addr, 2'b0})), .mem_ready(mem_valid), .mem_cacheable(1'b0), .mem_lock(), .mem_fill_first(), .mem_fill_follow(),
        .mem_fill_last(), .io_valid, .io_port(), .io_size(), .io_write(), .io_wdata(), .io_ready(io_valid), .io_rdata(32'h5a5a5a5a), .retire(),
        .retire_ip(), .halted, .unsupported(stopped), .eip(), .eflags(), .cr0(), .cs(), .registers(), .agi_stall(), .ferr_n(), .ignne_n(1'b1), .intr(1'b0), .irq_request(),
        .irq_ready(1'b0), .irq_vector('0));
    always @(posedge clk) if (io_valid) ios++;
    always @(posedge clk) if (mem_valid && mem_write)
        for (int i = 0; i < 4; i++) if (mem_be[i]) mem[{mem_addr[19:2], 2'(i)}] <= mem_wdata[8*i +: 8];
`elsif I386
    logic req, we, io, special, ack = 0; logic [31:0] addr, wdata; logic [2:0] size;
    i386_sys dut (.clk, .rst_n, .req_o(req), .we_o(we), .io_o(io), .fetch_o(), .inta_o(), .special_o(special), .addr_o(addr), .size_o(size), .wdata_o(wdata),
        .ack_i(ack), .rdata_i(io ? 32'h5a5a5a5a : rd(addr)), .cp_present_i(1'b1), .cp_errpin_i(1'b1), .npx_wr_i(1'b0), .npx_rd_i(1'b0),
        .npx_cmd_i(1'b0), .npx_wdata_i('0), .npx_rdata_o(), .npx_stat_o(), .fpu_busy_o(), .pf_flush_i(1'b0), .ferr_o(), .intr_i(1'b0), .nmi_i(1'b0),
        .rep_stop_i(1'b0), .dbg_load_i(1'b0), .dbg_idx_i('0), .dbg_data_i('0), .dbg_state_o(), .boundary_o(), .halted_o(halted), .shutdown_o(stopped),
        .fpu_cw_o(), .fpu_sw_o(), .fpu_tw_o(), .fpu_regs_o());
    always @(posedge clk) ack <= req && !ack;
    always @(posedge clk) if (req && ack && io && !special && !addr[31]) ios++;
    always @(posedge clk) if (req && ack && we && !io)
        for (int i = 0; i < 4; i++) if (i < int'(size)) mem[addr[19:0] + 20'(i)] <= wdata[8*i +: 8];
`else
    logic mem_valid, mem_write, mem_io, mem_special; logic [31:2] mem_addr; logic [3:0] mem_be; logic [31:0] mem_wdata;
    i486_reference dut (.clk, .rst_n, .intr(1'b0), .nmi(1'b0), .ignne_n(1'b1), .a20m_n(1'b1), .ferr_n(), .flush(1'b0), .snoop_valid(1'b0), .snoop_addr('0),
        .mem_valid, .mem_fill_first(), .mem_fill_follow(), .mem_fill_last(), .mem_addr, .mem_write, .mem_be, .mem_wdata, .mem_io, .mem_fetch(), .mem_locked(),
        .mem_inta(), .mem_special, .mem_pcd(), .mem_pwt(), .mem_ready(mem_valid), .mem_rdata(mem_io ? 32'h5a5a5a5a : rd({mem_addr, 2'b0})),
        .mem_cacheable(1'b0), .retire(), .halted, .shutdown(stopped), .debug_state());
    always @(posedge clk) if (mem_valid && mem_io && !mem_special && !mem_addr[31]) ios++;
    always @(posedge clk) if (mem_valid && mem_write && !mem_io && !mem_special)
        for (int i = 0; i < 4; i++) if (mem_be[i]) mem[{mem_addr[19:2], 2'(i)}] <= mem_wdata[8*i +: 8];
`endif
    initial begin
        string f; int n, c;
        for (int i = 0; i < 1048576; i++) mem[i] = 0;
        void'($value$plusargs("img=%s", f)); $readmemh(f, mem);
        repeat (2) begin #1 clk = 1; #1 clk = 0; end rst_n = 1;
        for (c = 0; c < 60000 && !halted && !stopped; c++) begin #1 clk = 1; #1 clk = 0; end
        repeat (50) begin #1 clk = 1; #1 clk = 0; end
        $display("END %s ios=%0d", stopped ? "STOP" : halted ? "HALT" : "TIMEOUT", ios);
        for (int a = 'h500; a < 'h560; a += 4) $display("%03x %08x", a, rd(a));
        for (int i = 0; i < 16; i++) if ($value$plusargs({"w", i < 10 ? string'(8'(48 + i)) : {"1", string'(8'(38 + i))}, "=%h"}, n)) $display("%03x %08x", n, rd(n));
        $finish;
    end
endmodule
