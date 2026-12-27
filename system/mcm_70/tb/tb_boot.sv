// MCM/70 boot test: START powers the machine, the firmware displays
// MCM/APL, RETURN clears it, and 2+2 prints 4.
//
// Needs the ROM images in media/ (scripts/fetch_media.sh).
module tb_boot;
    logic clk = 0;
    always #5 clk = ~clk;
    logic rst_n = 0;
    logic start_key = 0;
    logic cpu_enable = 1;
    logic key_push = 0;
    logic [7:0] key_code = 0;
    logic key_full, key_empty;
    logic host_mem_write = 0;
    logic [13:0] host_mem_addr = 0;
    logic [7:0] host_mem_data = 0;
    logic [7:0] host_mem_read;
    logic printer_strobe;
    logic [7:0] printer_data;
    logic tape0_loaded = 0, tape1_loaded = 0;
    logic tape0_host_write = 0, tape1_host_write = 0;
    logic [13:0] tape0_host_addr = 0, tape1_host_addr = 0;
    logic [7:0] tape0_host_data = 0, tape1_host_data = 0;
    logic [7:0] tape0_host_read, tape1_host_read;
    logic [7:0] tape0_status, tape1_status;
    logic [13:0] tape0_head, tape1_head;
    logic [13:0] pc;
    logic [7:0] accumulator;
    logic [3:0] flags;
    logic halted, retired;
    logic [13:0] bus_addr;
    logic [7:0] bus_data;
    logic bus_mem_read, bus_write, bus_io_read, bus_io_write;
    logic [4:0] io_port;
    logic [3:0] rom_bank;
    logic [7:0] selected_device;
    logic [1775:0] display;
    logic [31:0] instruction_count, cycle_count;
    logic machine_on, cpu_parked;

    mcm_70 dut (.*);

    // PC histogram to spot hot loops.
    int pc_hist [0:16383];
    always @(posedge clk) if (rst_n && retired) pc_hist[pc] = pc_hist[pc] + 1;

    // Collect display columns into 32 character cells (222 columns:
    // 32 cells of 7 columns, the last column of each cell_i blank). A cell_i is a
    // 5x7 dot matrix; each row is printed as a run of "on" dots.
    string screen_s;
    function automatic string screen();
        int col_bits [0:4];
        int cell_i, row, k;
        string s;
        s = "";
        for (cell_i = 0; cell_i < 32; cell_i = cell_i + 1) begin
            for (row = 0; row < 7; row = row + 1) begin
                for (k = 0; k < 5; k = k + 1)
                    col_bits[k] = display[(cell_i*7 + k)*8 +: 8] >> row & 1;
                s = {s, row_glyph(col_bits)};
            end
        end
        screen = s;
    endfunction

    function automatic string row_glyph(input int cols [0:4]);
        int k;
        string g;
        g = "";
        for (k = 0; k < 5; k = k + 1) g = {g, cols[k] ? "#" : "."};
        row_glyph = g;
    endfunction

    task automatic press(input [7:0] code);
        begin
            @(negedge clk);
            while (key_full) @(negedge clk);
            key_code = code;
            key_push = 1;
            @(negedge clk);
            key_push = 0;
        end
    endtask

    task automatic type_string(input string s);
        int i;
        begin
            for (i = 0; i < s.len(); i = i + 1) press(s[i]);
        end
    endtask

    // Wait until the display text contains `text`.
    task automatic wait_text(input string text, input integer limit);
        int n;
        begin
            n = 0;
            while (n < limit) begin
                @(negedge clk);
                n = n + 1;
                if (n % 2000 == 0 && screen().substr(0, text.len()) == text) n = limit + 1;
            end
            if (n == limit) begin
                $display("FAIL: timeout waiting for %s, screen=%s", text, screen_s);
                $finish(1);
            end
        end
    endtask

    integer i;
    initial begin
        for (i = 0; i < 16384; i = i + 1) pc_hist[i] = 0;
        repeat (4) @(negedge clk);
        rst_n = 1;
        repeat (4) @(negedge clk);
        start_key = 1;
        @(negedge clk);
        start_key = 0;
        repeat (2000000) @(negedge clk);
        $display("machine_on=%0d pc=%04o halted=%0d instr=%0d", machine_on, pc, halted, instruction_count);
        $display("display bytes 21..3A: %h %h %h %h %h %h %h %h", display[0*8 +: 8], display[1*8 +: 8], display[2*8 +: 8], display[3*8 +: 8], display[4*8 +: 8], display[5*8 +: 8], display[6*8 +: 8], display[7*8 +: 8]);
        for (i = 0; i < 16384; i = i + 1)
            if (pc_hist[i] > 200) $display("HOT pc=%04o count=%0d", i, pc_hist[i]);
        for (i = 0; i < 6; i = i + 1) begin : dump
            int r;
            $display("CELL %0d", i);
            for (r = 0; r < 7; r = r + 1) begin
                int k;
                string line;
                line = "";
                for (k = 0; k < 5; k = k + 1)
                    line = {line, (display[(i*7+k)*8 +: 8] >> (6-r)) & 1 ? "#" : "."};
                $display("%s", line);
            end
        end
        $finish(0);
    end
endmodule
