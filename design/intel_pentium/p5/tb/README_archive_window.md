# Reference archive with a bounded instruction window

`tb/oracle.py` can stream the full disk reference archive and write one
bounded instruction window during the same Unicorn execution. The full
archive retains the existing `disk.trace`, `disk.mem`, `disk.hex` and
`disk.status.json` formats. The optional window is written as
`disk.window.jsonl`, using the same schema as `--explore`.

The window interval is half-open: `--window-start N --window-count K` selects
retirement indices `[N, N+K)`. Indices are zero-based from the reset vector.
Rows include the pre-execution instruction bytes, CS:IP and physical PC,
register snapshots, and ordered data accesses. Repeated PCs remain distinct
retirement rows. REP stays grouped as one retirement with its accesses in
order, and interrupt-entry transactions remain owned by the following
instruction as in the full archive.

The requested window never changes archive termination. Recording continues
until the same instruction budget, optional checkpoint, or unsupported
operation as it would without the window. If the run stops before the
requested interval, the window file is empty. A requested window always
truncates a stale file first. Reusing an output directory for a recording
without a window removes a stale `<name>.window.jsonl` so it cannot be mistaken
for the current run. Invalid or incomplete window arguments are rejected.

`--explore` remains separate: it requires a window and retains only that
window rather than a reusable archive. `--explore` and `--record-reference`
cannot be combined.

## Record the Doom reference and the next RTL window

Set the pinned ROM paths and the authorized read-only DOS disk as described in
the [P5 README](../README.md). Use a separate output directory; the default
disk checkpoint under `work/` is not modified.

```sh
python3 tb/oracle.py "$P5_BIOS" "$P5_VGA_ROM" "$P5_DISK" \
  --record-reference --budget 1700000 \
  --window-start 1501869 --window-count 32 \
  --output-dir work/reference/doom-1700000
```

The command produces the full archive and `work/reference/doom-1700000/disk.window.jsonl`.
Check `disk.status.json` for whether the budget, checkpoint or a modeled
unsupported operation ended the run. The window does not force the run to stop
after index 1501900.

Use the unchanged archive with existing tools:

```sh
python3 tb/export_trace_prefix.py \
  --source-dir work/reference/doom-1700000 \
  --retirements 1501869 \
  --output-dir work/replay/doom-1501869/work

python3 tb/diagnose_replay.py \
  --trace-dir work/reference/doom-1700000 \
  --retirement-index 1501869 --before 3 --after 3 \
  --window-jsonl work/reference/doom-1700000/disk.window.jsonl \
  --output work/reference/doom-1700000/diagnosis.md

python3 tb/confirm_replay.py \
  --archive work/reference/doom-1700000 \
  --bench "$PWD/work/scalar/Vtb_scalar" --disk "$P5_DISK" \
  --output-dir work/confirmation/doom-1501869 \
  --retirement-budget 1700000
```

The prefix exporter, replay diagnostic and confirmation utility continue to
consume the archive in their existing formats. The diagnostic can consume the
new JSONL directly through `--window-jsonl`; replay confirmation continues to
use the full archive and does not require the window.

## Synthetic verification

No ROM, DOS image or disk is needed for these checks:

```sh
python3 -m unittest discover -s tb -p 'test_archive_window.py' -v
python3 -m unittest discover -s tb -p 'test_oracle_window.py' -v
python3 -m unittest discover -s tb -p 'test_trace_replay.py' -v
python3 -m unittest discover -s tb -p 'test_diagnose_replay.py' -v
python3 -m unittest discover -s tb -p 'test_confirm_replay.py' -v
```

The new tests compare `disk.trace`, `disk.mem`, `disk.hex` and
`disk.status.json` byte-for-byte with and without a window; compare the
combined window byte-for-byte with `--explore`; and cover REP grouping,
interrupt access ownership, repeated PCs, access order, early unsupported
stops, empty intersections, invalid arguments and stale window files. A
`tracemalloc` check compares a 30,000-retirement archive with a short run while
capturing the same three-row bounded window, guarding against retention that
grows with the archive length.

Generated archives and windows contain guest-derived data. Keep them under
ignored `work/` directories and outside Git.
