// Independent Pac-Man board model driven by the external superzazu Z80
// emulator (design/zilog_z80/references/superzazu_z80). Written from the
// sourced hardware documentation (spec/spec.md) and never reads the
// repository RTL; the regression compares it against the RTL board.
//
// Memory map (memory-mapped, NOT Z80 port I/O):
//   0x0000-0x3FFF ROM (4x4KiB)
//   0x4000-0x43FF videoram (tile)
//   0x4400-0x47FF colorram
//   0x4800-0x4EFF work RAM
//   0x4FF0-0x4FFF sprite control
//   0x5000-0x50FF memory-mapped I/O devices
// Modes:
//   oracle_board checkpoint <rom.hex> <instructions>
//       Run N instructions with interrupts off; print JSON: CPU state and the
//       decoded 0x0000-0x4FFF memory image.
//   oracle_board play <rom.hex>
//       Behavioural run with vblank interrupts (one per 51200 t-states,
//       IM 2, IACK byte 0x00): coin, one-player start, autofire; report credit
//       and score. Credit/score addresses are game-specific placeholders TBD.
#include "z80.h"

#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define ROM_SIZE 16384
#define VRAM_SIZE 1024
#define COLOR_SIZE 1024
#define RAM_SIZE 0x800        // 0x4800-0x4EFF
#define SPRITE_SIZE 16
#define IO_BASE 0x5000
#define FRAME_TSTATES 51200   // 3.072 MHz / 60 Hz
#define WATCHDOG_FRAMES 16
#define IACK_BYTE 0x00

// TODO: Pac-Man credit / score work-RAM addresses (game-specific).
#define CREDIT_ADDR 0x4800
#define SCORE_ADDR  0x4801

static uint8_t rom[ROM_SIZE], vram[VRAM_SIZE], color[COLOR_SIZE];
static uint8_t ram[RAM_SIZE], spr[SPRITE_SIZE];
static uint8_t in0, in1, dsw;
static uint8_t irq_enable, sound_enable, flip_screen;
static uint32_t wd_frames;
static const char HEXDIG[17] = "0123456789abcdef";

static uint8_t board_read(void *userdata, uint16_t addr) {
    (void)userdata;
    if (addr < 0x4000) return rom[addr];
    if (addr < 0x4400) return vram[addr - 0x4000];
    if (addr < 0x4800) return color[addr - 0x4400];
    if (addr < 0x4f00) return ram[addr - 0x4800];
    if (addr < 0x5000) return spr[addr - 0x4ff0];
    if (addr < 0x5100) {              // memory-mapped I/O
        if (addr == 0x5000) return in0;          // IN0
        if (addr >= 0x5040 && addr < 0x5080) return in1; // IN1
        if (addr >= 0x5080 && addr < 0x50c0) return dsw; // DIP
        return 0xff;
    }
    return 0xff;
}

static void board_write(void *userdata, uint16_t addr, uint8_t value) {
    (void)userdata;
    if (addr < 0x4000) return;                    // ROM
    if (addr < 0x4400) { vram[addr - 0x4000] = value; return; }
    if (addr < 0x4800) { color[addr - 0x4400] = value; return; }
    if (addr < 0x4f00) { ram[addr - 0x4800] = value; return; }
    if (addr < 0x5000) { spr[addr - 0x4ff0] = value; return; }
    if (addr < 0x5100) {
        switch (addr & 7) {
        case 0: irq_enable   = value & 1; break;  // 0x5000 interrupt enable
        case 1: sound_enable = value & 1; break;  // 0x5001 sound enable
        case 3: flip_screen  = value & 1; break;  // 0x5003 flip screen
        default: break;
        }
        return;
    }
}

static uint8_t flags_byte(const z80 *z) {
    return (uint8_t)((z->sf << 7) | (z->zf << 6) | (z->yf << 5) |
                     (z->hf << 4) | (z->xf << 3) | (z->pf << 2) |
                     (z->nf << 1) | z->cf);
}

static void print_field(const char *name, unsigned value) {
    printf(",\"%s\":%u", name, value);
}

static void print_image(void) {
    uint8_t image[0x5000];
    memcpy(image, rom, ROM_SIZE);
    memcpy(image + 0x4000, vram, VRAM_SIZE);
    memcpy(image + 0x4400, color, COLOR_SIZE);
    memcpy(image + 0x4800, ram, RAM_SIZE);
    memcpy(image + 0x4ff0, spr, SPRITE_SIZE);
    for (int i = 0; i < 0x5000; ++i) {
        putchar(HEXDIG[image[i] >> 4]);
        putchar(HEXDIG[image[i] & 15]);
    }
}

static int load_rom(const char *path) {
    FILE *file = fopen(path, "r");
    if (!file) return -1;
    for (int i = 0; i < ROM_SIZE; ++i) {
        unsigned v;
        if (fscanf(file, "%x", &v) != 1 || v > 0xff) {
            fclose(file);
            return -1;
        }
        rom[i] = (uint8_t)v;
    }
    fclose(file);
    return 0;
}

static int run_checkpoint(long target) {
    if (target < 1) return 2;
    z80 cpu;
    z80_init(&cpu);
    cpu.read_byte = board_read;
    cpu.write_byte = board_write;
    for (long i = 0; i < target; ++i) z80_step(&cpu);
    printf("{\"pc\":%u", (unsigned)cpu.pc);
    print_field("sp", cpu.sp);
    print_field("a", cpu.a);
    print_field("b", cpu.b);
    print_field("c", cpu.c);
    print_field("d", cpu.d);
    print_field("e", cpu.e);
    print_field("h", cpu.h);
    print_field("l", cpu.l);
    print_field("flags", flags_byte(&cpu));
    print_field("i", cpu.i);
    print_field("iff1", cpu.iff1);
    fputs(",\"image\":\"", stdout);
    print_image();
    fputs("\"}\n", stdout);
    return 0;
}

static int run_play(void) {
    z80 cpu;
    z80_init(&cpu);
    cpu.read_byte = board_read;
    cpu.write_byte = board_write;
    long next_int = FRAME_TSTATES;
    long instructions = 0;
    // Input schedule (instructions from reset): attract, coin down, coin up,
    // start down, start up, then sweep right while pulsing fire.
    const long schedule[4] = {200000, 210000, 320000, 330000};
    int phase = 0;
    int fire = 0;
    const long play_until = 4000000;
    while (instructions < play_until) {
        while (phase < 4 && instructions >= schedule[phase]) {
            switch (phase) {
            case 0: in0 = 0x20; break;   // coin slot 1
            case 1: in0 = 0x00; break;   // release
            case 2: in1 = 0x20; break;   // 1P start (bit 5)
            default: in1 = 0x00; break;  // release
            }
            ++phase;
        }
        if (phase >= 4) {
            in1 = (uint8_t)(0x40 | (fire ? 0x20 : 0x00)); // right + fire
            if (instructions % 5000 == 0) fire = !fire;
        }
        if (cpu.cyc >= (unsigned long)next_int && irq_enable) {
            z80_gen_int(&cpu, IACK_BYTE);
            next_int += FRAME_TSTATES;
            if (++wd_frames >= WATCHDOG_FRAMES) wd_frames = 0; // fed
        }
        z80_step(&cpu);
        ++instructions;
    }
    uint8_t credit = ram[CREDIT_ADDR - 0x4800];
    uint8_t score = ram[SCORE_ADDR - 0x4800];
    printf("{\"credit\":%u", (unsigned)credit);
    print_field("score", (unsigned)score);
    print_field("instructions", (unsigned)instructions);
    print_field("pc", cpu.pc);
    fputs(",\"vram\":\"", stdout);
    for (int i = 0; i < VRAM_SIZE; ++i) {
        putchar(HEXDIG[vram[i] >> 4]);
        putchar(HEXDIG[vram[i] & 15]);
    }
    fputs("\"}\n", stdout);
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 3 && argc != 4) {
        fputs("usage: oracle_board checkpoint|play <rom.hex> [instructions]\n",
              stderr);
        return 2;
    }
    if (load_rom(argv[2]) != 0) {
        fputs("cannot load ROM image\n", stderr);
        return 2;
    }
    if (strcmp(argv[1], "checkpoint") == 0)
        return run_checkpoint(argc > 3 ? strtol(argv[3], NULL, 10) : 30000);
    if (strcmp(argv[1], "play") == 0)
        return run_play();
    fputs("unknown mode\n", stderr);
    return 2;
}
