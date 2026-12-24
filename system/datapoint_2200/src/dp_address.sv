// Processor board (drawing 03-1-01-0019), address counter (74193 Z109-Z112),
// 16-word stack (7489 Z95-Z98) with up/down pointer (Z100) and the serial
// temporary address register (74164 Z63/Z67).
//
// There is no separate program counter: the address counter is P while
// instructions are read, and P waits in the current stack word while HL is in
// the counter.
module dp_address (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clear,        // RESET P, end of reboot, power-on
    input  logic        count,
    input  logic        load_stack,
    input  logic        load_temp,
    input  logic        load_hl,
    input  logic [12:0] hl,
    input  logic        stack_write,
    input  logic        stack_up,
    input  logic        stack_down,
    input  logic        temp_clk,
    input  logic        data,
    output logic [12:0] address,
    output logic [3:0]  sp
);
    logic [12:0] stack [16];
    logic [15:0] temp;

`ifndef SYNTHESIS
`ifndef FORMAL
    // The 7489s power up at random; zero keeps simulation repeatable.
    initial for (int i = 0; i < 16; i++) stack[i] = 13'd0;
`endif
`endif

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            address <= 13'd0;
            sp      <= 4'd0;        // the original pointer has no reset
            temp    <= 16'd0;
        end else begin
            if (clear)           address <= 13'd0;
            else if (load_stack) address <= stack[sp];
            else if (load_temp)  address <= temp[12:0];
            else if (load_hl)    address <= hl;
            else if (count)      address <= address + 13'd1;

            if (stack_up)        sp <= sp + 4'd1;
            else if (stack_down) sp <= sp - 4'd1;

            if (temp_clk) temp <= {data, temp[15:1]};
        end
    end

    always_ff @(posedge clk) if (stack_write) stack[sp] <= address;

    logic unused;
    assign unused = &{1'b0, temp[15:13]};
endmodule
