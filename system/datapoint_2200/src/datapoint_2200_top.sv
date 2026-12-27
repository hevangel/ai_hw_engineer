// Datapoint 2200 Version I: processor, memory, display, keyboard and cassettes.
module datapoint_2200_top #(
    parameter int CARDS = 4                  // 2K memory cards, 1-4
) (
    input  logic        clk,                 // PHASE CLOCK, 4.92 MHz
    input  logic        rst_n,               // power-on reset
    // keyboard and console keys
    input  logic        key_strobe,
    input  logic [6:0]  key_code,
    input  logic        key_keyboard,        // KEYBOARD and DISPLAY are held down
    input  logic        key_display,
    input  logic        key_run,
    input  logic        key_stop,
    input  logic        key_restart,
    // screen
    output logic        beam_valid,
    output logic [6:0]  beam_char,
    output logic [3:0]  beam_line,
    output logic [2:0]  beam_column,
    output logic [6:0]  beam_dots,
    output logic [6:0]  beam_code,
    output logic        frame_start,
    output logic        light_run, light_halt, light_keyboard, light_display,
    output logic        speaker,
    // cassette decks
    input  logic [1:0]  in_place, write_protect, auto_restart,
    input  logic [21:0] tape_length1, tape_length2,
    output logic        deck,
    output logic [21:0] position, position1, position2,
    input  logic        tape_bit,
    output logic        tape_write, tape_write_bit, tape_moving, tape_reverse, tape_fast,
    // interface connector
    output logic [7:0]  ext_address, ext_data,
    output logic        ext_command,
    output logic [4:0]  ext_code,
    input  logic [7:0]  ext_in,
    // observation
    output logic [12:0] address,
    output logic [7:0]  a, b, c, d, e, h, l, ir,
    output logic [3:0]  flags, sp,
    output logic        fetching, executing, instruction_end, word_select, mem_clocks, mem_read, mem_write, bus_data,
    output logic [3:0]  step,
    output logic [1:0]  phase,
    output logic [5:0]  mem_word,
    output logic [6:0]  cursor_x,
    output logic [3:0]  cursor_y,
    output logic        cursor_on, crt_ready, rebooting,
    output logic [7:0]  tape_status
);
    logic div64, phi_reg, phi_out, phi_in, en_comp, strobe1, strobe2, strobe4, late, int_face_clk;
    logic mem_data, running, halt_line, reset_p, inc_p, eor, ext_write, reboot_data, reboot_halt;
    logic ex_strobe, input_strobe;
    logic [4:0] ex_code;
    logic [7:0] a_in;

    dp_scheduler u_scheduler (
        .clk, .rst_n, .step, .phase, .div64, .phi_reg, .phi_out, .phi_in, .en_comp,
        .strobe1, .strobe2, .strobe4, .late, .int_face_clk
    );

    // RUN is debounced by the 7.5 cps clock on the original; the host gives a
    // clean level here.
    dp_processor u_processor (
        .clk, .rst_n, .div64, .phi_reg, .en_comp, .strobe1, .strobe2, .strobe4, .late,
        .run_sw(key_run), .stop(key_stop || reboot_halt), .reset_p, .inc_p, .eor_reboot(eor),
        .ext_write, .ext_data(reboot_data), .mem_data, .bus_data, .address, .mem_read, .mem_write,
        .mem_clocks, .mem_word, .word_select, .a_in, .a_out(a), .ex_strobe, .input_strobe, .ex_code,
        .halt_line, .running, .fetching, .executing, .instruction_end, .ir,
        .reg_b(b), .reg_c(c), .reg_d(d), .reg_e(e), .reg_h(h), .reg_l(l), .flags, .sp
    );
    assign light_run  = running;
    assign light_halt = !running;

    dp_memory #(.CARDS(CARDS)) u_memory (
        .clk, .rst_n, .phi_out, .phi_in, .clocks_on(mem_clocks), .page(address[12:6]),
        .write(mem_write), .data_in(bus_data), .data_out(mem_data)
    );

    logic crt_write, tape_wr_cmd, deck1, deck2, rbk, wbk, bsp, sf, sb, rewind, tstop, beep, click;
    logic [3:1] crt_com;
    logic [7:0] tape_data, crt_status, key_data;
    logic tape_data_taken, key_data_taken, boot_taken, boot_start, read_ready, gap;

    dp_interface u_interface (
        .clk, .rst_n, .ex_strobe, .ex_code, .input_strobe, .a, .crt_write, .crt_com,
        .tape_write(tape_wr_cmd), .deck1, .deck2, .rbk, .wbk, .bsp, .sf, .sb, .rewind, .tstop,
        .beep, .click, .tape_status, .tape_data, .crt_status, .key_data,
        .tape_data_taken, .key_data_taken, .a_in, .ext_address, .ext_command, .ext_in
    );
    assign ext_data = a;
    assign ext_code = ex_code;

    logic cps_7_5;
    dp_display u_display (
        .clk, .rst_n, .running, .data(a), .write(crt_write), .com(crt_com), .ready(crt_ready),
        .keyboard_light(light_keyboard), .display_light(light_display), .cps_7_5,
        .beam_valid, .beam_char, .beam_line, .beam_column, .beam_dots, .beam_code, .frame_start,
        .cursor_x, .cursor_y, .cursor_on
    );

    dp_keyboard u_keyboard (
        .clk, .rst_n, .key_strobe, .key_code, .keyboard_switch(key_keyboard),
        .display_switch(key_display), .crt_ready, .taken(key_data_taken),
        .status(crt_status), .data(key_data)
    );

    dp_speaker u_speaker (.clk, .rst_n, .beep, .click, .speaker);

    dp_cassette u_cassette (
        .clk, .rst_n, .int_face_clk, .cpu_halt(halt_line), .deck1, .deck2, .rbk, .wbk, .bsp, .sf, .sb,
        .rewind, .tstop, .write(tape_wr_cmd), .write_data(a), .taken(tape_data_taken || boot_taken),
        .restart(boot_start), .restarting(rebooting), .status(tape_status), .data(tape_data),
        .read_ready, .gap, .in_place, .write_protect, .tape_length1, .tape_length2, .deck, .position, .position1,
        .position2, .tape_bit, .tape_write, .tape_write_bit, .moving(tape_moving),
        .reverse(tape_reverse), .fast(tape_fast)
    );

    dp_restart u_restart (
        .clk, .rst_n, .restart_key(key_restart), .auto_tab(auto_restart[0] && in_place[0]),
        .halted(!running && !key_stop), .start(boot_start), .active(rebooting), .tape_flag(read_ready),
        .tape_gap(gap), .tape_taken(boot_taken), .tape_data, .word_select, .phi_reg, .strobe2,
        .reset_p, .halt(reboot_halt), .mem_write(ext_write), .mem_data(reboot_data), .inc_p, .eor
    );

    logic unused;
    assign unused = ^{cps_7_5, auto_restart[1]};
endmodule
