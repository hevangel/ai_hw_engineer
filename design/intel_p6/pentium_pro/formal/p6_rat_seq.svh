// Capture transaction controls at the clock edge. The SAT run skips
// the first sample, whose history registers have arbitrary contents.
logic was_restart, was_clear, was_blocked, was_serial, was_held;
logic [2:0] held_valid;
tag_t [2:0] held_tags;
always_ff @(posedge clk) begin
    was_clear <= clear || !rst_n;
    was_restart <= rst_n && restart && !clear;
    was_blocked <= rst_n && wait_clear && !clear;
    was_serial <= 0;
    for (int i = 0; i < 3; i++)
        if (rst_n && 2'(i) < q_pop && q[i].port == P_NONE && q[i].fault) was_serial <= 1;
    was_held <= rst_n && !restart && !clear && !adv;
    held_valid <= s_v;
    held_tags <= s_tag;
end
always_comb begin
    if (was_clear) begin
        assert (!wait_clear && !cin && !oin && uz == 0 && s_v == 0 && s_ready);
        for (int r = 0; r < 32; r++) assert (!lo[r].in);
        for (int r = 0; r < 8; r++) assert (!hi[r].in);
    end
    if (was_restart) assert (s_v == 0);
    if (was_restart || was_blocked || was_serial) assert (wait_clear && q_pop == 0);
    if (was_held) assert (s_v == held_valid && s_tag == held_tags);
end
