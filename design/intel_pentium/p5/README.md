# Intel Pentium P5

[Issue #414](https://github.com/hevangel/ai_hw_engineer/issues/414) ·
[Family and sources](../README.md) · [Specification](spec/spec.md) ·
[Plan](plans/implementation_plan.md) · [Results](report/final_report.md)

[p5_fetch](src/p5_fetch.sv) starts at physical FFFFFFF0h after reset.
Its 8 KiB two-way code cache uses [p5_code_read](src/p5_code_read.sv)
for uncached reads and 32-byte line fills. [p5_decode](src/p5_decode.sv)
collects instructions with 16-bit defaults. [p5_scalar](src/p5_scalar.sv) executes
a single-issue subset with [16-bit effective addressing](src/p5_ea16.sv),
segment transfers, repeated stores, [stack frames](src/p5_stack_sequence.sv),
near and far calls, real-mode interrupts and a subset of ring-zero
protected mode with paging disabled.
The Bochs legacy BIOS emits its build date and initializes interrupt
vectors using 32-bit shifts and repeated dword stores. It completes keyboard and PIC initialization and scans an empty PCI bus.
With the pinned VGA ROM, the BIOS checksums the image and calls its
entry at C000:0003. VGA firmware installs INT 10h and starts mode 3.
It loads the DAC, clears 32 KiB of text memory and programs the cursor.
The nested INT 10h loads 256 font glyphs using REP MOVSB. The option
ROM writes its banner to text memory and returns to the system BIOS.
Firmware reinstalls mode 3, probes eight empty ATA device slots and
writes the F12 boot menu prompt. The harness injects IRQ0 at 55 enabled
halts. The BIOS advances its clock, reports no bootable device in text
RAM and halts with IF clear at F000:0C47. The test checks memory and
port traffic. There is no display controller or timed PIT model. The optional ATA
fixture executes the DOS master boot record, the partition loader and
PC DOS through COMMAND.COM and AUTOEXEC.BAT into DOOM.EXE startup.
Data operations use
a separate stalled memory interface. No 386 or 486 core is instantiated.

## General core with 32-bit code

![Doom E1M1 frame rendered by p5_core](report/assets/doom_e1m1_rtl.png)

The frame above is Doom 1.9 shareware E1M1 at 150,000,000 instructions after
reset. It was assembled from the VGA writes and DAC programming that
`p5_core` performed in simulation, while the replay bench checked every one
of those instructions against the Unicorn reference. The
[animation](report/assets/doom_e1m1_rtl.gif) shows the last 40 of the
126 captured page flips. Input, sound and real timing are not modeled, so
the player stands still.

![Quake start map rendered by p5_core](report/assets/quake_first_frame.png)

Quake 1.06 shareware (`+map start`) also reaches its first 3D frames. This one was
drawn on an initially blank display, with every instruction checked in the same
way, but the run started from a checkpoint of the reference, 28 million
instructions earlier, and not from reset. See the
[report](report/final_report.md) and
[Start far into a program](#start-far-into-a-program).

[p5_core](src/p5_core.sv) is a general IA-32 core that runs real mode and
protected mode at rings 0 to 3 with 16 and 32-bit segments, paging,
exceptions, VM86, SMM, hardware task switches and [x87](src/p5_fpu.sv) with the
[eight-stage FPU pipeline](spec/spec.md#fpu-pipeline). It issues up to two instructions per clock into the U and V pipes, with a
256-entry [branch target buffer](src/p5_btb.sv). [p5_cpu](src/p5_cpu.sv) adds
the 8 KiB MESI [data cache](src/p5_dcache.sv), separate from the 8 KiB
[code cache](src/p5_prefetch.sv), and the [64-bit bus](src/p5_biu.sv). The
[local APIC](src/p5_apic.sv) of the 90 MHz and later parts is included with
`APIC = 1`. The [specification](spec/spec.md#general-core-p5_core) lists the
features, the differences from the chip's timing, what is absent and the
assumptions. `p5_scalar` and its directed benches remain for the
earlier checkpoints.

[tb_replay](tb/tb_replay.sv) compares the core with any reference archive,
one retirement at a time, without boot-specific checks. Port input values
come from the archive and INS data from the matching reference write, so
no device model is needed. It can also write VGA frames and print the
text screen.

```sh
./scripts/run_core.sh                       # lint, build, all fixtures in parallel
python3 tb/oracle.py "$P5_BIOS" "$P5_VGA_ROM" "$P5_DISK" \
  --record-reference --timer --budget 20000000 --output-dir work/reference/timer
./scripts/run_core.sh work/reference/timer +progress=1000000 +text +frames=work/frame
```

`--timer` programs the oracle's deterministic IRQ0 from the guest's PIT
divisor (8 instructions per PIT clock) and 8259A state and records the
delivery rows in `disk.irq`. The bench delivers INTR at the same rows.
[test_core32.py](tb/test_core32.py) builds a ROM that enters flat 32-bit
protected mode and runs seeded random 32-bit and 16-bit-operand forms.
Unicorn produces the expected archive through the same oracle.
[test_core_arch.py](tb/test_core_arch.py) and
[test_core_system.py](tb/test_core_system.py) are directed programs for behavior
the emulator gets wrong or does not model. Their expected values come from
the Intel manuals. [test_fpu_hw.py](tb/test_fpu_hw.py) takes x87 results from the
Intel processor it runs on; a recorded set is in the repository.
[p5_snooper.svh](tb/p5_snooper.svh) adds a second bus master with a cache of its
own to any run (`+snoop`).

### Start far into a program

The exact oracle runs about 14,000 instructions per second. `--fast-forward`
lets Unicorn run natively between timer ticks, interrupts and exceptions, about
10 million per second, and saves checkpoints. An exact recording can start from
one, and `tb_replay` then loads its state into the core
([p5_start.svh](tb/p5_start.svh)). For Quake (disk from
[prepare_quake_disk.py](tb/prepare_quake_disk.py)):

```sh
python3 tb/oracle.py "$P5_BIOS" "$P5_VGA_ROM" work/quake.img --explore \
  --window-start 0 --window-count 1 --timer --fast-forward --budget 113000000 \
  --save-state-every 4000000 --state-dir work/states --output-dir work/ffwd
python3 tb/oracle.py "$P5_BIOS" "$P5_VGA_ROM" work/quake.img --record-reference \
  --timer --resume-state work/states/state-84000000 --budget 112000000 \
  --output-dir work/reference/quake-84m
work/replay_core/Vtb_replay +dir=work/reference/quake-84m +cache +blank \
  +frames=work/frame +frame_every=500000
```

The fast-forward counts each REP iteration, so its index is not that of an exact
run. That does not weaken the check: the core is compared with an exact
recording from the checkpoint on. [test_checkpoint.py](tb/test_checkpoint.py)
checks that both paths reach the same state.

The oracle runs 32-bit code segments on a second Unicorn engine, because
Unicorn's 16-bit mode truncates the resume address to 16 bits. It also
reads registers through the C API. It reproduced the 8,000,000-row archive
byte for byte and runs about three times faster than before. With 32-bit
code, Capstone 5.0.7 identifies instructions whose flags are undefined:

```sh
python3 -m pip install unicorn==2.1.4 capstone==5.0.7
```

To build the disk used for the core results, see
[Optional read-only DOS disk](#optional-read-only-dos-disk).

## Reproduce

Use Yosys, Verilator, Make, a C++ compiler and Python 3 with Unicorn 2.1.4.
From this directory, in a Python virtual environment, run

```sh
python3 -m pip install unicorn==2.1.4
mkdir -p work
curl -fL https://raw.githubusercontent.com/bochs-emu/Bochs/21643e717a713369c246095d49a422fea3c6ed80/bochs/bios/BIOS-bochs-legacy -o work/BIOS-bochs-legacy
export P5_BIOS="$PWD/work/BIOS-bochs-legacy"
./scripts/run_all.sh
```

Alternatively set `P5_BIOS` to an existing copy. The oracle checks SHA-256
`ea664bfc414327ee0eff5b62484804774ccf95ddebf87c1e982d3d63aceeef62`.
Use `./scripts/run_scalar.sh` for only the firmware and directed instruction
tests. Run `tb/run_word_shifts.sh` for the word shift and rotate regression.
Run `python3 -m unittest discover -s tb -p test_protected_interrupt.py`
to check the protected interrupt oracle without guest media. The scalar
suite exercises an INT and IRETD round trip between two ring-zero
16-bit code segments. The RTL requires pre-accessed code descriptors.
Run `tb/run_protected_add_imm8.sh` for protected ADD, register SUB
and memory DEC. Run `tb/run_protected_lea.sh` for address calculations
and stack arguments. Run `tb/run_protected_pusha.sh` for protected
16-bit PUSHA and POPA, including precise stops on a wrapping frame.
Run `tb/run_protected_modrm.sh [count]` for randomized protected ModR/M
forms, segment overrides, null and code-segment DS loads and limit stops.
The [ADD and LEA proofs](formal/p5_add_lea_proof.md)
run with `scripts/run_add_lea_formal.sh`.
Run `scripts/run_word_ea_formal.sh` for the standalone
[16-step proof of word ADD/SUB decoding and addressing](formal/p5_word_ea_proof.md).
Run `scripts/run_imm_packet_formal.sh` for the [immediate packet
proofs](formal/p5_imm_packet_proof.md). Run `tb/run_protected_es_store.sh`
and `tb/run_protected_test_imm.sh` for ES stores and TEST branches.
Run `tb/run_protected_word_rmw.sh` for protected word ADD and SUB,
including stalled transfers and DS/SS limits. Run `tb/run_protected_movsw.sh`
for single MOVSW, direction, wrapping and segment bounds.
Run `tb/run_protected_or_lmsw.sh` for protected OR, register LMSW and
the DOS/16M call sequence.
Run `tb/run_protected_memory_push.sh` for the DOS/16M stack helper,
including stack wrap and segment limit tests.
Run `tb/run_protected_ss_cmp.sh` to check protected SS comparisons,
AND AX,imm16 and precise stops. Run
`python3 -m unittest discover -s tb -p test_oracle_window.py` to test
the optional trace window without guest media.
The generated ROM images and traces stay under ignored `work/`.

### Optional VGA ROM probe

To execute the option ROM, use the same Bochs revision as
the main BIOS. Set both ROM variables before running the suite.

```sh
curl -fL https://raw.githubusercontent.com/bochs-emu/Bochs/21643e717a713369c246095d49a422fea3c6ed80/bochs/bios/VGABIOS-lgpl/VGABIOS-lgpl-latest.bin -o work/vga.bin
export P5_VGA_ROM="$PWD/work/vga.bin"
./scripts/run_all.sh
```

Expected VGA SHA-256 is
`157ee2e631c429114e48a8051c029ee79f1dc5adae59dd18178a6c6673c7cf37`.
Leave `P5_VGA_ROM` unset to exercise the absent-ROM path.

### Optional read-only DOS disk

With both ROM paths set, point `P5_DISK` at an authorized raw disk.
This fixture expects 615 cylinders, four heads, 17 sectors per track,
512-byte sectors and a DOS MBR that relocates to 0600h and boots the
active partition at LBA 17. The checks depend on the PC DOS disk layout
and file version in the [test report](report/final_report.md). The image
is opened read-only.

```sh
export P5_DISK=/path/to/doom.img
./scripts/run_scalar.sh
```

To build a compatible disk from public downloads, fetch the PCjs PC DOS
3.30 20 MB disk and the Doom 1.9 shareware release, then run the
preparation script. It checks both SHA-256 values, keeps the PC DOS
system files and places CONFIG.SYS, AUTOEXEC.BAT, DOOM.EXE and DOOM1.WAD
at the clusters the bench checks. It is not byte-identical to the
original image (SHA-256 `5f33e86c…`), whose other files are unknown.
The reference reaches the same PUSHA stop 442 retirements earlier.

```sh
curl -fL https://harddisks.pcjs.org/pcx86/20mb/PCDOS330-WIN310-VGA.json -o work/PCDOS330-WIN310-VGA.json
curl -fL https://youfailit.net/pub/idgames/idstuff/doom/doom19s.zip -o work/doom19s.zip
python3 tb/prepare_doom_disk.py work/PCDOS330-WIN310-VGA.json work/doom19s.zip work/doom.img
export P5_DISK="$PWD/work/doom.img"
```

The extra run selects the hard disk first and skips the F12 delay.
It verifies the MBR, volume loader, root directory and IBMBIO.COM.
After following the FAT16 chain and relocating the resident code,
DOS saves the BIOS vectors, installs handlers, copies the diskette
parameter table and queries memory and the clock. It programs RTC control registers
A and B, then checks and converts the fixed date of December 31, 1994.
DOS computes 5,478 days since January 1, 1980 and calls the saved BIOS
handler through its INT 13h hook to query drive geometry. DOS builds both
floppy entries and rereads the MBR and FAT16 boot sector through INT 13h.
The bench checks the hard disk entry against the volume parameters.
DOS links the hard disk to the two floppy entries and scans all four
partition slots. Its resident driver reads the first FAT into 9AA0:0000.
The bench compares all 41 sectors with the image and checks the FAT
chain for IBMDOS.COM. The loader reads the kernel into 05B9:0000 and
relocates it to 023A:0000. The bench checks all 60 sectors at both
locations. IBMDOS.COM completes 12 device initialization requests and
links three drive parameter blocks. DOS installs INT 20h and INT 21h,
builds its initial PSP, copies it to 0983:0000 and inherits three handles.
The kernel creates a free memory block at 0982:0000 and returns to
IBMBIO.COM. The loader builds current directories for A, B and C,
hooks INT 2Fh and switches the current PSP via INT 21h function 50h.
DOS installs INT 24h, allocates conventional memory, selects C and
requests a read-only open of `\CONFIG.SYS`. DOS reserves handle 3 and
checks drive C through the block driver. DOS reads the first FAT sector
and rebuilds the drive parameters. The bench checks the padded 8.3
name, the absolute path `C:\CONFIG.SYS` and the device name search.
The root directory read returns CONFIG.SYS in slot 3. DOS returns
handle 3, seeks to byte 22, rewinds and reads all 22 bytes. The
bench compares the buffer with the sector read from disk LBA 12900.
DOS closes the file, consumes all ten token bytes and stores the
values for FILES=30 and BUFFERS=80. The loader extends the file table,
links the disk buffers and starts COMMAND.COM. AUTOEXEC.BAT prints
`DOOM BOOT START` and runs `DOOM -warp 1 1 -skill 2 -nosound -nomouse -nojoy`.
The bench checks the DOS executable entry, command tail, x87 probe and
P5 CPUID signature. The DOS extender enters protected mode and dispatches
INT 31h function 0006h to look up the base of selector 0070h. Function
0007h then sets selector 0060h to the returned base of 0001FFC0h.
Both calls return with carry clear. The extender builds 17 interrupt
entries, returns to real mode and queries the BIOS for extended memory.
The disk fixture models 16 MiB. DOS/16M writes and reads back its probe
pattern at 00FFFFF0h, then repeats the DPMI calls twice with different stack pointers.
The extender returns through the protected stack, jumps to selector
0070h and updates extended memory at 00100000h. LES sets the accessed
bit for selector 0060h. The extender shifts a stack argument, loads the
new local descriptor table at 00100010h and clears 767 bytes there.
The SAR DX,1 and RCR AX,1 loop runs, and the extender loads ES
from the relocated GDT in extended memory. The extender updates a
32-bit value with ADD and ADC, compares a stack argument and scans
descriptors. The protected memory PUSH and stack helper return with
AX=0007h. The extender executes OR AL,01h and LMSW AX, returns to
real mode, invokes DOS INT 21h with AH=4Ah and relocates 54,512 bytes.
Protected word ADD and SUB update the relocated data, and four single
MOVSW instructions copy eight bytes. The ES immediate store writes 01h at
104020h. The extender tests the copied data, loads ES=0080h and sets
the accessed bit of the DPL 3 data descriptor. The protected ADD loop
advances through the remaining disk reads. The extender builds stack
arguments with LEA and enters the INT 21h handler at 0070:0C9E.
On the rebuilt disk the replay executes PUSHA, returns from the INT 21h
handler and runs 3,923 more instructions of the DOS/16M kernel. It stops
at retirement 1,505,350, physical 1A54Eh, on an IRETD to selector 0080h.
That code segment has limit 5E3Fh and is not yet accessed, while the RTL
only accepts pre-accessed 64 KiB code segments.
Gameplay and an interactive DOS prompt remain unverified.

The disk image is external. Generated traces and memory logs can contain disk bytes
and stay under ignored `work/`.

### Inspect a reference trace window

Use the external ROMs and disk above to inspect the DOS/16M INT 21h.
This runs Unicorn independently of the RTL and bypasses the usual
disk checkpoint. Indices start at zero and each REP counts once.

```sh
python3 tb/oracle.py "$P5_BIOS" "$P5_VGA_ROM" "$P5_DISK" --explore \
  --budget 1501870 --window-start 1501866 --window-count 4 \
  --output-dir work/int21
```

Inspect `work/int21/disk.window.jsonl` for the four instructions and
`disk.status.json` in the same directory for the stop reason. The
expected result is budget exhaustion after entering 0070:0C9E. To
stop before a particular physical PC, add `--checkpoint 0x22c6e`.

### Reuse a long reference run

The [ATA audit](tb/README_ata_replay.md) derives expected command and
word counts for a prefix from the archive. Check them before adjusting
the disk assertions. Only the bench verifies the actual PIO transfers.

To capture instruction bytes alongside the full archive, add
`--window-start N --window-count K` to the recording command. The
[archive window guide](tb/README_archive_window.md) shows how to join
those rows with a replay diagnosis.

`--record-reference` opts into streaming a full disk trace and ordered memory
log in the same `.trace` and `.mem` formats read by `tb_scalar.sv`. It runs to
the configured retirement budget, an optional physical `--checkpoint`, or an
unsupported reference operation, and writes a status file with the actual
stop reason. Give it a separate output directory so it cannot replace the
default `work/` checkpoints. The exporter validates row counts,
PC continuity, cumulative memory counts and transaction order before installing
an output prefix. It uses row N as the stop instruction for an N-retirement
prefix; when N is the source row count, it uses the archived terminal stop.
After HLT the oracle injects an interrupt, so the next PC can differ
from the recorded fall-through address. Rows are selected by retirement index, so repeated PCs remain separate, and
REP instructions retain the oracle's existing one-row grouping.

With the authorized BIOS, VGA ROM and disk image set as above, record enough
retirements to contain the instruction after the existing checkpoint, then
export the existing 1,501,869-retirement prefix:

```sh
python3 tb/oracle.py "$P5_BIOS" "$P5_VGA_ROM" "$P5_DISK" \
  --record-reference --budget 1700000 \
  --output-dir work/reference/doom-1700000
cat work/reference/doom-1700000/disk.status.json

python3 tb/export_trace_prefix.py \
  --source-dir work/reference/doom-1700000 \
  --retirements 1501869 \
  --output-dir work/replay/doom-1501869/work
```

The exporter writes `disk.trace`, `disk.mem`, `disk.hex`, `vga.hex` when
present, and `disk.prefix.json` under the separate replay directory. The
expected baseline header is `1501869 22c71 60`, with 1,611,637 ordered
memory transfers. With the default disk checkpoint in `work/`,
compare the four files before replay.

```sh
for suffix in trace mem hex; do
  cmp "work/disk.$suffix" "work/replay/doom-1501869/work/disk.$suffix"
done
cmp work/vga.hex work/replay/doom-1501869/work/vga.hex
```

The scalar bench reads fixtures relative to its working directory.
Build it without a disk, then run it from the isolated replay directory
to preserve the original files. Set `P5_DISK` to an absolute path.

```sh
env -u P5_DISK ./scripts/run_scalar.sh
bench="$PWD/work/scalar/Vtb_scalar"
(cd work/replay/doom-1501869 && "$bench" +vga "+disk=$P5_DISK")
```

Any non-default prefix is still a valid bench-format fixture, but the scalar
bench's end-of-run disk assertions are written for its full DOS checkpoint.
A replay of an earlier prefix can therefore stop at its expected PC yet fail
those checkpoint-completion assertions. Such a reference prefix by itself is
not evidence of an RTL pass.

Run the reusable-trace and prefix-format tests without guest media using
`python3 -m unittest discover -s tb -p 'test_trace_replay.py' -v`.

The [replay confirmation guide](tb/README_confirm_replay.md) shows how to
automate the long run and verify a candidate stop with a second replay
of the exact prefix. Both runs use the same bench and disk.

### Diagnose a failed replay

The [replay diagnostic guide](tb/README_replay_diagnostics.md) shows how
to find the first failing step, inspect the expected memory accesses and
join instruction bytes from a matching oracle window. Use the full archive
for context beyond the current RTL stop.
