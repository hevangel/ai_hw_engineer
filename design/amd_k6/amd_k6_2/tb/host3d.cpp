// Runs a 32-bit program on a processor without 3DNow!: whenever it stops at such an instruction, this program does
// what threednow.h says and lets it go on. Everything else, MMX and x87 included, the processor does itself.
//
// usage: host3d PROGRAM
#include "threednow.h"
#include <cstdio>
#include <csignal>
#include <sys/ptrace.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <unistd.h>
typedef unsigned char u8;
typedef uint64_t u64;

int main(int, char** av) {
    pid_t child = fork();
    if (!child) {
        ptrace(PTRACE_TRACEME, 0, 0, 0);
        execl(av[1], av[1], (char*)0);
        _exit(127);
    }
    int st;
    waitpid(child, &st, 0);
    ptrace(PTRACE_SETOPTIONS, child, 0, PTRACE_O_EXITKILL);
    long signal = 0;
    for (;;) {
        if (ptrace(PTRACE_CONT, child, 0, signal)) return 126;
        waitpid(child, &st, 0);
        if (WIFEXITED(st)) return WEXITSTATUS(st);
        if (!WIFSTOPPED(st)) return 125;
        signal = WSTOPSIG(st);
        if (signal != SIGILL) continue;
        user_regs_struct r;
        user_fpregs_struct f;
        ptrace(PTRACE_GETREGS, child, 0, &r);
        ptrace(PTRACE_GETFPREGS, child, 0, &f);
        u8 b[16];
        for (int i = 0; i < 2; i++) { long v = ptrace(PTRACE_PEEKTEXT, child, r.rip + 8 * i, 0); memcpy(b + 8 * i, &v, 8); }
        if (b[0] != 0x0f || (b[1] != 0x0e && b[1] != 0x0f)) return 124;
        if (f.swd & 0x80) { signal = SIGFPE; continue; }        // an x87 error waits
        signal = 0;
        // The registers are kept in the order of the stack
        int top = f.swd >> 11 & 7;
        u8 st_[128];
        memcpy(st_, f.st_space, 128);
        for (int i = 0; i < 8; i++) memcpy((u8*)f.st_space + 16 * i, st_ + 16 * (i - top & 7), 16);
        f.swd &= ~0x3800;
        int n = 2;
        if (b[1] == 0x0e) f.ftw = 0;
        else {
            int m = b[2], d = m >> 3 & 7;
            u64 x, y;
            memcpy(&x, (u8*)f.st_space + 16 * d, 8);
            if (m >> 6 == 3) { memcpy(&y, (u8*)f.st_space + 16 * (m & 7), 8); n = 4; }
            else if ((m & 0xc7) == 5) {
                uint32_t a;
                memcpy(&a, b + 3, 4);
                y = ptrace(PTRACE_PEEKDATA, child, (long)a, 0);
                n = 8;
            } else return 123;
            int code = b[n - 1];
            if (code == 0xbf) { u64 v = 0; for (int i = 0; i < 64; i += 8) v |= ((x >> i & 255) + (y >> i & 255) + 1 >> 1) << i; x = v; }
            else if (code == 0xb7) { u64 v = 0; for (int i = 0; i < 64; i += 16) v |= u64(int32_t(int16_t(x >> i)) * int16_t(y >> i) + 0x8000 >> 16 & 0xffff) << i; x = v; }
            else {
                bool known = false;
                for (int c : threednow::CODES) known |= c == code;
                if (!known) return 122;
                x = threednow::result(code, x, y);
            }
            memcpy((u8*)f.st_space + 16 * d, &x, 8);
            ((u8*)f.st_space)[16 * d + 8] = ((u8*)f.st_space)[16 * d + 9] = 0xff;
            f.ftw = 0xff;
        }
        r.rip += n;
        ptrace(PTRACE_SETREGS, child, 0, &r);
        ptrace(PTRACE_SETFPREGS, child, 0, &f);
    }
}
