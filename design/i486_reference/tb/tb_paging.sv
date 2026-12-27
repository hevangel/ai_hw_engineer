module tb_paging;
    logic clk = 0;
    logic rst_n = 0;
    logic intr = 0;
    logic nmi = 0;
    logic ignne_n = 1;
    logic a20m_n = 1;
    logic ferr_n;
    logic flush = 0;
    logic snoop_valid = 0;
    logic [31:4] snoop_addr = '0;
    logic mem_valid, mem_fill_first, mem_fill_follow, mem_fill_last;
    logic mem_write, mem_io, mem_fetch, mem_locked, mem_inta, mem_special;
    logic mem_pcd, mem_pwt, mem_ready, mem_cacheable;
    logic [31:2] mem_addr;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata;
    logic retire, halted, shutdown;
    logic [1791:0] debug_state;

    logic [7:0] ram [65536];
    logic [31:0] byte_address;
    int walk_a, walk_b, walk_c, walk_d, walk_e;
    int faults_pf, faults_ac, faults_gp;
    int cached_reads, inhibited_reads, split_reads;
    logic edit_pde, edit_pte, lock_pending, pde_verified, pte_verified;
    logic [31:0] locked_address;

    // Linker addresses of handler and phase entry points. They are passed
    // from the assembled image to keep the monitor tied to that exact ROM.
    logic [31:0] pf_entry, ac_entry, gp_entry, user_entry;
    logic [31:0] ip;
    logic in_user_phase;

    i486_reference dut (.*);

    assign mem_ready = mem_valid;
    assign mem_cacheable = !mem_io && !mem_special;
    assign byte_address = {mem_addr, 2'b00};
    assign ip = state_word(8);

    function automatic logic [31:0] state_word(input int index);
        return debug_state[32 * index +: 32];
    endfunction

    function automatic logic [31:0] read_ram(input logic [15:0] address);
        return {ram[address + 16'd3], ram[address + 16'd2],
                ram[address + 16'd1], ram[address]};
    endfunction

    always_comb begin
        case (byte_address)
            32'hfffffff0: mem_rdata = 32'h006000ea;
            32'hfffffff4: mem_rdata = '0;
            default: mem_rdata = byte_address[31:16] == 0 ? read_ram(byte_address[15:0]) : '0;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            walk_a <= 0;
            walk_b <= 0;
            walk_c <= 0;
            walk_d <= 0;
            walk_e <= 0;
            faults_pf <= 0;
            faults_ac <= 0;
            faults_gp <= 0;
            cached_reads <= 0;
            inhibited_reads <= 0;
            split_reads <= 0;
            in_user_phase <= 0;
            edit_pde <= 0;
            edit_pte <= 0;
            lock_pending <= 0;
            pde_verified <= 0;
            pte_verified <= 0;
            locked_address <= '0;
        end else begin
            if (lock_pending)
                assert (mem_locked) else $fatal(1, "LOCK released between page-table read and write");
            if (retire && ip == user_entry)
                in_user_phase <= 1;
            // Count first instruction bytes as accepted on the transaction
            // interface in the harness with code-page caching disabled.
            if (mem_valid && mem_fetch && !mem_write) begin
                if (byte_address == (pf_entry & ~32'd3) && mem_be == (4'b0001 << pf_entry[1:0]))
                    faults_pf <= faults_pf + 1;
                if (byte_address == (ac_entry & ~32'd3) && mem_be == (4'b0001 << ac_entry[1:0]))
                    faults_ac <= faults_ac + 1;
                if (byte_address == (gp_entry & ~32'd3) && mem_be == (4'b0001 << gp_entry[1:0]))
                    faults_gp <= faults_gp + 1;
            end

            if (mem_valid && mem_cacheable) begin
                assert (!mem_inta && ferr_n) else $fatal(1, "unexpected INTA or FERR");
                if (byte_address == 'h1000)
                    assert (mem_pcd && !mem_pwt && (!mem_write || mem_locked)) else $fatal(1, "PDE must use CR3 PCD/PWT");
                if (byte_address >= 'h2000 && byte_address <= 'h2100 && !mem_write)
                    assert (mem_pcd && mem_pwt) else $fatal(1, "PTE must use PDE PCD/PWT");
                if (byte_address == 'hbffc && !mem_write) begin
                    assert (mem_be == 4'b1000 && mem_pcd && !mem_pwt && !mem_fill_first)
                        else $fatal(1, "wrong lower page of split access");
                    split_reads <= split_reads + 1;
                end
                if (byte_address == 'h7000 && !mem_write) begin
                    assert (mem_be == 4'b0111 && !mem_pcd && mem_pwt && mem_fill_first)
                        else $fatal(1, "wrong upper page of split access");
                    split_reads <= split_reads + 1;
                end
                if (byte_address == 'ha000 && !mem_write) begin
                    assert (mem_pcd && !mem_pwt && !mem_fill_first && !mem_fill_follow)
                        else $fatal(1, "PCD page attempted a cache fill");
                    inhibited_reads <= inhibited_reads + 1;
                end
                if (byte_address == 'hb000 && !mem_write) begin
                    assert (!mem_pcd && mem_pwt && mem_fill_first)
                        else $fatal(1, "cacheable PWT page attributes");
                    cached_reads <= cached_reads + 1;
                end
                if (mem_fill_last)
                    assert (mem_fill_follow) else $fatal(1, "missing cache continuation");
                if (mem_write)
                    assert (byte_address != 'he000) else $fatal(1, "faulting store reached memory");

                if (!mem_write && !mem_locked && !in_user_phase) begin
                    case (byte_address)
                        'h2040: walk_a <= walk_a + 1;
                        'h2060: walk_b <= walk_b + 1;
                        'h2080: walk_c <= walk_c + 1;
                        'h20a0: walk_d <= walk_d + 1;
                        'h20c0: walk_e <= walk_e + 1;
                        default: ;
                    endcase
                end
                // Emulate another bus master changing entries after the
                // initial read and before the processor's locked reread.
                if (!mem_write && !mem_locked) begin
                    if (byte_address == 'h1000 && !edit_pde) begin
                        ram[16'h1001] <= 8'h22;
                        edit_pde <= 1;
                    end
                    if (byte_address == 'h204c && !edit_pte) begin
                        ram[16'h204d] <= 8'hb4;
                        edit_pte <= 1;
                    end
                end
                if ((byte_address == 'h1000 && !pde_verified) ||
                    (byte_address == 'h204c && !pte_verified)) begin
                    if (!mem_write && mem_locked) begin
                        lock_pending <= 1;
                        locked_address <= byte_address;
                    end
                    if (mem_write) begin
                        assert (lock_pending && mem_locked && locked_address == byte_address)
                            else $fatal(1, "page table update without a locked reread");
                        assert (mem_wdata == (byte_address == 'h1000 ? 32'h223f : 32'hb437))
                            else $fatal(1, "page table update lost the reread value: %08x", mem_wdata);
                        lock_pending <= 0;
                        if (byte_address == 'h1000)
                            pde_verified <= 1;
                        else
                            pte_verified <= 1;
                    end
                end
                if (mem_write && byte_address[31:16] == 0) begin
                    for (int lane = 0; lane < 4; lane++)
                        if (mem_be[lane])
                            ram[{mem_addr[15:2], 2'(lane)}] <= mem_wdata[8 * lane +: 8];
                end
            end
        end
    end

    initial begin
        string rom;
        assert ($value$plusargs("rom=%s", rom) && $value$plusargs("pf=%h", pf_entry) &&
                $value$plusargs("ac=%h", ac_entry) && $value$plusargs("gp=%h", gp_entry) &&
                $value$plusargs("user=%h", user_entry)) else $fatal(1, "missing paging program metadata");
        $readmemh(rom, ram);
        #1 clk = 1;
        #1 clk = 0;
        rst_n = 1;
        for (int cycle = 0; cycle < 20000 && !halted; cycle++) begin
            #1 clk = 1;
            #1 clk = 0;
            assert (!shutdown) else $fatal(1, "processor shut down at EIP=%08x", ip);
            assert (read_ram('h7000) != 32'hdead0000)
                else $fatal(1, "paging ROM rejected a result at EIP=%08x, CR2=%08x",
                            ip, state_word(35));
        end
        assert (halted && read_ram('h7000) == 32'h48660001)
            else $fatal(1, "paging ROM did not finish, EIP=%08x", ip);
        assert (walk_a == 2 && walk_b == 1 && walk_c == 2 && walk_d == 1 && walk_e == 1)
            else $fatal(1, "unexpected walk counts: A=%0d B=%0d C=%0d D=%0d E=%0d",
                        walk_a, walk_b, walk_c, walk_d, walk_e);
        assert (faults_pf == 3 && faults_ac == 2 && faults_gp == 1)
            else $fatal(1, "unexpected handler counts: PF=%0d AC=%0d GP=%0d",
                        faults_pf, faults_ac, faults_gp);
        assert (pde_verified && pte_verified && !lock_pending)
            else $fatal(1, "locked page-table scenarios did not run");
        assert (cached_reads == 1 && inhibited_reads == 3 && split_reads == 2 && read_ram('h2040) == 32'he037 &&
                read_ram('hf000) == 32'h76543210)
            else $fatal(1, "wrong cache read counts, accessed/dirty state or WP result");
        $display("PASS: i486 locked page updates, TLB walks 2/1/2/1/1 and PF/AC/GP counts 3/2/1");
        $finish;
    end
endmodule
