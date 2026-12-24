// Self-checking test of the address map: eight BIUs of one processor module, one on each
// bus, see the same access. Each byte must be served once, by the bus that the system's
// configuration says, at the address that spec/ic_interleave.tsv gives.
//
// The model works from the state of the buses (which one is up, which has taken over) and
// finds the owner of each byte. The register contents come from spec/ic_bus_states.tsv.
// Integers are used as small indices; their upper bits do not matter.
/* verilator lint_off UNUSEDSIGNAL */
module tb_intel_43204_map;

    logic        other;
    logic [2:0]  len;
    logic [1:0]  modifier;
    logic [23:0] addr;
    logic [3:0]  state [8];
    logic        off [8];
    logic [2:0]  mask [8];
    logic [7:0]  first [8], last [8];

    logic [2:0]  kind [8], skip [8];
    logic        answer [8], low [8], high [8], shift [8];
    logic [23:0] baddr [8];
    logic [4:0]  bbytes [8], rn [8];
    logic [5:0]  rmod [8];
    logic [1:0]  rbe [8];
    for (genvar b = 0; b < 8; b++) begin : biu
        intel_43204_access_map dut (
            .other_i(other), .length_i(len), .modifier_i(modifier), .addr_i(addr),
            .bus_id_i(3'(b)), .bus_state_i(state[b]), .disable_i(off[b]), .mask_i(mask[b]),
            .mem_start_i(first[b]), .mem_end_i(last[b]), .kind_o(kind[b]), .answer_o(answer[b]), .low_o(low[b]),
            .high_o(high[b]), .bus_addr_o(baddr[b]), .bus_bytes_o(bbytes[b]), .skip_o(skip[b]),
            .shift_o(shift[b]), .reg_o(rn[b]), .reg_module_o(rmod[b]), .reg_be_o(rbe[b]));
    end

    int checks = 0, failures = 0;
    int n_split = 0, n_whole = 0, n_none = 0, n_apart = 0, n_half = 0, n_reg [5], n_quiet = 0;
    logic [3:0]  code [string];            // register value of a named bus state
    int          order [8][24];            // address bit on each memory bus bit
    int          bytes_of [8];

    task automatic check(input logic ok, input string what);
        checks++;
        if (!ok) begin
            failures++;
            if (failures <= 12)
                $display("FAIL: %s (other %b, length code %0d, address %h, mask %b)", what, other, len, addr, mask[0]);
        end
    endtask

    function automatic void split_line(input string line, output string col [8]);
        int n, from;
        n = 0; from = 0;
        foreach (col[i]) col[i] = "";
        for (int i = 0; i < line.len(); i++) if (line[i] == "\t" || line[i] == "\n") begin
            if (i > from && n < 8) col[n] = line.substr(from, i - 1);
            n++;
            from = i + 1;
        end
    endfunction

    task automatic load(input string dir);
        int fd;
        string line, order_text, col [8];
        fd = $fopen({dir, "/ic_bus_states.tsv"}, "r");
        if (fd == 0) $fatal(1, "no ic_bus_states.tsv");
        while ($fgets(line, fd) != 0) if (line[0] != "#" && line[0] != "s") begin
            split_line(line, col);
            code[col[3]] = 4'(col[1].atobin());
        end
        $fclose(fd);
        check(code.size() == 7, "seven bus states");
        fd = $fopen({dir, "/ic_interleave.tsv"}, "r");
        if (fd == 0) $fatal(1, "no ic_interleave.tsv");
        while ($fgets(line, fd) != 0) if (line[0] != "#" && line[0] != "m") begin
            int bit_no, a, v;
            logic [2:0] m;
            logic range;
            split_line(line, col);
            m = 3'(col[0].atobin());
            bit_no = 23;
            v = 0; a = -1; range = 0;
            order_text = col[2] == "-" ? "23-0" : col[2];    // reserved: as 000
            for (int i = 0; i <= order_text.len(); i++) begin
                if (i < order_text.len() && order_text[i] >= "0" && order_text[i] <= "9") v = v * 10 + int'(order_text[i]) - 48;
                else begin
                    for (int k = range ? a - 1 : v; k >= v; k--) begin
                        order[m][5'(bit_no)] = k;
                        bit_no--;
                    end
                    a = v;
                    range = i < order_text.len() && order_text[i] == "-";
                    v = 0;
                end
            end
            check(bit_no == -1, "24 address bits");
        end
        $fclose(fd);
        fd = $fopen({dir, "/biu_acd_access.tsv"}, "r");
        if (fd == 0) $fatal(1, "no biu_acd_access.tsv");
        while ($fgets(line, fd) != 0) begin
            split_line(line, col);
            if (col[2] == "length") bytes_of[col[3].atobin()] = col[4].atoi();
        end
        $fclose(fd);
        check(bytes_of[7] == 32 && bytes_of[0] == 1, "access lengths");
    endtask

    function automatic logic [23:0] reordered(input logic [2:0] m, input logic [23:0] a);
        for (int i = 0; i < 24; i++) reordered[i] = a[order[m][i]];
    endfunction

    // --------------------------------------------------------- configuration
    // One group of four buses has one memory range. Within it: mode 0 to 3 is mask 1:0;
    // home is the bus for a byte while all is well.
    localparam int None = -1;
    int   mode [2];
    int   health [2][2];                   // of pair n/n+2: 0 fine, 1 interchanged, 2 low bus
                                           // down, 3 high bus down
    logic [7:0] lo [2][4], hi [2][4];      // range of each home bus

    function automatic int home(input int g, input logic [23:0] a);
        int n;
        case (mode[g])
            0: begin
                n = None;                  // each pair has a range of its own
                for (int p = 0; p < 2; p++)
                    if (a[23:16] >= lo[g][p] && a[23:16] <= hi[g][p]) n = p;
                return n;
            end
            1: n = int'(a[6]);
            2: n = 2 * int'(a[7]);         // buses 0 and 2 only
            default: n = 2 * int'(a[7]) + int'(a[6]);
        endcase
        return (a[23:16] >= lo[g][0] && a[23:16] <= hi[g][0]) ? n : None;
    endfunction

    function automatic int owner(input logic [23:0] a);
        for (int g = 0; g < 2; g++) begin
            int h, p;
            h = home(g, a);
            if (h == None) continue;
            p = h % 2;
            case (health[g][p])
                1: h = h ^ 2;
                2: h = p + 2;
                3: h = p;
                default: ;
            endcase
            return 4 * g + h;
        end
        return None;
    endfunction

    // Registers for this configuration. Modes 0 and 1 have one bus of a pair in use and one
    // spare; modes 2 and 3 use both.
    task automatic configure();
        for (int g = 0; g < 2; g++) for (int b = 0; b < 4; b++) begin
            automatic int n = 4 * g + b, p = b % 2, h = health[g][p];
            automatic logic high_bus = b >= 2;
            mask[n] = {1'($urandom), 2'(mode[g])};
            off[n] = 0;
            first[n] = lo[g][mode[g] == 0 ? p : 0];
            last[n]  = hi[g][mode[g] == 0 ? p : 0];
            if (mode[g] < 2)
                state[n] = high_bus == (h == 1 || h == 2) ? code["normal up"] : code["back-up up"];
            else case (h)
                0: state[n] = code["normal four-way"];
                1: state[n] = code["interchanged"];
                2: state[n] = high_bus ? code["back-up down"] : code["normal down"];
                default: state[n] = high_bus ? code["normal down"] : code["back-up down"];
            endcase
            // Mode 2 has only buses 0 and 2.
            if (mode[g] == 2 && p == 1) state[n] = code["null"];
        end
    endtask

    // ------------------------------------------------------------- one access
    // The registers of the memory side cannot tell: is it one request on a bus whose two
    // halves lie apart (ledger J27)?
    function automatic logic apart(input int b, input int bytes);
        apart = mask[b][1:0] == 2'b10 && addr[7] != 1'((addr + 24'(bytes) - 24'd1) >> 7);
    endfunction

    task automatic memory_access();
        int bytes, own [16], parts;
        logic [31:0] seen;
        other = 0;
        modifier = 2'($urandom);
        #1;
        bytes = bytes_of[len];
        parts = 0;
        seen = '0;
        for (int i = 0; i < 16; i++)
            own[i] = i < bytes && bytes <= 16 && 25'(addr) + 25'(i) < 25'h1000000 ? owner(addr + 24'(i)) : None;
        for (int b = 0; b < 8; b++) begin
            automatic int mine = 0, start = -1;
            for (int i = 0; i < 16; i++) if (own[i] == b) begin
                if (start < 0) start = i;
                mine++;
            end
            if (mine == bytes && apart(b, bytes)) begin
                check(kind[b] == 0, "a request in two pieces");
                n_apart++;
                mine = 0;
            end
            check(kind[b] == (mine > 0 ? 3'd1 : 3'd0), $sformatf("bus %0d takes the access: %0d, not %0d bytes", b, kind[b], mine));
            if (mine == 0) begin
                check(!low[b] && !high[b], "part of a stranger");
                continue;
            end
            parts++;
            check(int'(bbytes[b]) == mine && answer[b], "bytes in the request");
            check({low[b], high[b]} == {start == 0, start + mine == bytes
                  || (start != 0)}, "which part");
            check(!(low[b] && high[b]) || mine == bytes, "a whole access");
            // Every byte of the request, as the memory sees it.
            for (int i = 0; i < mine; i++)
                check(baddr[b] + 24'(i) == reordered(mask[b], addr + 24'(start + i)), "memory bus address");
            // Its place on ACD: transfer and lane.
            for (int i = 0; i < mine; i++) begin
                automatic int slot = 2 * int'(skip[b]) + int'(shift[b]) + i;
                check(slot < 32 && !seen[slot], "one driver for each byte of ACD");
                check(slot == start + i, "place on ACD");
                seen[slot] = 1;
            end
        end
        case (parts)
            0: n_none++;
            1: if (seen == (32'd1 << bytes) - 1) n_whole++; else n_half++;
            default: begin
                n_split++;
                check(parts == 2 && seen == (32'd1 << bytes) - 1, "all bytes once");
            end
        endcase
    endtask

    task automatic register_access(input logic [2:0] top);
        int n_answer;
        logic good;
        other = 1;
        addr[23:21] = top;
        #1;
        good = modifier == 3 && (len == 0 || (len == 1 && !addr[0]));
        n_answer = 0;
        for (int b = 0; b < 8; b++) begin
            automatic logic [2:0] want = 0;
            if (good && top == 7 && int'(addr[9:7]) == b) begin
                want = addr[6:1] == 63 ? 3'd3 : 3'd2;
                check(rn[b] == addr[14:10] && rmod[b] == addr[6:1], "register and module");
            end
            // The bus on duty answers (p.9-3), and both use the bus for the IPC register.
            if (good && top == 0 && addr[7:0] < 4 && (owner_of_ipc() == b
                || (addr[7:0] >= 2 && (b == 0 || b == 2) && (state[b][0] || state[b][1])))) begin
                want = 3'd4;
                check(rn[b] == (addr[7:0] < 2 ? 5'h0A : 5'h0C), "P-local register");
            end
            check(kind[b] == want, $sformatf("bus %0d: kind %0d, not %0d", b, kind[b], want));
            check(!low[b] && !high[b], "a register is not memory");
            check(answer[b] == (want != 0 && (want != 4 || owner_of_ipc() == b)), "who answers");
            if (want != 0) begin
                if (answer[b]) n_answer++; else n_quiet++;
                n_reg[want]++;
                check(rbe[b] == (len == 1 ? 2'b11 : addr[0] ? 2'b10 : 2'b01), "bytes of the register");
            end
        end
        check(n_answer <= 1, "one BIU answers");
    endtask
    function automatic int owner_of_ipc();
        // "Logically, all IPCs use bus 0": its duties move like its addresses.
        case (health[0][0])
            1, 2: return mode[0] < 2 ? None : 2;
            default: return 0;
        endcase
    endfunction

    initial begin
        string dir;
        if (!$value$plusargs("SPEC=%s", dir)) dir = "spec";
        foreach (n_reg[i]) n_reg[i] = 0;
        load(dir);
        for (int m = 0; m < 4; m++) for (int h0 = 0; h0 < 4; h0++) for (int h1 = 0; h1 < 4; h1++) begin
            for (int g = 0; g < 2; g++) begin
                mode[g] = g == 0 ? m : $urandom_range(3);
                health[g][0] = g == 0 ? h0 : $urandom_range(3);
                health[g][1] = g == 0 ? h1 : $urandom_range(3);
                // Ranges that touch: 10-1F for group 0, 20-2F for group 1, halved in mode 0.
                for (int p = 0; p < 2; p++) begin
                    lo[g][p] = 8'(16 + 16 * g + (mode[g] == 0 ? 8 * p : 0));
                    hi[g][p] = 8'(int'(lo[g][p]) + (mode[g] == 0 ? 7 : 15));
                end
            end
            // Sometimes to the top of the address space.
            if (h0 == h1) begin
                hi[1][0] = 8'hFF;
                if (mode[1] == 0) begin lo[1][1] = 8'hF0; hi[1][0] = 8'hEF; hi[1][1] = 8'hFF; end
            end
            configure();
            for (int o = 0; o < 512; o++) for (int l = 0; l < 8; l++) begin
                len = 3'(l);
                addr = {8'(16 + $urandom_range(31)), 7'($urandom), 9'(o)};
                memory_access();
                // Around the ends of the ranges.
                if (o >= 496 || o < 16) begin
                    automatic logic [7:0] edges [5] = '{8'h10, 8'h18, 8'h20, 8'h30, 8'h00};
                    addr = {edges[$urandom_range(4)], 16'd0} + 24'(o < 16 ? o : o - 512);
                    memory_access();
                end
            end
            for (int i = 0; i < 4000; i++) begin
                len = $urandom_range(3) == 0 ? 3'($urandom) : 3'($urandom_range(1));
                modifier = $urandom_range(3) == 0 ? 2'($urandom) : 2'd3;
                addr = 24'($urandom);
                if (i % 2 == 0) addr[6:1] = '1;
                if (i % 4 == 1) addr[7:2] = '0;
                register_access(i % 8 == 7 ? 3'($urandom) : i % 4 == 1 ? 3'd0 : 3'd7);
            end
            // Requests are off: no memory, but registers still answer.
            foreach (off[b]) off[b] = 1;
            for (int i = 0; i < 200; i++) begin
                len = 3'($urandom); addr = 24'($urandom); other = 0;
                #1;
                foreach (kind[b]) check(kind[b] == 0, "memory while disabled");
                len = 0; modifier = 3;
                register_access(i % 2 == 0 ? 3'd7 : 3'd0);
            end
        end
        $display("Accesses: %0d whole, %0d over two buses, %0d not served, %0d half, %0d apart. Registers: %0d node, %0d own, %0d P-local, %0d without an answer",
                 n_whole, n_split, n_none, n_half, n_apart, n_reg[2], n_reg[3], n_reg[4], n_quiet);
        check(n_quiet > 0 && n_whole > 0 && n_split > 0 && n_none > 0 && n_half > 0 && n_apart > 0
              && n_reg[2] > 0 && n_reg[3] > 0 && n_reg[4] > 0, "every case seen");
        $display("Checks: %0d  Failures: %0d", checks, failures);
        if (failures == 0) $display("TEST PASSED"); else $fatal(1, "TEST FAILED");
        $finish;
    end

endmodule
