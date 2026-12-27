# P5 replay diagnostics

`diagnose_replay.py` maps a Verilator scalar replay failure to the existing
`disk.trace` and `disk.mem` archive. It reads the archive directly, does not
start Unicorn, and writes a short Markdown report. Keep guest images, logs,
archives, and generated reports under ignored `work/` paths.

Run the standalone synthetic tests from `design/intel_pentium/p5`:

```sh
python3 -m unittest discover -s tb -p 'test_diagnose_replay.py' -v
```

## Diagnose a Verilator log

Point `--trace-dir` at the PR #464 archive directory containing both
`disk.trace` and `disk.mem`. A Verilator `$fatal` line with a retirement step
selects that zero-based row automatically. The report goes to stdout unless
`--output` is provided.

```sh
python3 tb/diagnose_replay.py \
  --trace-dir work/reference/doom-1501890 \
  --log work/p5-disk-verilator.log \
  --before 4 --after 8 \
  --output work/p5-first-failure.md
```

Logs that identify only a physical PC are searched against the reference
archive. If that PC occurs more than once, the tool prints the candidate
retirement indices and requires explicit selection; it never silently picks
one repeated instruction address. Select a known row directly with
`--retirement-index`. Index `N` is the terminal stop when the archive header
contains `N` retired rows; that terminal instruction did not retire.

```sh
python3 tb/diagnose_replay.py \
  --trace-dir work/reference/doom-1501890 \
  --log work/p5-disk-verilator.log \
  --retirement-index 1422902 \
  --before 2 --after 4 \
  --output work/p5-selected-window.md
```

The maximum context is 1,001 rows. The archive rows, memory transactions, and
optional window JSONL are streamed; retained trace rows and displayed PC
candidates are capped. A PC-only search takes one sequential pass over the
trace, and a selected context is read in a second pass. The memory file is
scanned with one-record lookahead to retain transaction order and check the
per-row cumulative counts.

## Join instruction bytes from a PR #462 window

The legacy `.trace` format stores the first opcode byte only. Pass a
`disk.window.jsonl` produced for the same archive rows to add full instruction
bytes and pre-instruction state. The tool checks each joined retirement index
and PC, then cross-checks available post-state and ordered data accesses
against the legacy archive before displaying it.

```sh
python3 tb/diagnose_replay.py \
  --trace-dir work/reference/doom-1501890 \
  --log work/p5-disk-verilator.log \
  --before 4 --after 8 \
  --window-jsonl work/p5-window/disk.window.jsonl \
  --output work/p5-first-failure.md
```

The supplied window must cover the selected retirement indices to contribute
bytes. It may be omitted; missing bytes, pre-state, and RTL observations are
reported as unknown. Expected reference state is never copied into the
observed RTL column. `tb_scalar.sv` emits low 16-bit GPR values in its failure
line, so the report marks unprinted register high words unknown. Its EFLAGS
comparison is 16-bit and uses the archive's defined flag mask; undefined flag
bits are not treated as mismatches. The `.mem` file retains every ordered
transaction for grouped REP instructions under their single retirement row.

## Verified DOS/16M checkpoints

The full archive contains the reference instruction at index 1422902.
The regular disk fixture stops immediately before it. Use the full archive
to see what the instruction should do. To include instruction bytes,
generate the matching four-row window once with the external media.

```sh
python3 tb/oracle.py "$P5_BIOS" "$P5_VGA_ROM" "$P5_DISK" \
  --explore --budget 1422905 --window-start 1422901 --window-count 4 \
  --output-dir work/p5-window
python3 tb/diagnose_replay.py \
  --trace-dir work/reference/doom-1501890 \
  --retirement-index 1422902 --before 1 --after 2 \
  --window-jsonl work/p5-window/disk.window.jsonl \
  --output work/p5-1422902.md
```

For automatic selection, replace `--retirement-index 1422902` with
`--log work/p5-disk-verilator.log` from a replay against the long archive.
At commit a233184 the first unsupported instruction was `01 76 06`
(ADD [BP+6],SI) at 0018:3AD8. The reference reads 0080h at 1741Ch
and writes 00B0h there. The instrumented bench reports `retire=0` and
`unsupported=1` even though both PCs and the opcode match. Older logs
without those signals display unknown values.

The earlier index 1397641 also matched the archive. OR AL,01h at
0018:143B changed AX from 0010h to 0011h. Two rows later RET read
1BEDh from 17406h.

## Synthetic report excerpt

The tests exercise a repeated PC, a grouped two-transaction REP row, a masked
AF flag, and the RET stack read. The report excerpt for the synthetic
retirement `1` fixture is:

```text
- Failure selection: retirement `1` (retirement step parsed from log)
| Physical PC | `0x00000100` | `0x00000100` |
- Expected register changes: EAX `0x00010010` -> `0x00010011`.
- Defined flag changes: CF 1->0.
  - 0: READ 2 byte(s) at `0x00015000` value `0x1234`
  - 1: WRITE 1 byte(s) at `0x00015002` value `0x34`
### Retirement 3
- Expected physical PC/opcode: `0x00000100` / `c3`
  - 0: READ 2 byte(s) at `0x00017406` value `0x1bed`
```
