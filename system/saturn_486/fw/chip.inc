/* What the set-up firmware and the boot stub share. Register use follows the
 * chips' specifications in design/intel_420tx. */

.equ CDC, 0xC000            /* configuration window: device 0 */
.equ SIO, 0xC200            /* device 2 */

.macro config dev, reg, value
    mov $\dev + \reg, %dx
    mov $\value, %al
    out %al, %dx
.endm

/* Size the five DRAM rows and set their boundaries, from 32-bit flat mode with
 * the configuration window open. Needs ROWS (five dwords) and TOP_MB; leaves
 * the size in MB in EBP. */
.macro size_dram
/* ---- DRAM: size the five rows ------------------------------------------
 * A row is opened to 32 MB; parts of 9 or 10 address bits repeat every 2 or
 * 8 MB. An empty row reads all ones. */
    xor %ebp, %ebp              /* MB found so far */
    xor %ebx, %ebx              /* row */
row:
    mov %ebx, %ecx              /* rows ebx..4 end 32 MB above the base */
    mov %ebp, %eax
    add $32, %eax
    cmp $255, %eax
    jbe open
    mov $255, %eax
open:
    mov $CDC + 0x60, %edx
    add %ecx, %edx
    out %al, %dx
    inc %ecx
    cmp $5, %ecx
    jne open
    mov %ebp, %esi              /* probe address: base + 4 KB */
    shl $20, %esi
    add $0x1000, %esi
    movl $0x11111111, (%esi)
    xor %eax, %eax
    cmpl $0x11111111, (%esi)
    jne sized
    movl $0x22222222, 0x200000(%esi)
    mov $2, %eax
    cmpl $0x22222222, (%esi)
    je sized
    movl $0x88888888, 0x800000(%esi)
    mov $8, %eax
    cmpl $0x88888888, (%esi)
    je sized
    mov $32, %eax
sized:
    mov %eax, ROWS(,%ebx,4)
    add %eax, %ebp
    mov %ebp, %eax
    mov $CDC + 0x60, %edx
    add %ebx, %edx
    out %al, %dx
    inc %ebx
    cmp $5, %ebx
    jne row
    mov $CDC + 0x60, %edx       /* close the rows not yet written */
    mov %ebp, TOP_MB
.endm

/* Turn on the L2, the L1, posting, PCI bursts and MEMCS#. The F segment and
 * the like must already be set in the attribute map. */
.macro enable_caches
    config CDC, 0x52, 0x00      /* write through, off: the flush of the
                                 * random SRAMs must only invalidate */
    wbinvd
    config CDC, 0x52, 0x07      /* on */
    config CDC, 0x50, 0x04      /* L1 allowed */
    mov %cr0, %eax
    and $0x9FFFFFFF, %eax       /* CD and NW off */
    mov %eax, %cr0
    config CDC, 0x0D, 0xF0      /* latency timer: ISA writes are slow */
    config CDC, 0x53, 0x0B      /* CPU posting, read around write */
    config CDC, 0x54, 0x03      /* PCI posting, CPU to PCI bursts */
    config SIO, 0x44, 0x10      /* MEMCS#: ISA DMA reaches DRAM */
.endm
