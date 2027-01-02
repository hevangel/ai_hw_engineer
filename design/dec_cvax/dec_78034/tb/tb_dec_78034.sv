// Simulation testbench for DEC CVAX 78034 (DC341 / DC580) + CFPA 78134 (DC513 / DC581)
// Provides 16 MB synchronous byte-enabled physical RAM with configurable wait states,
// external IRQ injection, hex image loading, register/memory/cache-counter dump, and watchdog.

module tb_dec_78034;
    logic        clk = 1'b0;
    logic        rst_n = 1'b0;

    logic        dal_req;
    logic        dal_wr;
    logic        dal_lock;
    logic [29:0] dal_addr;
    logic [31:0] dal_wdata;
    logic [3:0]  dal_be;
    logic        dal_ack;
    logic [31:0] dal_rdata;
    logic        dal_err;

    logic        irq_valid = 1'b0;
    logic [4:0]  irq_level = 5'd0;
    logic [9:0]  irq_vec   = 10'd0;
    logic        irq_ack;

    logic [31:0] start_pc  = 32'h0000_0200;
    logic [31:0] start_sp  = 32'h0001_0000;
    logic [31:0] start_psl = 32'h041F_0000;
    logic        halted;
    logic [7:0]  halt_code;
    logic        commit_valid;
    logic [31:0] commit_pc;
    logic [15:0] commit_opcode;
    logic [31:0] dbg_pc, dbg_psl;
    logic [31:0] dbg_r0, dbg_r1, dbg_r2, dbg_r3, dbg_r4, dbg_r5;
    logic [31:0] dbg_r6, dbg_r7, dbg_r8, dbg_r9, dbg_r10, dbg_r11;
    logic [31:0] dbg_ap, dbg_fp, dbg_sp;
    logic [31:0] cache_hits, cache_misses;

    dec_78034 dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .dal_req      (dal_req),
        .dal_wr       (dal_wr),
        .dal_lock     (dal_lock),
        .dal_addr     (dal_addr),
        .dal_wdata    (dal_wdata),
        .dal_be       (dal_be),
        .dal_ack      (dal_ack),
        .dal_rdata    (dal_rdata),
        .dal_err      (dal_err),
        .irq_valid    (irq_valid),
        .irq_level    (irq_level),
        .irq_vec      (irq_vec),
        .irq_ack      (irq_ack),
        .start_pc     (start_pc),
        .start_sp     (start_sp),
        .start_psl    (start_psl),
        .halted       (halted),
        .halt_code    (halt_code),
        .commit_valid (commit_valid),
        .commit_pc    (commit_pc),
        .commit_opcode(commit_opcode),
        .dbg_pc       (dbg_pc),
        .dbg_psl      (dbg_psl),
        .dbg_r0       (dbg_r0),
        .dbg_r1       (dbg_r1),
        .dbg_r2       (dbg_r2),
        .dbg_r3       (dbg_r3),
        .dbg_r4       (dbg_r4),
        .dbg_r5       (dbg_r5),
        .dbg_r6       (dbg_r6),
        .dbg_r7       (dbg_r7),
        .dbg_r8       (dbg_r8),
        .dbg_r9       (dbg_r9),
        .dbg_r10      (dbg_r10),
        .dbg_r11      (dbg_r11),
        .dbg_ap       (dbg_ap),
        .dbg_fp       (dbg_fp),
        .dbg_sp       (dbg_sp),
        .cache_hits   (cache_hits),
        .cache_misses (cache_misses)
    );

    // 16 MB physical RAM (4M x 32-bit little-endian words)
    localparam int MEM_WORDS = 4194304;
    logic [31:0] mem [0:MEM_WORDS-1];

    int          wait_cycles = 0;
    int          wait_cnt    = 0;
    int          max_cycles  = 250000;
    int          irq_cyc     = -1;
    int          irq_lvl_arg = 0;
    int          irq_vec_arg = 0;
    logic [31:0] dump_base   = 32'd0;
    int          dump_words  = 0;
    int          trace_en    = 0;

    // Wait-state bus responder
    wire [21:0] word_idx = dal_addr[23:2];
    assign dal_err   = 1'b0;
    assign dal_rdata = mem[word_idx];
    assign dal_ack   = dal_req && (wait_cnt >= wait_cycles);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wait_cnt <= 0;
        end else if (dal_req) begin
            if (wait_cnt >= wait_cycles) begin
                if (dal_wr) begin
                    if (dal_be[0]) mem[word_idx][7:0]   <= dal_wdata[7:0];
                    if (dal_be[1]) mem[word_idx][15:8]  <= dal_wdata[15:8];
                    if (dal_be[2]) mem[word_idx][23:16] <= dal_wdata[23:16];
                    if (dal_be[3]) mem[word_idx][31:24] <= dal_wdata[31:24];
                end
                wait_cnt <= 0;
            end else begin
                wait_cnt <= wait_cnt + 1;
            end
        end else begin
            wait_cnt <= 0;
        end
    end

    int cyc     = 0;
    int retired = 0;
    string img_path = "";
    string line;
    int fd;
    int rc;
    logic [31:0] load_addr;
    logic [7:0]  load_byte;

    task automatic load_image(input string path);
        fd = $fopen(path, "r");
        if (fd == 0) begin
            $display("ERROR: cannot open image %s", path);
            $finish;
        end
        while ($fgets(line, fd) != 0) begin
            rc = $sscanf(line, "%h %h", load_addr, load_byte);
            if (rc == 2 && load_addr < 32'h0100_0000) begin
                case (load_addr[1:0])
                    2'd0: mem[load_addr[23:2]][7:0]   = load_byte;
                    2'd1: mem[load_addr[23:2]][15:8]  = load_byte;
                    2'd2: mem[load_addr[23:2]][23:16] = load_byte;
                    2'd3: mem[load_addr[23:2]][31:24] = load_byte;
                endcase
            end
        end
        $fclose(fd);
    endtask

    initial begin
        for (int i = 0; i < MEM_WORDS; i = i + 1) mem[i] = 32'd0;

        void'($value$plusargs("img=%s", img_path));
        void'($value$plusargs("pc=%h", start_pc));
        void'($value$plusargs("sp=%h", start_sp));
        void'($value$plusargs("psl=%h", start_psl));
        void'($value$plusargs("wait=%d", wait_cycles));
        void'($value$plusargs("max_cycles=%d", max_cycles));
        void'($value$plusargs("irq_cyc=%d", irq_cyc));
        void'($value$plusargs("irq_lvl=%h", irq_lvl_arg));
        void'($value$plusargs("irq_vec=%h", irq_vec_arg));
        void'($value$plusargs("dump_base=%h", dump_base));
        void'($value$plusargs("dump_words=%d", dump_words));
        void'($value$plusargs("trace=%d", trace_en));

        if (img_path != "") load_image(img_path);

        // Hold reset for 4 cycles
        rst_n = 1'b0;
        repeat (4) begin
            #5 clk = 1'b1;
            #5 clk = 1'b0;
        end
        rst_n = 1'b1;

        for (cyc = 0; cyc < max_cycles; cyc = cyc + 1) begin
            if (irq_cyc >= 0 && cyc == irq_cyc) begin
                irq_valid = 1'b1;
                irq_level = irq_lvl_arg[4:0];
                irq_vec   = irq_vec_arg[9:0];
            end
            #5 clk = 1'b1;
            #5 clk = 1'b0;

            if (irq_ack) irq_valid = 1'b0;
            if (commit_valid) begin
                retired = retired + 1;
                if (trace_en != 0) begin
                    $display("COMMIT cyc=%0d pc=%08h op=%04h r0=%08h r1=%08h r2=%08h sp=%08h psl=%08h",
                             cyc, commit_pc, commit_opcode, dbg_r0, dbg_r1, dbg_r2, dbg_sp, dbg_psl);
                end
            end
            if (halted) begin
                $display("STATUS HALTED");
                $display("HALT_CODE %02h", halt_code);
                $display("CYCLES %0d", cyc);
                $display("RETIRED %0d", retired);
                $display("CACHE_HITS %0d", cache_hits);
                $display("CACHE_MISSES %0d", cache_misses);
                $display("HALT_PC %08h", dbg_pc);
                $display("R0 %08h", dbg_r0);
                $display("R1 %08h", dbg_r1);
                $display("R2 %08h", dbg_r2);
                $display("R3 %08h", dbg_r3);
                $display("R4 %08h", dbg_r4);
                $display("R5 %08h", dbg_r5);
                $display("R6 %08h", dbg_r6);
                $display("R7 %08h", dbg_r7);
                $display("R8 %08h", dbg_r8);
                $display("R9 %08h", dbg_r9);
                $display("R10 %08h", dbg_r10);
                $display("R11 %08h", dbg_r11);
                $display("AP %08h", dbg_ap);
                $display("FP %08h", dbg_fp);
                $display("SP %08h", dbg_sp);
                $display("PC %08h", dbg_pc);
                $display("PSL %08h", dbg_psl);
                for (int w = 0; w < dump_words; w = w + 1) begin
                    logic [31:0] wa;
                    wa = dump_base + (w * 4);
                    $display("MEM %08h %08h", wa, mem[wa[23:2]]);
                end
                $finish;
                break;
            end
        end

        if (!halted) begin
            $display("STATUS TIMEOUT");
            $display("CYCLES %0d", max_cycles);
            $display("RETIRED %0d", retired);
            $display("CACHE_HITS %0d", cache_hits);
            $display("CACHE_MISSES %0d", cache_misses);
            $display("PC %08h", dbg_pc);
            $display("PSL %08h", dbg_psl);
        end
        $finish;
    end
endmodule
