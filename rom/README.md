# ROM software and games

This folder holds the copyrighted software images (ROMs and software sets)
used to test the systems under `system/`. It is **not part of the GitHub
repository**: each subfolder is gitignored so the binary images never enter
Git. They are local scratch material only — obtain them legally from your own
hardware or a licensed source.

## Layout (one subfolder per game/set)

| Subfolder | Source | Description |
|---|---|---|
| `puckman/` | local | `puckman.zip` — Puckman/Pac-Man software set (Namco, 1980). Contains the four 4 KiB program ROMs `pacman/pacman.6e`, `pacman.6f`, `pacman.6h`, `pacman.6j` (Puckman naming variant: `puckman*` ROMs map to the same PCB addresses) plus a large collection of Namco-derived arcade sets used as cross-references during bring-up and regression. |

## How Pac-Man uses these images

The Pac-Man system (`system/pac_man/`) builds its 16 KiB ROM image from the
four program ROMs at `puckman/pacman/pacman.6e|6f|6h|6j` (load addresses
0x0000, 0x1000, 0x2000, 0x3000). The `puckman*` variants are the same PCB
under the "Puckman" branding. See `system/pac_man/scripts/fetch_roms.py` and
`system/pac_man/spec/spec.md` for how the staged `$readmemh` image is produced
and verified (CRC-32 against the canonical MAME pacman driver checksums).

## Adding a new game

Create `rom/<game>/` with the binary images, add a row to the table above, and
the `rom/<game>/*` glob below keeps the binaries out of Git. Do not commit
copyrighted ROM images.
