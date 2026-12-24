// The host's x87 unit as a reference for iAPX 432 floating point.
// All operands are 80-bit values. cw is the x87 control word, the result the status word.
#include <string.h>
typedef unsigned char u8;
static long double get(const u8 *p) { long double x = 0; memcpy(&x, p, 10); return x; }

unsigned x87_op(int op, const u8 *a, const u8 *b, unsigned cw, u8 *out)
{
    long double x = get(a), y = b ? get(b) : 0, r;
    unsigned short old, now = cw, sw;
    __asm__ volatile("fnstcw %0" : "=m"(old));
    __asm__ volatile("fnclex\n\tfldcw %0" : : "m"(now));
    switch (op) {
    case 0: __asm__ volatile("faddp" : "=t"(r) : "0"(x), "u"(y) : "st(1)"); break;
    case 1: __asm__ volatile("fsubrp %%st, %%st(1)" : "=t"(r) : "0"(x), "u"(y) : "st(1)"); break;  // y - x (AT&T names are swapped)
    case 2: __asm__ volatile("fmulp" : "=t"(r) : "0"(x), "u"(y) : "st(1)"); break;
    case 3: __asm__ volatile("fdivrp %%st, %%st(1)" : "=t"(r) : "0"(x), "u"(y) : "st(1)"); break;  // y / x
    default: __asm__ volatile("fsqrt" : "=t"(r) : "0"(x)); break;
    }
    __asm__ volatile("fnstsw %0" : "=m"(sw));
    __asm__ volatile("fnclex\n\tfldcw %0" : : "m"(old));
    memcpy(out, &r, 10);
    return sw;
}

// kind 4: short real, 8: real, 0: 64-bit integer
unsigned x87_store(int kind, const u8 *a, unsigned cw, u8 *out)
{
    long double x = get(a);
    unsigned short old, now = cw, sw;
    float f; double d; long long i;
    __asm__ volatile("fnstcw %0" : "=m"(old));
    __asm__ volatile("fnclex\n\tfldcw %0" : : "m"(now));
    if (kind == 4) { __asm__ volatile("fstps %0" : "=m"(f) : "t"(x) : "st"); memcpy(out, &f, 4); }
    else if (kind == 8) { __asm__ volatile("fstpl %0" : "=m"(d) : "t"(x) : "st"); memcpy(out, &d, 8); }
    else { __asm__ volatile("fistpll %0" : "=m"(i) : "t"(x) : "st"); memcpy(out, &i, 8); }
    __asm__ volatile("fnstsw %0" : "=m"(sw));
    __asm__ volatile("fnclex\n\tfldcw %0" : : "m"(old));
    return sw;
}
