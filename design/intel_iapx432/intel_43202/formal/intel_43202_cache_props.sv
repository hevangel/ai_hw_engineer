// The cache of the address unit, watched for one arbitrary key.
module intel_43202_cache_props #(
    parameter int unsigned ENTRIES = 4
) (
    input logic       clk,
    input logic       rst_n,
    input logic       flush,
    input logic [3:0] key,
    input logic       use_found,
    input logic       load,
    input logic [3:0] data,
    input logic [1:0] set
);
    logic       hit;
    logic [3:0] found, last;
    logic [ENTRIES-1:0]   f_valid;
    logic [ENTRIES*4-1:0] f_key, f_data, f_age;
    intel_43202_cache #(.ENTRIES(ENTRIES), .KEY_W(4), .DATA_W(4)) dut (
        .f_valid_o(f_valid), .f_key_o(f_key), .f_data_o(f_data), .f_age_o(f_age),
        .clk, .rst_n, .flush_i(flush), .key_i(key), .hit_o(hit), .data_o(found), .use_i(use_found),
        .load_i(load), .data_i(data), .last_o(last), .set_i(set));

    logic started = 1'b0;
    always_ff @(posedge clk) started <= 1'b1;
    always_comb begin
        if (!started) assume (!rst_n);
        assume (!(load && (hit || use_found)));
        assume (!(set != 2'b00 && (load || use_found || flush)));
    end

    (* anyconst *) logic [3:0] watched;
    logic       loaded;                    // since the last flush
    logic       newest;                    // used or loaded last
    logic       any;                       // something was used or loaded since the flush
    logic [3:0] value;
    logic [2:0] others;                    // loads and uses of other keys since its last one
    always_ff @(posedge clk) begin
        if (use_found && hit) begin
            newest <= key == watched;
            others <= key == watched ? 3'd0 : others == 3'd7 ? 3'd7 : others + 3'd1;
        end
        if (load) begin
            any    <= 1'b1;
            newest <= key == watched;
            others <= key == watched ? 3'd0 : others == 3'd7 ? 3'd7 : others + 3'd1;
            if (key == watched) begin
                loaded <= 1'b1;
                value  <= data;
            end
        end
        if (set != 2'b00 && any && newest) value[1:0] <= value[1:0] | set;
        if (!rst_n || flush) {loaded, newest, any, others} <= '0;
    end

    always_ff @(posedge clk) if (started && rst_n) begin
        // A flushed entry is never found again; what is found is what was loaded.
        if (hit && key == watched) assert (loaded && found == value);
        if (!any) assert (!hit);
        if (any && newest) assert (last == value);
        // Least recently used: it stays until ENTRIES other keys could have pushed it out.
        if (loaded && others < ENTRIES && key == watched) assert (hit);
    end
    // Invariants that make the proof hold for any length of time
    logic present;                         // the watched key is stored
    logic [3:0] count;
    always_comb begin
        present = 1'b0;
        count   = 4'd0;
        for (int i = 0; i < ENTRIES; i++) begin
            present |= f_valid[i] && f_key[4*i +: 4] == watched;
            count   += {3'd0, f_valid[i]};
        end
    end
    always_ff @(posedge clk) if (started && rst_n) begin
        assert (any == |f_valid);
        assert (!present || loaded);
        assert (!(loaded && others < ENTRIES) || present);
        assert (!newest || (loaded && others == 3'd0 && any));
        assert (!loaded || any);
        assert (newest || others != 3'd0 || !loaded);
        for (int i = 0; i < ENTRIES; i++) if (f_valid[i]) begin
            assert (f_age[4*i +: 4] < count);
            for (int j = 0; j < i; j++) if (f_valid[j])
                assert (f_age[4*i +: 4] != f_age[4*j +: 4] && f_key[4*i +: 4] != f_key[4*j +: 4]);
            if (f_key[4*i +: 4] == watched) begin
                assert (f_data[4*i +: 4] == value);
                assert (f_age[4*i +: 4] <= {1'b0, others});
                assert ((f_age[4*i +: 4] == 4'd0) == newest);
            end
        end
    end
    always_ff @(posedge clk) if (started && rst_n) begin
        cover (hit && key == watched && others == 3'd2 && value[1:0] == 2'b11);
        cover (!hit && loaded && key == watched);
        cover (!hit && !loaded && $past(hit) && $past(flush) && key == watched);
    end
endmodule
