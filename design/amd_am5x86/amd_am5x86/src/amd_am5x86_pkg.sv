// Shared types of the AMD Am5x86 cache and bus units.
package amd_am5x86_pkg;
    // AMD 19751C Table 4 (S1, S0).
    typedef enum logic [1:0] {
        INVALID   = 2'b00,
        EXCLUSIVE = 2'b01,
        MODIFIED  = 2'b10,
        SHARED    = 2'b11
    } mesi_t;

    // Reset DX and CPUID signature by clock multiplier and cache mode.
    // AMD 19751C sections 9 and 10. The low four stepping bits are not
    // specified there and come from the STEPPING parameter.
    function automatic logic [31:0] signature(
        input logic tripled, input logic write_back, input logic [3:0] stepping);
        signature = {20'h00000, 4'h4, tripled ? 3'b100 : 3'b111, write_back, stepping};
        // 3x: 48xh write-through, 49xh write-back.
        // 4x: 4Exh write-through, 4Fxh write-back.
    endfunction
endpackage
