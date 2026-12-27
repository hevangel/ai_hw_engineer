/* Script-driven front end for 86Box's 82424TX model (i420tx_device), built
 * from an unmodified src/chipset/intel_4x0.c of the external/86box/86Box
 * submodule (GPL-2.0; see build.sh), this file and stubs.c. A third-party
 * oracle, never linked with the design.
 *
 * stdin commands (as in the testbench's script mode):
 *   cr OFF      read a configuration byte, printing "VV"
 *   cw OFF VAL  write it
 *   m           print 80000h-FFFFFh: per 16 KB, read*2+write going to DRAM
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <86box/86box.h>
#include <86box/device.h>
#include <86box/mem.h>

extern const device_t i420tx_device;

typedef uint8_t (*rd_t)(int func, int addr, int len, void *priv);
typedef void (*wr_t)(int func, int addr, int len, uint8_t val, void *priv);
static rd_t  cfg_rd;
static wr_t  cfg_wr;
static void *cfg_priv;

void
pci_add_card(uint8_t add_type, rd_t rd, wr_t wr, void *priv, uint8_t *slot)
{
    (void) add_type;
    cfg_rd   = rd;
    cfg_wr   = wr;
    cfg_priv = priv;
    if (slot)
        *slot = 0;
}

static uint8_t map[32]; /* 16 KB blocks from 80000h */

void
mem_set_access(uint8_t bitmap, int mode, uint32_t base, uint32_t size, uint16_t state)
{
    (void) bitmap;
    if (mode != 0)
        return;
    for (uint32_t a = base; a < base + size; a += 0x4000)
        if (a >= 0x80000 && a < 0x100000)
            map[(a - 0x80000) >> 14] = 2 * !!(state & ACCESS_R_INTERNAL)
                + !!(state & ACCESS_W_INTERNAL);
}

/* The CPU the chip is strapped by: an all-zero record. */
static uint64_t cpu_record[64];
void           *cpu_s = cpu_record;

int
main(void)
{
    char     line[64], op[4];
    unsigned a, b;

    memset(map, 3, 8); /* 512-640 KB is DRAM before any write */
    i420tx_device.init(&i420tx_device);
    i420tx_device.reset(cfg_priv);

    while (fgets(line, sizeof(line), stdin)) {
        a = b = 0;
        if (sscanf(line, "%3s %x %x", op, &a, &b) < 1)
            continue;
        if (!strcmp(op, "cr"))
            printf("%02x\n", cfg_rd(0, (int) a, 1, cfg_priv));
        else if (!strcmp(op, "cw"))
            cfg_wr(0, (int) a, 1, (uint8_t) b, cfg_priv);
        else if (!strcmp(op, "m")) {
            for (int i = 0; i < 32; i++)
                printf("%d", map[i]);
            printf("\n");
        }
    }
    return 0;
}
