/* Integer programs for comparing the processors. Except in WALK, data stays
   inside the 8-Kbyte caches, so that the cores are measured, not the memories. Each program
   returns a checksum. Compiled for the common Pentium instruction set. */
typedef unsigned int u32;
typedef unsigned char u8;
typedef unsigned short u16;
static u32 seed;
static inline u32 rnd(void) { seed = seed * 1103515245u + 12345u; return seed >> 16; }
#define NOINLINE __attribute__((noinline))

#if defined(B_SORT)                     /* quicksort: branches that depend on data */
static int a[512];
static NOINLINE void sort(int *v, int n) {
    while (n > 1) {
        int p = v[n >> 1], i = 0, j = n - 1;
        while (i <= j) {
            while (v[i] < p) i++;
            while (v[j] > p) j--;
            if (i <= j) { int t = v[i]; v[i++] = v[j]; v[j--] = t; }
        }
        sort(v, j + 1); v += i; n -= i;
    }
}
u32 run(void) { u32 s = 0; for (int k = 0; k < 2; k++) { for (int i = 0; i < 512; i++) a[i] = rnd(); sort(a, 512); for (int i = 0; i < 512; i++) s = s * 31 + a[i]; } return s; }

#elif defined(B_CRC)                    /* table lookup chain */
static u32 t[256]; static u8 d[2048];
u32 run(void) {
    for (u32 i = 0; i < 256; i++) { u32 c = i; for (int k = 0; k < 8; k++) c = c & 1 ? c >> 1 ^ 0xedb88320u : c >> 1; t[i] = c; }
    for (int i = 0; i < 2048; i++) d[i] = rnd();
    u32 c = ~0u; for (int k = 0; k < 8; k++) for (int i = 0; i < 2048; i++) c = t[(c ^ d[i]) & 255] ^ c >> 8; return ~c;
}

#elif defined(B_LIST)                   /* linked list with an operation per node */
struct n { struct n *next; int v; short k; }; static struct n p[300];
u32 run(void) {
    struct n *h = 0; for (int i = 0; i < 300; i++) { struct n *q = &p[i * 7 % 300]; q->v = rnd(); q->k = i; q->next = h; h = q; }
    u32 s = 0; for (int k = 0; k < 40; k++) { struct n *q = h, *r = 0; while (q) { struct n *x = q->next; s += q->v ^ q->k; q->next = r; r = q; q = x; } h = r; } return s;
}

#elif defined(B_MATRIX)                 /* 16-bit matrix product */
static short x[24][24], y[24][24]; static int z[24][24];
u32 run(void) {
    for (int i = 0; i < 24; i++) for (int j = 0; j < 24; j++) { x[i][j] = rnd(); y[i][j] = rnd(); }
    for (int i = 0; i < 24; i++) for (int j = 0; j < 24; j++) { int s = 0; for (int k = 0; k < 24; k++) s += x[i][k] * y[k][j]; z[i][j] = s; }
    u32 s = 0; for (int i = 0; i < 24; i++) for (int j = 0; j < 24; j++) s = s * 33 ^ z[i][j]; return s;
}

#elif defined(B_LZ)                     /* LZ77 packer and unpacker on text-like data */
static u8 in[1024], pk[1400], un[1024]; static u16 hash[256];
u32 run(void) {
    for (int i = 0; i < 1024; i++) in[i] = i > 40 && rnd() % 4 ? in[i - 1 - (rnd() & 3) * 9] : "etaoin shrdlu"[rnd() % 13];
    u32 s = 0;
    for (int round = 0; round < 2; round++) {
        int o = 0, i = 0; for (int k = 0; k < 256; k++) hash[k] = 0;
        while (i < 1021) {
            u32 h = (in[i] * 33 ^ in[i + 1] * 7 ^ in[i + 2]) & 255; int m = hash[h], l = 0; hash[h] = i + 1;
            if (m) { m--; while (l < 66 && i + l < 1024 && in[m + l] == in[i + l]) l++; }
            if (l >= 4) { pk[o++] = 128 | (l - 4); pk[o++] = i - m; pk[o++] = (i - m) >> 8; i += l; } else { pk[o++] = in[i++] & 127; }
        }
        while (i < 1024) pk[o++] = in[i++] & 127;
        int q = 0; for (int k = 0; k < o;) { u8 c = pk[k++]; if (c & 128) { int l = (c & 127) + 4, b = pk[k] | pk[k + 1] << 8; k += 2; while (l--) { un[q] = un[q - b]; q++; } } else un[q++] = c; }
        for (int k = 0; k < 1024; k++) s = (s << 5 | s >> 27) + (un[k] ^ in[k]) + pk[k < o ? k : 0];
        in[round * 100 + 7] ^= 1;
    }
    return s;
}

#elif defined(B_VM)                     /* bytecode interpreter: indirect jumps, stack */
static const u8 prog[] = {0,100, 1,0, 0,0, 1,1, /* 8: */ 2,1, 2,0, 3, 1,1, 2,1, 0,3, 5, 1,1, 2,0, 0,1, 4, 1,0, 2,0, 6,8, 2,1, 7};
u32 run(void) {
    u32 r = 0;
    for (int n = 0; n < 6; n++) {
        static u32 st[16], var[4]; u32 *sp = st; const u8 *pc = prog;
        for (;;) switch (*pc++) {
            case 0: *sp++ = *pc++; break;
            case 1: var[*pc++] = *--sp; break;
            case 2: *sp++ = var[*pc++]; break;
            case 3: sp--; sp[-1] += sp[0]; break;
            case 4: sp--; sp[-1] -= sp[0]; break;
            case 5: sp--; sp[-1] ^= sp[0] << 2; break;
            case 6: if (*--sp) pc = prog + *pc; else pc++; break;
            case 7: r = r * 7 + *--sp; goto out;
            default: return 0;
        }
        out:;
    }
    return r;
}

#elif defined(B_CALLS)                  /* recursion */
static NOINLINE int fib(int n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }
static NOINLINE int ack(int m, int n) { return m == 0 ? n + 1 : n == 0 ? ack(m - 1, 1) : ack(m - 1, ack(m, n - 1)); }
u32 run(void) { return fib(16) * 1000 + ack(2, 9); }

#elif defined(B_STRING)                 /* words of a text: length, compare, copy */
static char tx[1500], w[32][12]; static int cnt[32];
static NOINLINE int len(const char *s) { const char *p = s; while (*p) p++; return p - s; }
static NOINLINE int cmp(const char *a, const char *b) { while (*a && *a == *b) a++, b++; return (u8)*a - (u8)*b; }
static NOINLINE void copy(char *d, const char *s) { while ((*d++ = *s++)); }
u32 run(void) {
    for (int i = 0; i < 1499; i++) tx[i] = i % 6 == 5 ? ' ' : 'a' + (rnd() & 1) * (i % 6 > 2 ? 3 : 1);
    int n = 0; u32 s = 0; char b[12];
    for (int i = 0; tx[i];) {
        int l = 0, k; while (tx[i] && tx[i] != ' ') b[l++] = tx[i++]; b[l] = 0; while (tx[i] == ' ') i++;
        for (k = 0; k < n && cmp(w[k], b); k++); if (k == n && n < 32) copy(w[n++], b); if (k < 32) cnt[k]++; s += len(b) * k;
    }
    for (int i = 0; i < n; i++) s = s * 5 + cnt[i]; return s;
}

#elif defined(B_BITS)                   /* cipher rounds: rotates, logic, additions */
u32 run(void) {
    u32 a = rnd(), b = rnd(), c = rnd(), d = rnd(), k = 0x9e3779b9;
    for (int i = 0; i < 2500; i++) {
        a += (b ^ c) + k; b = b << 7 | b >> 25; c -= a & d; d = (d << 13 | d >> 19) ^ b; k += 0x9e3779b9;
        c ^= a >> 5; b += c; a = a << 9 | a >> 23;
    }
    return a ^ b ^ c ^ d;
}

#elif defined(B_WALK)                   /* 64 Kbytes, far more than the data cache */
static u32 big[16384];
u32 run(void) { u32 s = 0; for (int k = 0; k < 3; k++) for (int i = 0; i < 16384; i += 8) { big[i] += i; s += big[i] ^ big[i + 1]; } return s; }
#endif
void entry(void) {
    seed = 42;
#ifdef TSC                              /* the Pentium's bench has no clock count of its own */
    u32 t0, t1, r;
    __asm__ volatile("rdtsc" : "=a"(t0) : : "edx");
    r = run();
    __asm__ volatile("rdtsc" : "=a"(t1) : : "edx");
    *(volatile u32 *)0x30000 = t1 - t0; *(volatile u32 *)0x30004 = r;
    __asm__ volatile("wbinvd; hlt");
#else
    __asm__ volatile("wbinvd; hlt" : : "a"(run()));
#endif
    __builtin_unreachable();
}
