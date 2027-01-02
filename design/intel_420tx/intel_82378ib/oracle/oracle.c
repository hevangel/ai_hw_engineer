/* Script-driven front end for 86Box's Intel SIO (sio_device), its port 92h
 * model and its DMA unit, built from unmodified sources of the
 * external/86box/86Box submodule (GPL-2.0; see build.sh), this file and
 * stubs.c. The program is a third-party oracle and is never linked with the
 * design.
 *
 * stdin commands, one per line, hexadecimal arguments (the same language as
 * the testbench's script mode):
 *   cr OFF      read a configuration byte, printing "VV"
 *   cw OFF VAL  write it
 *   r PORT      I/O byte read        rw PORT      word read
 *   w PORT VAL  I/O byte write       ww PORT VAL  word write
 *   t US        let time pass
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <86box/86box.h>
#include <86box/device.h>
#include <86box/timer.h>

extern const device_t sio_device;
extern const device_t port_92_pci_device;
extern void dma_core_init(void);
extern void dma_init(void);
extern void dma16_init(void);
extern void dma_reset(void);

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
    *slot    = 0;
}

void *
device_add(const device_t *dev)
{
    static uint64_t dummy[8192];

    if (dev == &port_92_pci_device)
        return dev->init(dev);
    return dummy;
}

/* I/O ports: every registered handler is called; reads are ANDed, as on a
 * bus where an undriven bit floats high. */
typedef struct handler_t {
    uint16_t base, size;
    uint8_t (*inb)(uint16_t, void *);
    uint16_t (*inw)(uint16_t, void *);
    void (*outb)(uint16_t, uint8_t, void *);
    void (*outw)(uint16_t, uint16_t, void *);
    void *priv;
} handler_t;
static handler_t handlers[512];
static int       nhandlers;

void
io_sethandler(uint16_t base, uint16_t size, uint8_t (*inb_)(uint16_t, void *),
              uint16_t (*inw_)(uint16_t, void *), void *inl_,
              void (*outb_)(uint16_t, uint8_t, void *),
              void (*outw_)(uint16_t, uint16_t, void *), void *outl_, void *priv)
{
    (void) inl_;
    (void) outl_;
    if (nhandlers == 512)
        abort();
    handlers[nhandlers++] = (handler_t) { base, size, inb_, inw_, outb_, outw_, priv };
}

void
io_removehandler(uint16_t base, uint16_t size, uint8_t (*inb_)(uint16_t, void *),
                 uint16_t (*inw_)(uint16_t, void *), void *inl_,
                 void (*outb_)(uint16_t, uint8_t, void *),
                 void (*outw_)(uint16_t, uint16_t, void *), void *outl_, void *priv)
{
    (void) inl_;
    (void) outl_;
    for (int i = 0; i < nhandlers; i++) {
        handler_t *h = &handlers[i];
        if (h->base == base && h->size == size && h->inb == inb_ && h->inw == inw_
            && h->outb == outb_ && h->outw == outw_ && h->priv == priv) {
            handlers[i] = handlers[--nhandlers];
            return;
        }
    }
}

#define HIT(h, p) ((p) >= (h)->base && (p) < (h)->base + (h)->size)

static unsigned
io_read(uint16_t port, int word)
{
    unsigned ret = word ? 0xffff : 0xff;

    for (int i = 0; i < nhandlers; i++) {
        handler_t *h = &handlers[i];
        if (!HIT(h, port))
            continue;
        if (word && h->inw)
            ret &= h->inw(port, h->priv);
        else if (word && h->inb)
            ret &= h->inb(port, h->priv) | (h->inb(port + 1, h->priv) << 8);
        else if (!word && h->inb)
            ret &= h->inb(port, h->priv);
    }
    return ret;
}

static void
io_write(uint16_t port, unsigned val, int word)
{
    for (int i = 0; i < nhandlers; i++) {
        handler_t *h = &handlers[i];
        if (!HIT(h, port))
            continue;
        if (word && h->outw)
            h->outw(port, val, h->priv);
        else if (word && h->outb) {
            h->outb(port, val & 0xff, h->priv);
            h->outb(port + 1, val >> 8, h->priv);
        } else if (!word && h->outb)
            h->outb(port, val, h->priv);
    }
}

/* Time: the TSC counts microseconds << 0, and one microsecond is one tick. */
uint64_t tsc;
uint64_t TIMER_USEC = 1ULL << 32;

void timer_add(pc_timer_t *t, void (*cb)(void *), void *priv, int start)
{
    (void) start;
    memset(t, 0, sizeof(*t));
    t->callback = cb;
    t->priv     = priv;
}
void timer_enable(pc_timer_t *t) { t->flags |= TIMER_ENABLED; }
void timer_disable(pc_timer_t *t) { t->flags &= ~TIMER_ENABLED; }

extern int is286;

int
main(void)
{
    char     line[128], op[4];
    unsigned a, b;

    is286 = 1;
    dma_core_init();
    dma_init();
    dma16_init();
    sio_device.init(&sio_device);
    dma_reset();
    sio_device.reset(cfg_priv);

    while (fgets(line, sizeof(line), stdin)) {
        a = b = 0;
        if (sscanf(line, "%3s %x %x", op, &a, &b) < 2)
            continue;
        if (!strcmp(op, "cr"))
            printf("%02x\n", cfg_rd(0, (int) a, 1, cfg_priv));
        else if (!strcmp(op, "cw"))
            cfg_wr(0, (int) a, 1, (uint8_t) b, cfg_priv);
        else if (!strcmp(op, "r"))
            printf("%02x\n", io_read((uint16_t) a, 0));
        else if (!strcmp(op, "rw"))
            printf("%04x\n", io_read((uint16_t) a, 1));
        else if (!strcmp(op, "w"))
            io_write((uint16_t) a, b, 0);
        else if (!strcmp(op, "ww"))
            io_write((uint16_t) a, b, 1);
        else if (!strcmp(op, "t"))
            tsc += a;
    }
    return 0;
}
