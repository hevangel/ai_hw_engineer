/* Script-driven front end for 86Box's amd640_device and via_vt82c586b_device.
 * Built from this file, stubs.c and two unmodified 86Box sources out of the
 * external/86box/86Box submodule (GPL-2.0; see build.sh). The program is a
 * third-party oracle and is never linked with the designs.
 *
 * stdin commands, one per line, hexadecimal arguments:
 *   n w OFF VAL        write northbridge configuration byte
 *   n r OFF            read it, printing "VV"
 *   s w FUNC OFF VAL   southbridge configuration byte write
 *   s r FUNC OFF       read
 *   m                  print C0000h-FFFFFh decode, one "rw" digit per 16 KB
 *   p                  print the PIRQA-D and MIRQ0-2 routing last programmed
 */
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <86box/86box.h>
#include "cpu.h"
#include <86box/mem.h>
#include <86box/device.h>
#include <86box/pci.h>

extern const device_t amd640_device;
extern const device_t via_vt82c586b_device;

typedef uint8_t (*rd_t)(int func, int addr, int len, void *priv);
typedef void (*wr_t)(int func, int addr, int len, uint8_t val, void *priv);
static struct { rd_t rd; wr_t wr; void *priv; } card[2];

uint32_t mem_size = 512 * 1024; /* KB, so DRAM sizing never clips */

void
pci_add_card(uint8_t add_type, rd_t rd, wr_t wr, void *priv, uint8_t *slot)
{
    int n = (add_type == PCI_ADD_NORTHBRIDGE) ? 0 : 1;

    card[n].rd   = rd;
    card[n].wr   = wr;
    card[n].priv = priv;
    *slot        = (uint8_t) n;
}

static uint8_t shadow_r[16], shadow_w[16]; /* 16 KB blocks from C0000h */

void
mem_set_access(uint8_t bitmap, int mode, uint32_t base, uint32_t size, uint16_t access)
{
    (void) bitmap;
    if (mode != 0)
        return;
    for (uint32_t a = base; a < base + size; a += 0x4000)
        if (a >= 0xc0000 && a < 0x100000) {
            shadow_r[(a - 0xc0000) >> 14] = !!(access & ACCESS_R_INTERNAL);
            shadow_w[(a - 0xc0000) >> 14] = !!(access & ACCESS_W_INTERNAL);
        }
}

static int pirq[5], mirq[3];

void
pci_set_irq_routing(int pci_int, int irq)
{
    if (pci_int >= 1 && pci_int <= 4)
        pirq[pci_int] = irq;
}

void
pci_set_mirq_routing(int n, uint8_t irq)
{
    if (n >= 0 && n < 3)
        mirq[n] = irq;
}

int
main(void)
{
    char     line[128], who, op;
    unsigned a, b, c;

    amd640_device.init(&amd640_device);
    via_vt82c586b_device.init(&via_vt82c586b_device);
    via_vt82c586b_device.reset(card[1].priv);

    while (fgets(line, sizeof(line), stdin)) {
        if (line[0] == 'm') {
            for (int i = 0; i < 16; i++)
                printf("%d", shadow_r[i] * 2 + shadow_w[i]);
            printf("\n");
        } else if (line[0] == 'p') {
            printf("%x %x %x %x %x %x %x\n", pirq[1] & 0xff, pirq[2] & 0xff, pirq[3] & 0xff,
                   pirq[4] & 0xff, mirq[0] & 0xff, mirq[1] & 0xff, mirq[2] & 0xff);
        } else if (sscanf(line, "%c %c %x %x %x", &who, &op, &a, &b, &c) >= 3) {
            if (who == 'n' && op == 'w')
                card[0].wr(0, (int) a, 1, (uint8_t) b, card[0].priv);
            else if (who == 'n' && op == 'r')
                printf("%02x\n", card[0].rd(0, (int) a, 1, card[0].priv));
            else if (who == 's' && op == 'w')
                card[1].wr((int) a, (int) b, 1, (uint8_t) c, card[1].priv);
            else if (who == 's' && op == 'r')
                printf("%02x\n", card[1].rd((int) a, (int) b, 1, card[1].priv));
        }
    }
    return 0;
}
