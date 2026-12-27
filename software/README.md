# Shared Software Store & Reusable Suites

This directory centralizes pinned software metadata, container decoders, media
readers, and simulator-independent test helpers shared between `design/` and
`system/`.

Copyrighted ROMs and disk images are **never** committed to Git. Downloaded and
decoded binaries live in one shared gitignored cache:

- Default: `work/software_cache/<artifact_id>/`
- Override: set `AI_HW_SOFTWARE_CACHE=/path/to/cache`

## Layout

```text
software/
├── catalog/          # Checked-in provenance manifests (URLs, pinned hashes, decoders)
│   └── ibm_pc.json   # IBM 5150/5160/5170/PS2 Model 30 ROMs & PC DOS media
├── media/
│   └── fat.py        # Independent FAT12 readers (PC160K and BPB-aware)
├── suites/
│   └── dos_console.py  # Adapter-based screen text, scan-code typing, and wait helpers
├── store.py          # Pinned downloader, hash verification, container decoders, CLI
└── tests/            # Offline unit tests (no network or EDA tools required)
```

## CLI Usage

```sh
uv run --no-project python software/store.py list
uv run --no-project python software/store.py info ibm_cga_rom
uv run --no-project python software/store.py ensure ibm_cga_rom
uv run --no-project python software/store.py verify
```

## Python Usage

```python
from software import store
from software.media.fat import read_fat12_bpb_file
from software.suites.dos_console import type_text, wait_for, screen_text

cga_path = store.ensure("ibm_cga_rom")
store.materialize("ibm_cga_rom", dest_dir / "cga.bin")
```

## Running Tests

```sh
uv run --no-project python -m unittest discover -s software/tests -v
```
