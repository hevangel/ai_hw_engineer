// Self-checking test of the 43205 ECC and address blocks.
//
// Expected values come from the manual's tables: spec/mcu_ecc.tsv and
// spec/mcu_slad_map.tsv are read at run time, and the partial-RAM table on
// p.C-8 is copied below as printed. The RTL holds the same facts in another
// form (matrix rows, bit concatenations), so a mistake in either shows up. A
// mistake in the manual, or in how it was read, does not.
module tb_intel_43205_array;

    logic [31:0] wr_data, rd_data, rd_out, rd_out_n;
    logic [19:0] wr_addr, rd_addr;
    logic [6:0]  wr_check, wr_check_n, rd_check, syndrome, syndrome_n;
    logic        force_bad, correct_en, corr, uncorr, corr_n, uncorr_n;

    logic [23:0] bus_addr;
    logic [7:0]  mem_start, mem_end;
    logic        enable, hit;
    logic [1:0]  partial_type, ram_type;
    logic [19:0] word_addr, array_addr, slad;

    intel_43205_ecc dut_ecc (
        .wr_data_i(wr_data), .wr_addr_i(wr_addr), .force_bad_i(force_bad), .wr_check_o(wr_check),
        .rd_data_i(rd_data), .rd_check_i(rd_check), .rd_addr_i(rd_addr), .correct_en_i(correct_en),
        .rd_data_o(rd_out), .syndrome_o(syndrome), .correctable_o(corr), .uncorrectable_o(uncorr));

    // Same stimulus with inverted check bits: only the stored bits may differ.
    intel_43205_ecc #(.CheckInvert(7'h7F)) dut_ecc_n (
        .wr_data_i(wr_data), .wr_addr_i(wr_addr), .force_bad_i(force_bad), .wr_check_o(wr_check_n),
        .rd_data_i(rd_data), .rd_check_i(~rd_check), .rd_addr_i(rd_addr), .correct_en_i(correct_en),
        .rd_data_o(rd_out_n), .syndrome_o(syndrome_n), .correctable_o(corr_n), .uncorrectable_o(uncorr_n));

    intel_43205_addr_map dut_map (
        .bus_addr_i(bus_addr), .mem_start_i(mem_start), .mem_end_i(mem_end), .enable_i(enable),
        .hit_o(hit), .word_addr_o(word_addr));
    intel_43205_array_map dut_array_map (
        .word_addr_i(word_addr), .partial_type_i(partial_type), .ram_type_i(ram_type),
        .array_addr_o(array_addr), .slad_o(slad));

    int checks = 0, failures = 0;
    // Bit numbering of a codeword: 0-31 data, 32-51 address, 52-58 check bits.
    logic [6:0] column [59];
    logic [58:0] seen;
    int slad_src [4][20];
    int maps = 0;

    task automatic check(input logic ok, input string what);
        checks++;
        if (!ok) begin
            failures++;
            if (failures <= 10) $display("FAIL: %s", what);
        end
    endtask

    task automatic load_tables(input string dir);
        int fd, n;
        logic [6:0] s;
        logic [1:0] tt;
        string line, name, rest;
        seen = '0;
        fd = $fopen({dir, "/mcu_ecc.tsv"}, "r");
        if (fd == 0) $fatal(1, "cannot open mcu_ecc.tsv");
        while ($fgets(line, fd) != 0) begin
            if (line.len() == 0 || line[0] == "#" || line[0] == "s") continue;
            n = $sscanf(line, "%h %s", s, name);
            if (n != 2 || name == "FBE") continue;
            rest = name.substr(1, name.len() - 1);
            n = rest.atoi() + (name[0] == "D" ? 0 : name[0] == "A" ? 32 : 52);
            column[n] = s;
            seen[n] = 1'b1;
        end
        $fclose(fd);
        fd = $fopen({dir, "/mcu_slad_map.tsv"}, "r");
        if (fd == 0) $fatal(1, "cannot open mcu_slad_map.tsv");
        while ($fgets(line, fd) != 0) begin
            int pos, v;
            if (line.len() < 3 || (line[0] != "0" && line[0] != "1")) continue;
            tt = {line[0] == "1", line[1] == "1"};
            // The map is the third tab-separated column, SLAD19 first.
            pos = 3;
            while (line[pos] != "\t") pos++;
            for (int b = 19; b >= 0; b--) begin
                pos++;
                v = 0;
                while (pos < line.len() && line[pos] >= "0" && line[pos] <= "9") begin
                    v = v * 10 + int'(line[pos]) - 48;
                    pos++;
                end
                slad_src[tt][b] = v;
            end
            maps++;
        end
        $fclose(fd);
        if (seen != '1 || maps != 3) $fatal(1, "incomplete tables");
    endtask

    function automatic logic [6:0] expected_check(input logic [31:0] d, input logic [19:0] a);
        expected_check = '0;
        for (int b = 0; b < 32; b++) if (d[b]) expected_check ^= column[b];
        for (int b = 0; b < 20; b++) if (a[b]) expected_check ^= column[32 + b];
    endfunction

    // Read back the last written word with the given codeword bits wrong.
    task automatic read_with(input logic [58:0] errs);
        {rd_check, rd_addr, rd_data} = {wr_check, wr_addr, wr_data} ^ errs;
        #1;
        check({syndrome_n, corr_n, uncorr_n, rd_out_n} == {syndrome, corr, uncorr, rd_out},
              "check bit polarity changes the result");
    endtask

    task automatic test_ecc(input int words);
        for (int w = 0; w < words; w++) begin
            wr_data = w == 0 ? '0 : w == 1 ? '1 : $urandom;
            wr_addr = w == 0 ? '0 : w == 1 ? '1 : 20'($urandom);
            force_bad = 1'b0;
            correct_en = 1'b1;
            #1;
            check(wr_check == expected_check(wr_data, wr_addr), "check bits");
            check(wr_check_n == ~wr_check, "inverted check bits");
            read_with('0);
            check(syndrome == 0 && !corr && !uncorr && rd_out == wr_data, "clean read");
            for (int i = 0; i < 59; i++) begin
                logic fixable;
                fixable = i < 32 || i >= 52;
                read_with(59'd1 << i);
                check(syndrome == column[i], "single error syndrome");
                check(corr == fixable && uncorr == !fixable, "single error class");
                check(rd_out == wr_data, "single error data");
                for (int j = i + 1; j < 59; j++) begin
                    read_with((59'd1 << i) | (59'd1 << j));
                    check(!corr && uncorr && rd_out == rd_data, "double error");
                end
            end
            correct_en = 1'b0;
            read_with(59'd1 << (w % 32));
            check(corr && rd_out == rd_data, "correction disabled");
            correct_en = 1'b1;
            force_bad = 1'b1;
            #1;
            check(wr_check == ~expected_check(wr_data, wr_addr), "forced bad check bits");
            read_with('0);
            check(syndrome == 7'h7F && uncorr && !corr, "forced bad read");
        end
    endtask

    // p.C-8 as printed: [memory bus quarter][partial type].
    function automatic logic [1:0] quarter(input logic [1:0] a, input logic [1:0] pp);
        logic [3:0][7:0] rows;
        rows = {8'b00_01_10_11, 8'b01_00_11_10, 8'b10_11_00_01, 8'b11_10_01_00};
        quarter = rows[a][(3 - int'(pp)) * 2 +: 2];
    endfunction

    task automatic test_map(input int n);
        for (int k = 0; k < n; k++) begin
            int unsigned offset;
            logic inside_range;
            logic [19:0] want, want_slad;
            ram_type = 2'($urandom_range(2));
            partial_type = 2'($urandom);
            enable = $urandom_range(7) != 0;
            // Ranges of up to 4 Mbytes.
            mem_start = 8'($urandom);
            mem_end = 8'($urandom_range((int'(mem_start) + 63 > 255) ? 255 : int'(mem_start) + 63,
                                        int'(mem_start)));
            unique case (k % 4)
                0: bus_addr = {mem_start, 16'h0000};
                1: bus_addr = {mem_end, 16'hFFFF};
                2: bus_addr = {k[2] ? mem_start - 8'd1 : mem_end + 8'd1, k[2] ? 16'hFFFF : 16'h0000};
                default: bus_addr = 24'($urandom);
            endcase
            #1;
            inside_range = int'(bus_addr) >= int'(mem_start) * 65536
                        && int'(bus_addr) < (int'(mem_end) + 1) * 65536;
            check(hit == (enable && inside_range), "address recognition");
            if (!inside_range) continue;
            offset = int'(bus_addr) - int'(mem_start) * 65536;
            want = 20'(offset / 4);
            if (ram_type == 2'b01) want[15:14] = quarter(want[15:14], partial_type);
            if (ram_type == 2'b00) want[17:16] = quarter(want[17:16], partial_type);
            for (int b = 0; b < 20; b++) want_slad[b] = want[slad_src[ram_type][b]];
            check(array_addr == want, "array address");
            check(slad == want_slad, "SLAD address");
        end
    endtask

    initial begin
        string dir;
        if (!$value$plusargs("SPEC=%s", dir)) dir = "spec";
        {bus_addr, mem_start, mem_end, enable, partial_type, ram_type} = '0;
        load_tables(dir);
        test_ecc(64);
        test_map(100000);
        $display("Checks: %0d  Failures: %0d", checks, failures);
        if (failures == 0) $display("TEST PASSED");
        else $fatal(1, "TEST FAILED");
        $finish;
    end

endmodule
