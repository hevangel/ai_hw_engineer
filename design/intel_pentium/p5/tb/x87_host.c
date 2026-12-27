/* Executes x87 instructions on the host processor for tb/test_fpu_hw.py.
 * stdin, per instruction: opcode bytes (2), 108-byte FRSTOR image, 16-byte
 * operand. stdout: 108-byte FNSAVE image, operand after the instruction. */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>

int main(void) {
    uint8_t *code = mmap(0, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    uint8_t op[2], in[108], out[108], operand[16];
    if (code == MAP_FAILED) return 1;
    while (fread(op, 1, 2, stdin) == 2 && fread(in, 1, 108, stdin) == 108 && fread(operand, 1, 16, stdin) == 16) {
        /* frstor [rdi]; instruction, memory forms at [rsi]; fnsave [rdx]; ret */
        uint8_t text[7] = {0xdd, 0x27, op[0], op[1], 0xdd, 0x32, 0xc3};
        memcpy(code, text, sizeof text);
        __builtin___clear_cache((char *)code, (char *)code + sizeof text);
        ((void (*)(void *, void *, void *))code)(in, operand, out);
        fwrite(out, 1, 108, stdout);
        fwrite(operand, 1, 16, stdout);
    }
    return 0;
}
