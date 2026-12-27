/* Instruction counter for the oracle's fast-forward (tb/oracle.py).
 *
 * A Unicorn UC_HOOK_CODE callback. It stops the engine before the
 * instruction that would exceed `limit`. Each iteration of a repeated string
 * instruction counts, because Unicorn calls the hook for each. Compiled by
 * the oracle on first use:  cc -O2 -shared -fPIC
 */
#include <stdint.h>

struct counter {
    uint64_t count, limit;
    int (*stop)(void *);                 /* uc_emu_stop */
};

void ffwd_code(void *uc, uint64_t address, uint32_t size, void *user)
{
    struct counter *c = user;
    (void)address;
    (void)size;
    if (c->count >= c->limit)
        c->stop(uc);
    else
        c->count++;
}
