#!/usr/bin/env python3
"""Compose a 4 KiB SCELBI-8H memory image (hex, one byte per line).

Programs, transcribed from the SCELBI-8H Users Manual (scelbi.com scan,
chapter 3) unless noted:

  flash   "Light flasher" demonstration, manual p.28. Starts at START
          (page 00 loc 025 octal). Documented relocations for the fixed
          reset vector at address 0: address 0 jumps to START, START's
          JMP NEWPNT operand is retargeted to a copy of the displaced
          NEWPNT entry bytes at 0x0040, which jumps back to loc 007.
  diag    "Memory test" diagnostic, manual pp.23-24. Runs on page 00;
          the page under test is selected with register H (the operator
          used the front-panel INTERRUPT facility, manual p.27). The
          reset trampoline at 0x0040 sets H/L (page from --page, given
          as a hex high-address byte) and jumps to NEWTES; the CAL AGAIN
          operand is retargeted to a copy of the AGAIN subroutine at
          0x0047 because the trampoline displaces it at address 0.
All program bytes are exact transcriptions (octal machine codes in
the manual listings) apart from the relocations noted above. Usage:
  prepare_8h_image.py flash OUT.hex
  prepare_8h_image.py diag OUT.hex [--page 01]
Page/addresses in codes below are octal in the manual; bytes are hex.
"""
import sys
from pathlib import Path

MEM = 4096

# Memory-test diagnostic, manual p.24 (page 00 loc 000-037 octal).
DIAG = [
    0xA8, 0xF8, 0xC7, 0xA0, 0x48, 0x0D, 0x00, 0x3E,  # AGAIN XRA LMA LAM NDA JFZ STOP LMI 377
    0xFF, 0xC7, 0x04, 0x01, 0x2B, 0xFF,              # LAM ADI 001 RTZ STOP(HLT 377)
    0xA8, 0x1E, 0x80, 0x46, 0x00, 0x00,              # NEWTES XRA LDI 200 CAL AGAIN
    0x30, 0x48, 0x11, 0x00, 0x19, 0x48, 0x11, 0x00,  # INL JFZ GO DCD JFZ GO
    0x00, 0x44, 0x0E, 0x00,                          # ALDONE(HLT 000) JMP NEWTES
]

# Light flasher, manual p.28 (page 00 loc 000-031 octal).
FLASH = [
    0x28, 0xC5, 0x04, 0xC0, 0x48, 0x09, 0x00, 0x2E,  # NEWPNT INH LAH ADI 300 JFZ LOOP1 LHI 000
    0x00, 0xC7, 0x20, 0x48, 0x09, 0x00, 0x18, 0xC3,  # LOOP1 LAM INE JFZ LOOP1 IND LAD
    0x04, 0xE8, 0x48, 0x09, 0x00, 0x1E, 0x00, 0x44,  # ADI 350 JFZ LOOP1 START LDI 000 JMP NEWPNT
    0x00, 0x00,
]

def jmp(addr):
    return [0x44, addr & 0xFF, (addr >> 8) & 0xFF]


def compose_diag(page):
    mem = bytearray(MEM)
    mem[0:len(DIAG)] = DIAG
    mem[0:3] = jmp(0x0040)
    # Operator-equivalent stub: H = page under test, L = 0, JMP NEWTES (0x0E).
    mem[0x40:0x47] = [0x2E, page, 0x36, 0x00] + jmp(0x000E)
    # Displaced AGAIN subroutine copy at 0x47; retarget CAL AGAIN (at 0x11).
    mem[0x47:0x47 + 14] = DIAG[0:14]
    mem[0x12] = 0x47
    mem[0x13] = 0x00
    return mem


def compose_flash():
    mem = bytearray(MEM)
    mem[0:len(FLASH)] = FLASH
    mem[0:3] = jmp(0x0015)  # START (loc 025 octal = 21) is the documented entry
    mem[0x18] = 0x40        # START's JMP NEWPNT operand -> displaced-entry copy
    mem[0x19] = 0x00
    # NEWPNT entry copy through its JFZ LOOP1 (loc 000-006); the JFZ
    # operand still names LOOP1 at 0x0009, and fall-through (H reached
    # 300 octal) continues at loc 007 (LHI 000, reset H to page 00).
    mem[0x40:0x4A] = FLASH[0:7] + jmp(0x0007)
    return mem


def main():
    kind, target = sys.argv[1], Path(sys.argv[2])
    if kind == "flash":
        mem = compose_flash()
    elif kind == "diag":
        page = 0x01
        if len(sys.argv) > 4 and sys.argv[3] == "--page":
            page = int(sys.argv[4], 16)
        elif len(sys.argv) > 3:
            raise SystemExit("diag usage: prepare_8h_image.py diag OUT.hex [--page HH]")
        mem = compose_diag(page)
    else:
        raise SystemExit(__doc__)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text("".join(f"{b:02x}\n" for b in mem), encoding="ascii")
    print(f"Composed {kind} -> {target}")


if __name__ == "__main__":
    main()
