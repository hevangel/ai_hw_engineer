// Associative cache of the GDP's address unit: the least recently used entry is replaced
// first [171860-004 pp.6-1, 6-2]. An entry leaves only by replacement or by flush_i, so
// changed memory stays unseen until the flush. The entry count is a parameter (B29).
module intel_43202_cache #(
    parameter int unsigned ENTRIES = 8,
    parameter int unsigned KEY_W   = 24,
    parameter int unsigned DATA_W  = 67
) (
`ifdef FORMAL
    output logic [ENTRIES-1:0]        f_valid_o,
    output logic [ENTRIES*KEY_W-1:0]  f_key_o,
    output logic [ENTRIES*DATA_W-1:0] f_data_o,
    output logic [ENTRIES*4-1:0]      f_age_o,
`endif
    input  logic              clk,
    input  logic              rst_n,
    input  logic              flush_i,

    input  logic [KEY_W-1:0]  key_i,
    output logic              hit_o,
    output logic [DATA_W-1:0] data_o,      // of the entry found
    input  logic              use_i,       // the entry found is used now

    input  logic              load_i,      // key_i with data_i becomes an entry. Not on a hit
    input  logic [DATA_W-1:0] data_i,

    // The entry that was used or loaded last
    output logic [DATA_W-1:0] last_o,
    input  logic [1:0]        set_i        // set these two lowest data bits of it
);
    localparam int unsigned AGE_W = ENTRIES > 1 ? $clog2(ENTRIES) : 1;

    logic [ENTRIES-1:0] valid_q;
    logic [ENTRIES-1:0] found, victim, newest;
    logic [KEY_W-1:0]   key_q  [ENTRIES];
    logic [DATA_W-1:0]  data_q [ENTRIES];
    logic [AGE_W-1:0]   age_q  [ENTRIES];   // 0: used last. Different for all valid entries
    logic [AGE_W-1:0]   found_age;
    logic [ENTRIES-1:0] free_first;

    // The first free entry, else the oldest
    assign free_first = ~valid_q & (valid_q + ENTRIES'(1));

    always_comb begin
        data_o    = '0;
        last_o    = '0;
        found_age = '0;
        for (int unsigned i = 0; i < ENTRIES; i++) begin
            found[i]   = valid_q[i] && key_q[i] == key_i;
            newest[i]  = valid_q[i] && age_q[i] == '0;
            victim[i]  = &valid_q ? age_q[i] == AGE_W'(ENTRIES - 1) : free_first[i];
            data_o    |= found[i]  ? data_q[i] : '0;
            last_o    |= newest[i] ? data_q[i] : '0;
            found_age |= found[i]  ? age_q[i]  : '0;
        end
    end
    assign hit_o = |found;

`ifdef FORMAL
    assign f_valid_o = valid_q;
    always_comb for (int unsigned i = 0; i < ENTRIES; i++) begin
        f_key_o[i*KEY_W +: KEY_W]    = key_q[i];
        f_data_o[i*DATA_W +: DATA_W] = data_q[i];
        f_age_o[i*4 +: 4]            = 4'(age_q[i]);
    end
`endif

    always_ff @(posedge clk) begin
        for (int unsigned i = 0; i < ENTRIES; i++) begin
            if (use_i && hit_o) begin
                if (found[i])                   age_q[i] <= '0;
                else if (age_q[i] < found_age)  age_q[i] <= age_q[i] + AGE_W'(1);
            end
            if (load_i) begin
                if (victim[i]) begin
                    valid_q[i] <= 1'b1;
                    key_q[i]   <= key_i;
                    data_q[i]  <= data_i;
                    age_q[i]   <= '0;
                end else begin
                    age_q[i]   <= age_q[i] + AGE_W'(1);
                end
            end else if (newest[i]) begin
                data_q[i][1:0] <= data_q[i][1:0] | set_i;
            end
        end
        if (!rst_n || flush_i) valid_q <= '0;
    end

endmodule
