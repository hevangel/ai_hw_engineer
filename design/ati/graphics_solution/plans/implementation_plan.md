# ATI Graphics Solution implementation plan

1. **Sources first.** Search for published ATI register documentation
   before any reverse engineering. None exists beyond the 16-colour mode
   in ATI's own `GSDEMO1.C`. Secure the user manual and the V1.0 diskette
   and pin hashes in `scripts/get_inputs.py`. Recover the rest of the
   register map by a scoped disassembly of `MS.COM`: only the port-write
   helpers, the CRTC loader, the mode paths and the resident Ctrl+Alt+Del
   handler, each recorded in spec section 9. Every gap is a numbered
   assumption (A1-A10).
2. **Independent reference model.** `scripts/gs_model.py` is written from
   the spec, not from the RTL. It covers decode for both personalities,
   CRTC register masks, the VRAM offset per mode and the pixels of every
   mode (attributes, blink, cursor, palettes, Plantronics planes, ATI plane
   pairs). It also gives frame geometry (dots per line, lines, sync widths,
   border) and the requested dot clock. It checks whole RTL frames and
   every read.
3. **RTL.** A synchronous MC6845 (`ati_gs_crtc`), a combinational pixel
   generator (`ati_gs_pixel`), synchronous RAM/ROM and a card top with the
   register file, decode, a four-read fetch sequencer per character and
   registered outputs. One clock, with the character clock as an enable.
   `clk_sel` reports which crystal the board would select. Lint with
   `-Wall`; waivers apply only to documented unused register bits.
4. **Trace bench.** `tb/gs_tb.cpp` replays bus traces (`IOW`, `IOR`, `MW`,
   `MR`, `FILL`, `FRAMES`, `DUMP`) and dumps whole frames, one byte per
   dot. `scripts/gen_tests.py` writes 19 directed traces using BIOS and
   ATI CRTC tables, plus random traces over 12 mode kinds. A coverage gate
   requires all nine display modes.
5. **Authentic software.** `scripts/run_dos.py` runs ATI's GSDEMO1.COM and
   MS.COM on an 8086 (unicorn 2.1.4) with a minimal DOS/BIOS. Their port
   and memory writes become traces. The frames must match the model and
   expectations derived from ATI's source (`check_software.py`).
6. **Formal, mutation, synthesis, run_all.** SBY prove/cover for the CRTC
   and the card top (RAM/ROM black-boxed). Twelve planted faults must each
   fail a trace. Yosys `synth` with RAM/ROM black-boxed, `check -assert`
   and no latches. `run_all.sh` runs everything from a clean work
   directory.
7. **Documentation and tracking.** README, spec, plans, report and the
   design index; GitHub issue #516.

8. **Variants.** One module, `VARIANT` 0/1/2 for the CW16800-A, CW16800-B
   (Plus) and 18700 (GS-SC). The register function differs only where a
   source supports it (spec 1.1, A9, A11). The model takes `--variant`.
   Every gate runs on all three, with per-variant mode gates, formal tasks,
   mutants and synthesis.

The ATI EGA Wonder can reuse
the CRTC, the trace bench, the model structure and the DOS harness.
