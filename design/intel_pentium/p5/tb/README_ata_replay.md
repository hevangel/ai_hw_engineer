# ATA totals from a reference replay archive

`tb/audit_ata_replay.py` reads the existing P5 `disk.trace` and `disk.mem`
files as streams and derives ATA request totals for a zero-based, exclusive
retirement checkpoint. It does not need a BIOS, ROM, DOS image, disk image,
Unicorn, or a Verilator build. The tool does not edit the archive or bench
assertions.

Run it from `design/intel_pentium/p5`:

```sh
python3 tb/audit_ata_replay.py \
  --archive work/reference/doom-1700000 \
  --retirements 1436869
```

Use `--format json` to produce machine-readable output. `--name` selects a
trace basename other than `disk`.

```sh
python3 tb/audit_ata_replay.py \
  --archive work/reference/doom-1700000 \
  --retirements 1436869 \
  --format json > work/reference/doom-1700000/ata-1436869.json
```

The prefix is exactly rows `[0, N)`. A command written by row `N-1` is
included; a command first written by row `N` is excluded. Repeated PCs remain
separate because the input position is the retirement index. Checkpoints must
be between zero and the archive row count. The tool validates the complete
trace and memory streams, including PC continuity, memory owner order and the
per-row cumulative memory count, before returning totals. A truncated archive
or a checkpoint beyond its recorded rows is an error.

## Counts and transfer evidence

ATA command outputs at port `1F7h` are decoded in retirement order. The
supported requests match the read-only P5 ATA models in `tb/ata.py` and
`tb/ata.svh`: IDENTIFY (`ECh`) requests one 256-word block, and CHS READ
(`20h`) requests the sector-count register times 256 words. CHS uses the
modeled 615/4/17 geometry and 41,820-sector disk. The tool rejects unsupported
commands, LBA reads, zero sector counts (which the current P5 model rejects),
invalid geometry and requests beyond the modeled disk. Reset assertion at
`3F6h` aborts a pending command and resets only registers 2 through 5 as in the
models. The BIOS uses E0h for IDENTIFY. Bit 6 has no addressing effect for this command.

The report distinguishes:

- `requested_chs_sectors`: only sectors from CHS READ commands.
- `requested_blocks_including_identify`: CHS sectors plus one block for each
  IDENTIFY command.
- `expected_pio_words`: requested blocks times 256.
- `observed_pio_word_evidence`: transfer words supported by archive evidence.
- `observed_exact_pio_words` and `observed_rep_candidate_pio_words`: the split
  between joined port/memory words and REP memory candidates. Each command's
  JSON record also reports its CHS-derived LBA and whether its request spans
  a track boundary.
- `incomplete_commands_at_cutoff`: requests with expected words remaining at
  the selected prefix boundary.

An ordinary word input can be joined exactly when the row records an input
from port `1F0h` and its single ordered word write has the same value. The
oracle groups REP INSW into one retirement and intentionally removes its
individual port events. For such a row this tool counts only an ordered run of
contiguous word writes owned by an `F3h`-prefixed retirement while an ATA
command is active. It labels that evidence as a candidate: legacy `.trace`
rows preserve the prefix byte but not the following opcode byte, so they do
not prove that the instruction was INSW. Unrelated RAM writes are never
counted as PIO transfers. These counters do not compare payload bytes against
a disk image.

## Compare archived prefixes

The Batch 7 integration checked these prefixes against the archive.

| Exclusive retirements | CHS reads | Blocks including IDENTIFY | Expected PIO words |
|---:|---:|---:|---:|
| 1,423,349 | 43 | 431 | 110,336 |
| 1,436,869 | 45 | 463 | 118,528 |
| 1,501,869 | 54 | 607 | 155,392 |
| 1,501,890 | 54 | 607 | 155,392 |

The values above are comparison examples, not defaults or hard-coded outputs.
Run the analyzer at each checkpoint to derive results from the archive:

```sh
for retirements in 1423349 1436869 1501869 1501890; do
  python3 tb/audit_ata_replay.py \
    --archive work/reference/doom-1700000 \
    --retirements "$retirements"
done
```

To capture JSON for integration review:

```sh
for retirements in 1423349 1436869 1501869 1501890; do
  python3 tb/audit_ata_replay.py \
    --archive work/reference/doom-1700000 \
    --retirements "$retirements" \
    --format json > "work/reference/doom-1700000/ata-${retirements}.json"
done
```

Use these totals before changing any expected disk assertions. A matching
request total does not establish that the RTL transferred the right data or
passed the checkpoint. Run the normal strict replay and keep all bench checks
enabled.

## Synthetic verification

The standalone test creates small archives in temporary directories and needs
no guest media:

```sh
python3 -m unittest discover -s tb -p 'test_audit_ata_replay.py' -v
python3 -m py_compile tb/audit_ata_replay.py tb/test_audit_ata_replay.py
```

Tests cover IDENTIFY, multiple CHS reads across a track boundary, reset and
abort handling, exclusive cutoffs before and after a command, partial and
complete PIO evidence, exact single-word I/O joins, malformed/truncated
archives, invalid geometry, unsupported commands, over-transfer and streaming
without whole-file reads.
