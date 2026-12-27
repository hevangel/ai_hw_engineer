module tb_i486_pipeline;
    logic clk = 0, rst_n = 0;
    logic fetch_valid, fetch_ready;
    logic [31:0] fetch_addr, fetch_rdata;
    logic data_valid, data_write, data_ready;
    logic [2:0] data_size;
    logic [31:0] data_addr, data_wdata, data_rdata;
    logic retire, halted, unsupported, agi_stall;
    logic [31:0] retire_ip, eip, eflags, cr0;
    logic [15:0] cs;
    logic [255:0] unused_registers;
    logic [7:0] rom [128];
    logic bad_rom, held_fetch, held_data;
    logic [31:0] held_fetch_addr, held_data_addr, held_data_value;
    logic held_data_write;
    logic [2:0] held_data_size;
    int wrong_path_wait, data_wait, writes, reads;
    logic [15:0] stored;
    localparam logic [15:0] EXPECTED_WRITES [6] =
        '{16'h166, 16'h100, 16'h166, 16'h000, 16'h120, 16'h5678};

    /* verilator lint_off PINCONNECTEMPTY */
    intel_80486dx dut (
        .data_lock(),
        .io_valid(), .io_write(), .io_port(), .io_size(), .io_wdata(),
        .io_ready(1'b0), .io_rdata('0), .fetch_fault(1'b0), .fetch_fault_present(1'b0), .data_user(), .user_mode(), .data_fault(1'b0), .data_walk_fault(1'b0), .data_fault_present(1'b0),
        .fault_address('0), .cr2(),
        .data_probe(), .cr3(), .idtr_base(), .idtr_limit(), .invalidate_translation(), .flush_cache(),
        .ldtr(), .ldtr_base(), .ldtr_limit(), .tr(), .tr_base(), .tr_limit(),
        .registers(unused_registers), .*,
        .intr(1'b0), .irq_request(), .irq_ready(1'b0), .irq_vector('0), .ferr_n(), .ignne_n(1'b1),
        .cx_ctl('0), .cx_signature('0), .cx_line_valid(1'b0), .cx_line('0),
        .cx_flush_writeback(), .cx_events()
    );

    /* verilator lint_on PINCONNECTEMPTY */

    assign fetch_ready = fetch_addr != 32'hffff_fff8 || wrong_path_wait >= 8;
    assign data_ready = data_valid && data_wait == 20;
    assign data_rdata = data_addr == 32'h120 ? 32'h100 : {16'b0, stored};

    always_comb begin
        case (fetch_addr)
            32'hffff_fff0: fetch_rdata = 32'h0000_00ea;
            32'hffff_fff4: fetch_rdata = 32'h0000_00f0;
            32'hffff_fff8: fetch_rdata = 32'hf4f4_f4f4;
            default: begin
                fetch_rdata = '0;
                if (fetch_addr[31:7] == 25'h1e00) begin
                    for (int i = 0; i < 4; i++)
                        fetch_rdata[8*i +: 8] = rom[7'(fetch_addr) + 7'(i)];
                    if (bad_rom && fetch_addr == 32'h000f_0000)
                        fetch_rdata = 32'hb80b_0f90; // NOP, UD2, younger MOV
                end
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wrong_path_wait <= 0;
            data_wait <= 0;
            writes <= 0;
            reads <= 0;
            stored <= '0;
            held_fetch <= 0;
            held_fetch_addr <= '0;
            held_data <= 0;
            held_data_addr <= '0;
            held_data_value <= '0;
            held_data_size <= '0;
            held_data_write <= 0;
        end else begin
            if (held_fetch)
                assert (fetch_valid && fetch_addr == held_fetch_addr)
                    else $fatal(1, "fetch changed before acknowledgement");
            held_fetch <= fetch_valid && !fetch_ready;
            held_fetch_addr <= fetch_addr;
            if (fetch_valid && !fetch_ready) wrong_path_wait <= wrong_path_wait + 1;

            if (held_data)
                assert (data_valid && data_addr == held_data_addr && data_size == held_data_size &&
                        data_write == held_data_write && data_wdata == held_data_value)
                    else $fatal(1, "data request changed before acknowledgement");
            held_data <= data_valid && !data_ready;
            held_data_addr <= data_addr;
            held_data_value <= data_wdata;
            held_data_size <= data_size;
            held_data_write <= data_write;
            if (!data_valid || data_ready) data_wait <= 0;
            else data_wait <= data_wait + 1;
            if (data_ready) begin
                assert (data_size == 3'd2 && data_addr == (data_write || reads != 0 ? 32'h122 : 32'h120))
                    else $fatal(1, "wrong D2 effective address or data size");
                if (data_write) begin
                    assert (writes < 6 && data_wdata[15:0] == EXPECTED_WRITES[writes])
                        else $fatal(1, "posted store out of order or wrong data");
                    writes <= writes + 1;
                    stored <= data_wdata[15:0];
                end else begin
                    if (reads != 0)
                        assert (writes == 6 && data_rdata == 32'h5678)
                            else $fatal(1, "load passed an older uncommitted write");
                    reads <= reads + 1;
                end
            end
        end
    end

    initial begin
        string rom_path;
        int retired, nop_count, add_count, previous_fast, agi_cycles, high_water, post_high_water;
        logic [31:0] nop_start, nop_end, add_end, halt_ip;
        assert ($value$plusargs("rom=%s", rom_path) &&
                $value$plusargs("nops=%h", nop_start) &&
                $value$plusargs("end_nops=%h", nop_end) &&
                $value$plusargs("end_adds=%h", add_end) &&
                $value$plusargs("halt=%h", halt_ip)) else $fatal(1, "missing ROM or symbols");
        $readmemh(rom_path, rom);
        bad_rom = $test$plusargs("invalid");
        retired = 0;
        nop_count = 0;
        add_count = 0;
        previous_fast = -1;
        agi_cycles = 0;
        high_water = 0;
        post_high_water = 0;

        #1 clk = 1;
        #1 clk = 0;
        assert (cs == 16'hf000 && eip == 32'hfff0 && eflags == 32'h2 && cr0 == 32'h6000_0010 &&
                unused_registers[2*32 +: 32] == 32'h400)
            else $fatal(1, "wrong reset state");
        rst_n = 1;

        for (int cycle = 0; cycle < 360 && !halted && !unsupported; cycle++) begin
            #1;
            if (agi_stall) agi_cycles++;
            if (int'(dut.queued_bytes) > high_water) high_water = int'(dut.queued_bytes);
            if (int'(dut.write_buffer.count) > post_high_water)
                post_high_water = int'(dut.write_buffer.count);
            assert (dut.queued_bytes <= 6'd32) else $fatal(1, "prefetch queue overflow");
            clk = 1;
            #1 clk = 0;
            if (retire) begin
                if (retired == 0)
                    assert (retire_ip == 32'hfff0 && eip == 0)
                        else $fatal(1, "wrong reset-vector jump");
                retired++;
                if (retire_ip >= nop_start && retire_ip < add_end) begin
                    if (previous_fast >= 0)
                        assert (cycle == previous_fast + 1)
                            else $fatal(1, "warm instruction stream stalled at offset %h", retire_ip);
                    if (retire_ip < nop_end) nop_count++;
                    else add_count++;
                    previous_fast = cycle;
                end
            end
        end

        if (bad_rom) begin
            assert (unsupported && !halted && retired == 2 && eip == 1 &&
                    unused_registers[31:0] == 0 && writes == 0)
                else $fatal(1, "unsupported opcode retired or allowed a younger side effect");
            $display("PASS: unsupported instruction stops in order with PC and older retirements intact");
        end else begin
            assert (halted && !unsupported && retired == 35 && eip == halt_ip + 1)
                else $fatal(1, "unexpected stop or retirement count: %0d at IP %h", retired, eip);
            assert (cs == 16'hf000 && wrong_path_wait == 8 && nop_count == 12 && add_count == 4 &&
                    agi_cycles == 1 && high_water == 32)
                else $fatal(1, "wrong redirect, throughput, AGI or queue high water (%0d/%0d/%0d/%0d)",
                            wrong_path_wait, nop_count, agi_cycles, high_water);
            assert (reads == 2 && writes == 6 && post_high_water == 4 && dut.write_buffer.empty &&
                    unused_registers[0 +: 32] == 32'h5678 &&
                    unused_registers[1*32 +: 32] == 32'h166 &&
                    unused_registers[2*32 +: 32] == 0 &&
                    unused_registers[6*32 +: 64] == 64'h12345678_12345678 &&
                    eflags == 32'h46)
                else $fatal(1, "wrong forwarded register, flag or memory result");
            $display("PASS: Intel pipeline reset, 12 NOPs and four dependent ADDs at one per clock, 32-byte queue, AGI, and four in-order posted writes");
        end
        $finish;
    end
endmodule
