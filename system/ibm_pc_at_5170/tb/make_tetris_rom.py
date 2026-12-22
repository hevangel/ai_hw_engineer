#!/usr/bin/env python3
"""Generates a real 16-bit Intel 80286 x86 assembly program (at_tetris_music.S)
that initializes Sound Blaster 16 + OPL3 over ISA ports 220h-22Fh / 388h-38Bh
and plays Korobeiniki (Tetris theme, 1861 public-domain folk song) in stereo FM
+ OPL rhythm percussion, synchronized to OPL3 hardware Timer 1."""

import math
import sys

NOTE_NAMES = {"C": 0, "C#": 1, "D": 2, "D#": 3, "E": 4, "F": 5, "F#": 6, "G": 7, "G#": 8, "A": 9, "A#": 10, "B": 11}


def note_to_opl(note_str):
    """Convert note name like 'E5' or None (rest) to (fnum_lo, b_reg_kon)."""
    if note_str is None:
        return (0, 0)
    if len(note_str) == 3:
        semi = NOTE_NAMES[note_str[:2]]
        octv = int(note_str[2])
    else:
        semi = NOTE_NAMES[note_str[0]]
        octv = int(note_str[1])
    midi = (octv + 1) * 12 + semi
    hz = 440.0 * (2.0 ** ((midi - 69) / 12.0))
    # f_out = fnum * 49715.90 / 2^(20 - block) => fnum = hz * 2^(20 - block) / 49715.90
    block = max(0, min(7, octv - 1))
    fnum = int(round(hz * (1 << (20 - block)) / 49715.90))
    while fnum > 1023 and block < 7:
        block += 1
        fnum >>= 1
    while fnum < 256 and block > 0:
        block -= 1
        fnum <<= 1
    fnum = max(0, min(1023, fnum))
    return (fnum & 0xFF, 0x20 | (block << 2) | ((fnum >> 8) & 3))


# Korobeiniki (Tetris theme, 1861 Russian folk song — public domain)
# Each tuple: (duration_8ths, lead_ch0, harm_ch1, bass_ch2)
SONG = [
    # --- Part A (Bars 1-4) ---
    (2, "E5", "B4", "E2"), (1, "B4", "G#4", "E3"), (1, "C5", "A4", "E2"),
    (2, "D5", "B4", "E3"), (1, "C5", "A4", "E2"), (1, "B4", "G#4", "E3"),
    (2, "A4", "E4", "A2"), (1, "A4", "E4", "A3"), (1, "C5", "A4", "A2"),
    (2, "E5", "C5", "A3"), (1, "D5", "B4", "A2"), (1, "C5", "A4", "A3"),
    (3, "B4", "G#4", "G#2"), (1, "C5", "A4", "E3"), (2, "D5", "B4", "G#2"), (2, "E5", "B4", "E3"),
    (2, "C5", "A4", "A2"), (2, "A4", "E4", "A3"), (2, "A4", "E4", "A2"), (2, None, None, "A3"),
    # --- Part A2 (Bars 5-8) ---
    (1, None, None, "D2"), (2, "D5", "A4", "D3"), (1, "F5", "D5", "D2"),
    (2, "A5", "F5", "D3"), (1, "G5", "E5", "D2"), (1, "F5", "D5", "D3"),
    (3, "E5", "C5", "C2"), (1, "C5", "G4", "C3"), (2, "E5", "C5", "C2"), (1, "D5", "B4", "C3"), (1, "C5", "A4", "C2"),
    (2, "B4", "G#4", "E2"), (1, "B4", "G#4", "E3"), (1, "C5", "A4", "E2"),
    (2, "D5", "B4", "E3"), (2, "E5", "B4", "E2"),
    (2, "C5", "A4", "A2"), (2, "A4", "E4", "A3"), (2, "A4", "E4", "A2"), (2, None, None, "E2"),
    # --- Part B (Bars 9-12) ---
    (4, "E5", "C5", "A2"), (4, "C5", "A4", "E3"),
    (4, "D5", "B4", "G#2"), (4, "B4", "G#4", "E3"),
    (4, "C5", "A4", "A2"), (4, "A4", "E4", "E3"),
    (4, "G#4", "E4", "E2"), (2, "B4", "G#4", "E3"), (2, None, None, "E2"),
    # --- Part B2 (Bars 13-16) ---
    (4, "E5", "C5", "A2"), (4, "C5", "A4", "E3"),
    (4, "D5", "B4", "G#2"), (4, "B4", "G#4", "E3"),
    (2, "C5", "A4", "A2"), (2, "E5", "C5", "E3"), (4, "A5", "E5", "A2"),
    (6, "G#5", "E5", "E2"), (2, None, None, None),
]


def emit_asm(out_path):
    rows = []
    beat_pos = 0
    for dur, n0, n1, n2 in SONG:
        # Split into 8th-note steps so percussion & bass pulse stay crisp
        for sub in range(dur):
            l0, h0 = note_to_opl(n0)
            l1, h1 = note_to_opl(n1)
            l2, h2 = note_to_opl(n2)
            # Re-trigger lead/harm only on sub == 0; sustain on sub > 0
            trig = 0x01 if (sub == 0 and n0 is not None) else 0x00
            trig |= 0x02 if (sub == 0 and n1 is not None) else 0x00
            trig |= 0x04 if (sub == 0 and n2 is not None) else 0x00
            # OPL rhythm percussion: BD on 0,4; SD on 2,6; HH on every 8th!
            r_bits = 0x01  # HH
            if (beat_pos % 4) == 0:
                r_bits |= 0x10  # BD
            elif (beat_pos % 4) == 2:
                r_bits |= 0x08  # SD
            rows.append((l0, h0, l1, h1, l2, h2, trig, r_bits))
            beat_pos += 1

    asm = f"""/*
 * Real 16-bit Intel 80286 x86 ROM program playing Korobeiniki (Tetris theme)
 * on the Sound Blaster 16 (OPL3 stereo + rhythm percussion + CT1745 mixer).
 * Runs directly on design/intel_80286 + design/sound_blaster in Verilator!
 */
    .code16
    .arch i286
    .intel_syntax noprefix
    .text
    .globl _start

_start:
    cli
    mov ax, 0xF000
    mov ds, ax
    xor ax, ax
    mov ss, ax
    mov sp, 0x1000

    /* 1. Reset Sound Blaster 16 DSP (port 226h -> read 0xAA from 22Ah) */
    mov dx, 0x0226
    mov al, 0x01
    out dx, al
    mov al, 0x00
    out dx, al
wait_aa:
    mov dx, 0x022E
    in  al, dx
    test al, 0x80
    jz wait_aa
    mov dx, 0x022A
    in  al, dx

    /* Turn DSP speaker ON (cmd 0xD1) */
    mov dx, 0x022C
    mov al, 0xD1
    out dx, al

    /* Set CT1745 Mixer Master (0x30/0x31) & FM (0x34/0x35) to max (0xF8) */
    mov dx, 0x0224
    mov al, 0x30
    out dx, al
    inc dx
    mov al, 0xF8
    out dx, al
    dec dx
    mov al, 0x31
    out dx, al
    inc dx
    mov al, 0xF8
    out dx, al
    dec dx
    mov al, 0x34
    out dx, al
    inc dx
    mov al, 0xF8
    out dx, al
    dec dx
    mov al, 0x35
    out dx, al
    inc dx
    mov al, 0xF8
    out dx, al

    /* 2. Enable OPL3 mode (bank 1 reg 0x05 = 0x01) + WSE (bank 0 reg 0x01 = 0x20) */
    mov bl, 0x05
    mov bh, 0x01
    call opl_w1
    mov bl, 0x01
    mov bh, 0x20
    call opl_w0

    /* 3. Program FM Instruments (Ch 0 Lead, Ch 1 Harmony, Ch 2 Bass, Ch 6-8 Rhythm) */
    lea si, init_regs
init_loop:
    mov bl, [si]
    mov bh, [si+1]
    cmp bl, 0xFF
    je init_done
    call opl_w0
    add si, 2
    jmp init_loop
init_done:

    /* 4. Step through song table, synchronized to OPL3 hardware Timer 1 */
    lea si, song_data
    mov cx, {len(rows)}

song_loop:
    push cx

    /* Key-off channels that are re-triggering */
    mov al, [si+6]
    test al, 0x01
    jz skip_off0
    mov bl, 0xB0
    xor bh, bh
    call opl_w0
skip_off0:
    mov al, [si+6]
    test al, 0x02
    jz skip_off1
    mov bl, 0xB1
    xor bh, bh
    call opl_w0
skip_off1:
    mov al, [si+6]
    test al, 0x04
    jz skip_off2
    mov bl, 0xB2
    xor bh, bh
    call opl_w0
skip_off2:
    /* Clear rhythm trigger bits before retriggering */
    mov bl, 0xBD
    mov bh, 0x20
    call opl_w0

    /* Small 1-tick gap so envelope key-on rising edge is clean */
    mov cx, 1
    call wait_ticks

    /* Channel 0 (Lead) */
    mov bl, 0xA0
    mov bh, [si+0]
    call opl_w0
    mov bl, 0xB0
    mov bh, [si+1]
    call opl_w0

    /* Channel 1 (Harmony, right-panned) */
    mov bl, 0xA1
    mov bh, [si+2]
    call opl_w0
    mov bl, 0xB1
    mov bh, [si+3]
    call opl_w0

    /* Channel 2 (Bass, left-panned) */
    mov bl, 0xA2
    mov bh, [si+4]
    call opl_w0
    mov bl, 0xB2
    mov bh, [si+5]
    call opl_w0

    /* Rhythm percussion (0xBD = 0x20 | r_bits) */
    mov bl, 0xBD
    mov bh, [si+7]
    or  bh, 0x20
    call opl_w0

    /* Wait 1 eighth-note (~175 ms = 14 Timer-1 ticks of 12.5 ms each) */
    mov cx, 14
    call wait_ticks

    add si, 8
    pop cx
    dec cx
    jnz song_loop

    /* Release all notes and wait 25 ticks (~310 ms) for tail */
    mov bl, 0xB0
    xor bh, bh
    call opl_w0
    mov bl, 0xB1
    xor bh, bh
    call opl_w0
    mov bl, 0xB2
    xor bh, bh
    call opl_w0
    mov bl, 0xBD
    mov bh, 0x20
    call opl_w0
    mov cx, 25
    call wait_ticks

    hlt

/* Write Bank 0 OPL register BL = BH (ports 388h / 389h) */
opl_w0:
    mov dx, 0x0388
    mov al, bl
    out dx, al
    inc dx
    mov al, bh
    out dx, al
    ret

/* Write Bank 1 OPL3 register BL = BH (ports 38Ah / 38Bh) */
opl_w1:
    mov dx, 0x038A
    mov al, bl
    out dx, al
    inc dx
    mov al, bh
    out dx, al
    ret

/* Wait CX hardware Timer-1 overflows (reload 0x64 => 156 * 80us = 12.48 ms) */
wait_ticks:
wt_loop:
    mov bl, 0x04
    mov bh, 0x80
    call opl_w0
    mov bl, 0x02
    mov bh, 0x64
    call opl_w0
    mov bl, 0x04
    mov bh, 0x21
    call opl_w0
wt_poll:
    mov dx, 0x0388
    in  al, dx
    test al, 0x40
    jz wt_poll
    loop wt_loop
    mov bl, 0x04
    mov bh, 0x60
    call opl_w0
    ret

init_regs:
    /* Ch 0: Bright Arcade Square-FM Lead (L+R stereo, FB=5, WS=2/0) */
    .byte 0x20, 0x22, 0x40, 0x16, 0x60, 0xF3, 0x80, 0x26, 0xE0, 0x00
    .byte 0x23, 0x21, 0x43, 0x04, 0x63, 0xF2, 0x83, 0x27, 0xE3, 0x02
    .byte 0xC0, 0x3A
    /* Ch 1: Warm FM Electric Piano Harmony (Right-panned CHA=0,CHB=1) */
    .byte 0x21, 0x22, 0x41, 0x1E, 0x61, 0xF4, 0x81, 0x46, 0xE1, 0x01
    .byte 0x24, 0x21, 0x44, 0x0A, 0x64, 0xF3, 0x84, 0x36, 0xE4, 0x00
    .byte 0xC1, 0x26
    /* Ch 2: Punchy Russian Folk FM Bass (Left-panned CHA=1,CHB=0) */
    .byte 0x22, 0x21, 0x42, 0x12, 0x62, 0xF5, 0x82, 0x37, 0xE2, 0x00
    .byte 0x25, 0x21, 0x45, 0x06, 0x65, 0xF4, 0x85, 0x27, 0xE5, 0x01
    .byte 0xC2, 0x1C
    /* Rhythm Ch 6 (Bass Drum), Ch 7 (HH + SD), Ch 8 (TOM + TC) */
    .byte 0x30, 0x00, 0x50, 0x10, 0x70, 0xF8, 0x90, 0x48, 0xF0, 0x00
    .byte 0x33, 0x00, 0x53, 0x08, 0x73, 0xF6, 0x93, 0x57, 0xF3, 0x00
    .byte 0xC6, 0x34, 0xA6, 0x50, 0xB6, 0x05
    .byte 0x31, 0x01, 0x51, 0x12, 0x71, 0xF8, 0x91, 0x69, 0xF1, 0x00
    .byte 0x34, 0x01, 0x54, 0x0C, 0x74, 0xF7, 0x94, 0x48, 0xF4, 0x00
    .byte 0xC7, 0x30, 0xA7, 0x20, 0xB7, 0x0A
    .byte 0x32, 0x01, 0x52, 0x10, 0x72, 0xF6, 0x92, 0x47, 0xF2, 0x00
    .byte 0x35, 0x01, 0x55, 0x10, 0x75, 0xF6, 0x95, 0x47, 0xF5, 0x00
    .byte 0xC8, 0x30, 0xA8, 0x50, 0xB8, 0x08
    .byte 0xFF, 0xFF

song_data:
"""
    for row in rows:
        asm += "    .byte " + ", ".join(f"0x{b:02x}" for b in row) + "\n"

    # Reset vector at F000:FFF0 -> far jump to F000:0000
    asm += """
    .org 0xFFF0
reset_vec:
    .byte 0xEA
    .word 0x0000, 0xF000
    .org 0x10000
"""
    with open(out_path, "w", newline="\n") as f:
        f.write(asm)
    print(f"Generated {out_path} ({len(rows)} eighth-note steps, ~{len(rows)*0.185:.1f}s)")


if __name__ == "__main__":
    emit_asm(sys.argv[1])
