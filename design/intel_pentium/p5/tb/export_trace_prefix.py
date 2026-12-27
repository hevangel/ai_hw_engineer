"""Export an exact retirement prefix from a streamed legacy reference trace.

The input and output ``.trace``/``.mem`` files retain the format read by
``tb_scalar.sv``. Parsing and copying are line streamed, so peak Python memory
use does not grow with the source trace length.
"""
import argparse
import json
from pathlib import Path
import shutil
import tempfile


class TraceFormatError(ValueError):
    """The source trace and memory log are truncated or inconsistent."""


def _line_tokens(stream, path, line_number, columns, *, base=16):
    line = stream.readline()
    if not line:
        raise TraceFormatError(f"{path}: missing line {line_number}")
    if not line.endswith("\n"):
        raise TraceFormatError(f"{path}: unterminated line {line_number}")
    fields = line.split()
    if len(fields) != columns:
        raise TraceFormatError(
            f"{path}: line {line_number} has {len(fields)} fields, expected {columns}")
    try:
        values = [int(field, base) for field in fields]
    except ValueError as exc:
        raise TraceFormatError(f"{path}: invalid number on line {line_number}") from exc
    if any(value < 0 for value in values):
        raise TraceFormatError(f"{path}: negative value on line {line_number}")
    return line, values


def _next_memory(stream, path, line_number, row_count):
    line = stream.readline()
    if not line:
        return None, None
    if not line.endswith("\n"):
        raise TraceFormatError(f"{path}: unterminated line {line_number}")
    fields = line.split()
    if len(fields) != 5:
        raise TraceFormatError(
            f"{path}: line {line_number} has {len(fields)} fields, expected 5")
    try:
        values = [int(field, 16) for field in fields]
    except ValueError as exc:
        raise TraceFormatError(f"{path}: invalid number on line {line_number}") from exc
    owner, write, address, size, value = values
    if not 0 <= owner < row_count:
        raise TraceFormatError(
            f"{path}: memory owner {owner} on line {line_number} is outside trace")
    if write not in (0, 1) or size not in (1, 2, 4):
        raise TraceFormatError(
            f"{path}: invalid memory direction or size on line {line_number}")
    if address < 0 or address > 0xffffffff or value < 0 or value >= 1 << (size * 8):
        raise TraceFormatError(f"{path}: memory value out of range on line {line_number}")
    return line, values


def export_prefix(source_dir, output_dir, retirements, name="disk"):
    """Export rows [0, retirements), with row N (or source stop) as header."""
    source_dir = Path(source_dir).resolve()
    output_dir = Path(output_dir).resolve()
    if source_dir == output_dir:
        raise ValueError("source and output directories must be different")
    if retirements < 0:
        raise ValueError("retirements must be zero or greater")
    if not name or Path(name).name != name:
        raise ValueError("name must be a plain fixture name")

    trace_path = source_dir / f"{name}.trace"
    memory_path = source_dir / f"{name}.mem"
    rom_paths = [source_dir / f"{name}.hex"]
    if (source_dir / "vga.hex").exists():
        rom_paths.append(source_dir / "vga.hex")
    for path in (trace_path, memory_path, *rom_paths):
        if not path.is_file():
            raise TraceFormatError(f"missing required source file: {path}")

    output_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".trace-prefix-", dir=output_dir) as temp:
        temp_dir = Path(temp)
        body_path = temp_dir / f"{name}.trace.rows"
        prefix_mem_path = temp_dir / f"{name}.mem"
        with trace_path.open("r") as trace, memory_path.open("r") as memory, \
                body_path.open("w") as body, prefix_mem_path.open("w") as prefix_mem:
            header_line = trace.readline()
            if not header_line or not header_line.endswith("\n"):
                raise TraceFormatError(f"{trace_path}: missing or truncated header")
            first_fields = header_line.split()
            if len(first_fields) != 3:
                raise TraceFormatError(f"{trace_path}: header must have three fields")
            try:
                row_count = int(first_fields[0], 10)
                terminal_pc = int(first_fields[1], 16)
                terminal_opcode = int(first_fields[2], 16)
            except (ValueError, IndexError) as exc:
                raise TraceFormatError(f"{trace_path}: invalid header") from exc
            if (row_count < 0 or not 0 <= terminal_pc <= 0xffffffff or
                    not 0 <= terminal_opcode <= 0xff):
                raise TraceFormatError(f"{trace_path}: invalid header value")
            if retirements > row_count:
                raise ValueError(
                    f"requested {retirements} retirements, source contains {row_count}")

            memory_line_number = 1
            next_memory_line, next_memory_values = _next_memory(
                memory, memory_path, memory_line_number, row_count)
            memory_transactions = 0
            previous_cumulative = 0
            last_after = None
            stop_pc = terminal_pc
            stop_opcode = terminal_opcode
            for index in range(row_count):
                line, row = _line_tokens(trace, trace_path, index + 2, 17)
                if row[1] > 0xff:
                    raise TraceFormatError(
                        f"{trace_path}: opcode at row {index} exceeds one byte")
                if row[0] > 0xffffffff or row[2] > 0xffffffff:
                    raise TraceFormatError(f"{trace_path}: PC outside 32 bits at row {index}")
                if last_after is not None and row[0] != last_after:
                    raise TraceFormatError(
                        f"{trace_path}: PC mismatch at row {index}, "
                        f"expected {last_after:x}, got {row[0]:x}")
                # HLT records its fall-through PC before the oracle injects
                # an interrupt. The next PC then comes from the IVT.
                last_after = None if row[1] == 0xf4 else row[2]
                if index == retirements:
                    stop_pc, stop_opcode = row[0], row[1]
                if index < retirements:
                    body.write(line)
                if index == retirements:
                    prefix_transactions = memory_transactions

                while next_memory_values is not None and next_memory_values[0] == index:
                    if index < retirements:
                        prefix_mem.write(next_memory_line)
                    memory_transactions += 1
                    memory_line_number += 1
                    next_memory_line, next_memory_values = _next_memory(
                        memory, memory_path, memory_line_number, row_count)
                if (next_memory_values is not None and
                        next_memory_values[0] < index):
                    raise TraceFormatError(
                        f"{memory_path}: owner order decreases before row {index}")
                cumulative = row[13]
                if cumulative < previous_cumulative or cumulative != memory_transactions:
                    raise TraceFormatError(
                        f"{trace_path}: cumulative memory count at row {index} is "
                        f"{cumulative}, but .mem contains {memory_transactions}")
                previous_cumulative = cumulative

            if trace.readline():
                raise TraceFormatError(f"{trace_path}: contains rows beyond header count")
            if next_memory_values is not None:
                raise TraceFormatError(f"{memory_path}: contains transactions beyond trace rows")
            if last_after is not None and terminal_pc != last_after:
                raise TraceFormatError(
                    f"{trace_path}: terminal PC {terminal_pc:x} does not match "
                    f"last row after-PC {last_after:x}")
            if retirements == row_count:
                prefix_transactions = memory_transactions

        trace_tmp = temp_dir / f"{name}.trace"
        with trace_tmp.open("w") as output_trace:
            output_trace.write(f"{retirements} {stop_pc:x} {stop_opcode:x}\n")
            with body_path.open("r") as body:
                shutil.copyfileobj(body, output_trace, length=1024 * 1024)
        manifest = {
            "fixture": name,
            "source_retirements": row_count,
            "retirements": retirements,
            "memory_transactions": prefix_transactions,
            "stop_pc": f"0x{stop_pc:08x}",
            "stop_opcode": f"0x{stop_opcode:02x}",
            "used_source_terminal_checkpoint": retirements == row_count,
        }
        manifest_path = temp_dir / f"{name}.prefix.json"
        manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
        for source in rom_paths:
            shutil.copyfile(source, temp_dir / source.name)
        for filename in (f"{name}.trace", f"{name}.mem", f"{name}.prefix.json",
                         *(path.name for path in rom_paths)):
            (temp_dir / filename).replace(output_dir / filename)
    return manifest


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-dir", type=Path, required=True,
                        help="directory containing the full archive")
    parser.add_argument("--output-dir", type=Path, required=True,
                        help="separate directory for the exported fixture")
    parser.add_argument("--retirements", type=int, required=True,
                        help="number of successful instruction rows to export")
    parser.add_argument("--name", default="disk", help="fixture basename (default: disk)")
    args = parser.parse_args(argv)
    try:
        result = export_prefix(args.source_dir, args.output_dir,
                               args.retirements, args.name)
    except (TraceFormatError, ValueError) as exc:
        parser.error(str(exc))
    print(json.dumps(result, sort_keys=True))
    return result


if __name__ == "__main__":
    main()
