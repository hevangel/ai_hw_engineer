"""Derive ATA request and PIO totals from a streamed P5 reference archive.

The legacy archive records one retirement per ``.trace`` row and ordered data
transactions in ``.mem``.  REP INSW port reads are intentionally absent from
the row event fields; their destination writes remain in ``.mem``.  Such rows
are reported as transfer candidates because the legacy trace stores only the
REP prefix byte, not the following INSW opcode byte.
"""
import argparse
import json
from pathlib import Path


GEOMETRY = {"cylinders": 615, "heads": 4, "sectors_per_track": 17}
TOTAL_SECTORS = 41820


class ArchiveFormatError(ValueError):
    """The reference archive is truncated, malformed, or internally inconsistent."""


def _parse_int(token, base, path, line_number, label):
    try:
        value = int(token, base)
    except ValueError as exc:
        raise ArchiveFormatError(
            f"{path}: invalid {label} on line {line_number}") from exc
    if value < 0:
        raise ArchiveFormatError(
            f"{path}: negative {label} on line {line_number}")
    return value


def _read_trace_header(stream, path):
    line = stream.readline()
    if not line or not line.endswith("\n"):
        raise ArchiveFormatError(f"{path}: missing or truncated header")
    fields = line.split()
    if len(fields) != 3:
        raise ArchiveFormatError(f"{path}: header must have three fields")
    count = _parse_int(fields[0], 10, path, 1, "row count")
    terminal_pc = _parse_int(fields[1], 16, path, 1, "terminal PC")
    terminal_opcode = _parse_int(fields[2], 16, path, 1, "terminal opcode")
    if terminal_pc > 0xffffffff or terminal_opcode > 0xff:
        raise ArchiveFormatError(f"{path}: terminal header value is out of range")
    return count, terminal_pc, terminal_opcode


def _read_trace_row(stream, path, index):
    line_number = index + 2
    line = stream.readline()
    if not line:
        raise ArchiveFormatError(f"{path}: missing row {index}")
    if not line.endswith("\n"):
        raise ArchiveFormatError(f"{path}: unterminated row {index}")
    fields = line.split()
    if len(fields) != 17:
        raise ArchiveFormatError(
            f"{path}: row {index} has {len(fields)} fields, expected 17")
    row = [_parse_int(field, 16, path, line_number, "trace field")
           for field in fields]
    if row[0] > 0xffffffff or row[1] > 0xff or row[2] > 0xffffffff:
        raise ArchiveFormatError(f"{path}: PC or opcode out of range at row {index}")
    if row[3] > 0xffff or row[4] > 0xffff:
        raise ArchiveFormatError(f"{path}: CS:IP out of range at row {index}")
    if row[7] not in (0, 1, 2):
        raise ArchiveFormatError(f"{path}: invalid I/O event at row {index}")
    if row[7] == 0:
        if row[8] != 0 or row[9] != 0 or row[16] != 0:
            raise ArchiveFormatError(f"{path}: empty I/O event has data at row {index}")
    else:
        if row[8] > 0xffff or row[16] not in (1, 2, 4):
            raise ArchiveFormatError(f"{path}: invalid I/O port or width at row {index}")
        if row[9] >= 1 << (8 * row[16]):
            raise ArchiveFormatError(f"{path}: I/O value out of range at row {index}")
    return row


def _read_memory_row(stream, path, line_number, row_count):
    line = stream.readline()
    if not line:
        return None
    if not line.endswith("\n"):
        raise ArchiveFormatError(f"{path}: unterminated line {line_number}")
    fields = line.split()
    if len(fields) != 5:
        raise ArchiveFormatError(
            f"{path}: line {line_number} has {len(fields)} fields, expected 5")
    values = [_parse_int(field, 16, path, line_number, "memory field")
              for field in fields]
    owner, write, address, size, value = values
    if not 0 <= owner < row_count:
        raise ArchiveFormatError(
            f"{path}: memory owner {owner} on line {line_number} is outside trace")
    if write not in (0, 1) or size not in (1, 2, 4):
        raise ArchiveFormatError(
            f"{path}: invalid memory direction or size on line {line_number}")
    if address > 0xffffffff or value >= 1 << (size * 8):
        raise ArchiveFormatError(f"{path}: memory value out of range on line {line_number}")
    return owner, write, address, size, value


class _MemoryRows:
    """One-row lookahead over the ordered .mem stream."""

    def __init__(self, stream, path, row_count):
        self.stream = stream
        self.path = path
        self.row_count = row_count
        self.line_number = 1
        self.total = 0
        self.previous_owner = -1
        self.next_row = self._read()

    def _read(self):
        row = _read_memory_row(self.stream, self.path,
                               self.line_number, self.row_count)
        if row is not None:
            owner = row[0]
            if owner < self.previous_owner:
                raise ArchiveFormatError(
                    f"{self.path}: memory owner order decreases on line {self.line_number}")
            self.previous_owner = owner
            self.line_number += 1
        return row

    def take_owner(self, owner):
        """Consume this owner's transfers into a bounded summary."""
        count = 0
        all_word_writes = True
        first_address = None
        previous_address = None
        single_value = None
        step = None
        while self.next_row is not None and self.next_row[0] == owner:
            _, write, address, size, value = self.next_row
            count += 1
            all_word_writes &= write == 1 and size == 2
            if previous_address is not None:
                delta = address - previous_address
                if delta not in (-2, 2) or (step is not None and delta != step):
                    all_word_writes = False
                elif step is None:
                    step = delta
            else:
                first_address = address
                single_value = value
            previous_address = address
            self.total += 1
            self.next_row = self._read()
        if self.next_row is not None and self.next_row[0] < owner:
            raise ArchiveFormatError(
                f"{self.path}: memory owner order decreases before row {owner}")
        return {
            "count": count,
            "word_write_run": count > 0 and all_word_writes,
            "first_address": first_address,
            "last_address": previous_address,
            "single_value": single_value if count == 1 else None,
        }

    def finish(self):
        if self.next_row is not None:
            raise ArchiveFormatError(
                f"{self.path}: memory transaction owner {self.next_row[0]} is beyond trace rows")


def _new_command(index, retirement_index, command, registers):
    # BIOS selects E0h for IDENTIFY. Bit 6 selects addressing only for reads.
    if registers[6] & 0x10 or (command == 0x20 and registers[6] & 0x40):
        raise ArchiveFormatError(
            f"unsupported ATA drive selection at retirement {retirement_index}")
    if command == 0xec:
        return {
            "command_index": index,
            "retirement_index": retirement_index,
            "command": "0xec",
            "kind": "identify",
            "chs": None,
            "start_lba": None,
            "sector_count": 1,
            "requested_blocks": 1,
            "expected_pio_words": 256,
            "observed_pio_words": 0,
            "observation": "none",
            "status": "incomplete_at_cutoff",
            "remaining_pio_words": 256,
            "task_file": list(registers),
            "transfer_evidence": {
                "exact_port_memory_words": 0,
                "rep_word_write_candidate_words": 0,
                "run_count": 0,
                "first_retirement_index": None,
                "last_retirement_index": None,
                "first_memory_address": None,
                "last_memory_address": None,
            },
        }
    if command != 0x20:
        raise ArchiveFormatError(
            f"unsupported ATA command {command:#04x} at retirement {retirement_index}")
    count, sector, cyl_low, cyl_high, device = registers[2:7]
    cylinder = (cyl_high << 8) | cyl_low
    head = device & 0x0f
    if count == 0:
        raise ArchiveFormatError(
            f"zero-sector CHS request is invalid in the P5 model at retirement {retirement_index}")
    if (cylinder >= GEOMETRY["cylinders"] or head >= GEOMETRY["heads"] or
            not 1 <= sector <= GEOMETRY["sectors_per_track"]):
        raise ArchiveFormatError(
            f"invalid CHS {cylinder}/{head}/{sector} at retirement {retirement_index}")
    start_lba = ((cylinder * GEOMETRY["heads"] + head) *
                 GEOMETRY["sectors_per_track"] + sector - 1)
    if start_lba + count > TOTAL_SECTORS:
        raise ArchiveFormatError(
            f"CHS request exceeds the {TOTAL_SECTORS}-sector P5 disk at retirement {retirement_index}")
    expected = count * 256
    return {
        "command_index": index,
        "retirement_index": retirement_index,
        "command": "0x20",
        "kind": "chs_read",
        "chs": {"cylinder": cylinder, "head": head, "sector": sector},
        "start_lba": start_lba,
        "sector_count": count,
        "crosses_track": (sector - 1 + count) > GEOMETRY["sectors_per_track"],
        "requested_blocks": count,
        "expected_pio_words": expected,
        "observed_pio_words": 0,
        "observation": "none",
        "status": "incomplete_at_cutoff",
        "remaining_pio_words": expected,
        "task_file": list(registers),
        "transfer_evidence": {
            "exact_port_memory_words": 0,
            "rep_word_write_candidate_words": 0,
            "run_count": 0,
            "first_retirement_index": None,
            "last_retirement_index": None,
            "first_memory_address": None,
            "last_memory_address": None,
        },
    }


def _refresh_command(command):
    command["remaining_pio_words"] = (
        command["expected_pio_words"] - command["observed_pio_words"])
    if command["remaining_pio_words"] == 0:
        command["status"] = "complete"
    elif command["status"] != "aborted_by_reset":
        command["status"] = "incomplete_at_cutoff"


def _record_transfer(command, retirement_index, words, *, exact, addresses):
    new_total = command["observed_pio_words"] + words
    if new_total > command["expected_pio_words"]:
        raise ArchiveFormatError(
            f"PIO evidence at retirement {retirement_index} exceeds ATA command "
            f"{command['command_index']} expectation")
    command["observed_pio_words"] = new_total
    evidence = command["transfer_evidence"]
    evidence["run_count"] += 1
    evidence["first_retirement_index"] = (
        retirement_index if evidence["first_retirement_index"] is None else
        evidence["first_retirement_index"])
    evidence["last_retirement_index"] = retirement_index
    if addresses is not None:
        evidence["first_memory_address"] = (
            addresses[0] if evidence["first_memory_address"] is None else
            evidence["first_memory_address"])
        evidence["last_memory_address"] = addresses[1]
    if exact:
        evidence["exact_port_memory_words"] += words
        if command["observation"] == "rep_word_write_candidate":
            command["observation"] = "mixed_exact_and_rep_candidate"
        elif command["observation"] == "none":
            command["observation"] = "exact_port_and_memory_match"
    else:
        evidence["rep_word_write_candidate_words"] += words
        if command["observation"] == "exact_port_and_memory_match":
            command["observation"] = "mixed_exact_and_rep_candidate"
        elif command["observation"] == "none":
            command["observation"] = "rep_word_write_candidate"
    _refresh_command(command)


def _analyze_io(row, index, command, registers, commands, resets, busy):
    event, port, value, width = row[7], row[8], row[9], row[16]
    if event != 2:
        if event == 1 and port == 0x1f0:
            if command is None:
                raise ArchiveFormatError(
                    f"ATA data read has no active command at retirement {index}")
            if width != 2:
                raise ArchiveFormatError(
                    f"ATA data read is not word-sized at retirement {index}")
        return command, busy
    if port == 0x3f6:
        if width != 1 or value > 0xff:
            raise ArchiveFormatError(f"invalid ATA control write at retirement {index}")
        asserted = bool(value & 4)
        if asserted:
            if command is not None:
                command["status"] = "aborted_by_reset"
                _refresh_command(command)
                command = None
            registers[2:6] = [1, 1, 0, 0]
        resets.append({"retirement_index": index, "value": value,
                       "state": "asserted" if asserted else "deasserted"})
        return command, asserted
    if not 0x1f1 <= port <= 0x1f7:
        return command, busy
    if width != 1 or value > 0xff:
        raise ArchiveFormatError(
            f"ATA task-file write is not byte-sized at retirement {index}")
    if port != 0x1f7:
        registers[port - 0x1f0] = value
        return command, busy
    if busy:
        raise ArchiveFormatError(f"ATA command issued while reset is asserted at retirement {index}")
    if command is not None:
        raise ArchiveFormatError(
            f"ATA command issued before command {command['command_index']} transferred "
            f"its expected PIO words (retirement {index})")
    if value == 0xec or value == 0x20:
        command = _new_command(len(commands), index, value, registers)
        commands.append(command)
        return command, busy
    raise ArchiveFormatError(
        f"unsupported ATA command {value:#04x} at retirement {index}")


def analyze_archive(archive_dir, retirements, name="disk"):
    """Analyze the zero-based exclusive retirement prefix of an ATA archive."""
    archive_dir = Path(archive_dir)
    if retirements < 0:
        raise ValueError("retirements must be zero or greater")
    if not name or Path(name).name != name:
        raise ValueError("name must be a plain fixture name")
    trace_path = archive_dir / f"{name}.trace"
    memory_path = archive_dir / f"{name}.mem"
    for path in (trace_path, memory_path):
        if not path.is_file():
            raise ArchiveFormatError(f"missing required archive file: {path}")

    with trace_path.open("r") as trace:
        row_count, terminal_pc, terminal_opcode = _read_trace_header(trace, trace_path)
        if retirements > row_count:
            raise ValueError(
                f"requested {retirements} retirements, source contains {row_count}")
        with memory_path.open("r") as memory:
            memory_rows = _MemoryRows(memory, memory_path, row_count)
            registers = [0, 0, 1, 1, 0, 0, 0, 0]
            commands = []
            resets = []
            active = None
            busy = False
            memory_total = 0
            previous_cumulative = 0
            previous_after = None
            cutoff_pc = terminal_pc
            cutoff_opcode = terminal_opcode

            for index in range(row_count):
                row = _read_trace_row(trace, trace_path, index)
                if previous_after is not None and row[0] != previous_after:
                    raise ArchiveFormatError(
                        f"{trace_path}: PC mismatch at row {index}, expected "
                        f"{previous_after:x}, got {row[0]:x}")
                previous_after = None if row[1] == 0xf4 else row[2]
                summary = memory_rows.take_owner(index)
                memory_total = memory_rows.total
                cumulative = row[13]
                if cumulative < previous_cumulative or cumulative != memory_total:
                    raise ArchiveFormatError(
                        f"{trace_path}: cumulative memory count at row {index} is "
                        f"{cumulative}, but .mem contains {memory_total}")
                previous_cumulative = cumulative

                if index == retirements:
                    cutoff_pc, cutoff_opcode = row[0], row[1]
                if index < retirements:
                    if active is not None and active["status"] == "complete":
                        active = None
                    if active is not None and row[1] == 0xf3 and row[7] == 0:
                        if summary["word_write_run"]:
                            _record_transfer(
                                active, index, summary["count"], exact=False,
                                addresses=(summary["first_address"],
                                           summary["last_address"]))
                    if row[7] == 1 and row[8] == 0x1f0:
                        if active is None:
                            raise ArchiveFormatError(
                                f"ATA data read has no active command at retirement {index}")
                        if (summary["count"] != 1 or not summary["word_write_run"] or
                                summary["first_address"] != summary["last_address"]):
                            raise ArchiveFormatError(
                                f"ATA word input lacks one matching memory write at retirement {index}")
                        if row[16] != 2 or row[9] > 0xffff:
                            raise ArchiveFormatError(
                                f"ATA word input has invalid width or value at retirement {index}")
                        if summary["single_value"] != row[9]:
                            raise ArchiveFormatError(
                                f"ATA input value and memory write disagree at retirement {index}")
                        _record_transfer(
                            active, index, 1, exact=True,
                            addresses=(summary["first_address"],
                                       summary["last_address"]))
                    active, busy = _analyze_io(row, index, active, registers,
                                               commands, resets, busy)

            if trace.readline():
                raise ArchiveFormatError(f"{trace_path}: contains rows beyond header count")
            memory_rows.finish()
            if previous_after is not None and terminal_pc != previous_after:
                raise ArchiveFormatError(
                    f"{trace_path}: terminal PC {terminal_pc:x} does not match "
                    f"last row after-PC {previous_after:x}")

            if retirements == row_count:
                cutoff_pc, cutoff_opcode = terminal_pc, terminal_opcode
            if active is not None:
                _refresh_command(active)
            issued = commands
            requested_blocks = sum(command["requested_blocks"] for command in issued)
            expected_words = sum(command["expected_pio_words"] for command in issued)
            observed_words = sum(command["observed_pio_words"] for command in issued)
            exact_words = sum(
                command["transfer_evidence"]["exact_port_memory_words"]
                for command in issued)
            candidate_words = sum(
                command["transfer_evidence"]["rep_word_write_candidate_words"]
                for command in issued)
            chs_reads = [command for command in issued if command["kind"] == "chs_read"]
            incomplete = [command for command in issued
                          if command["status"] != "complete"]
            aborted = [command for command in issued
                       if command["status"] == "aborted_by_reset"]
            result = {
                "archive": str(archive_dir),
                "name": name,
                "archive_retirements": row_count,
                "retirements": retirements,
                "prefix_is_exclusive": True,
                "cutoff_instruction": {
                    "physical_pc": f"0x{cutoff_pc:08x}",
                    "opcode": f"0x{cutoff_opcode:02x}",
                },
                "geometry": dict(GEOMETRY),
                "disk_sectors": TOTAL_SECTORS,
                "ata_command_count": len(issued),
                "identify_commands": sum(c["kind"] == "identify" for c in issued),
                "chs_read_commands": len(chs_reads),
                "requested_chs_sectors": sum(c["sector_count"] for c in chs_reads),
                "requested_blocks_including_identify": requested_blocks,
                "expected_pio_words": expected_words,
                "observed_pio_word_evidence": observed_words,
                "observed_exact_pio_words": exact_words,
                "observed_rep_candidate_pio_words": candidate_words,
                "unobserved_expected_pio_words": expected_words - observed_words,
                "transfer_observation_note": (
                    "A non-REP INSW transfer is exact when the port read and its "
                    "single word memory write are archived together. REP-prefixed "
                    "contiguous word writes during an active ATA command are candidates: "
                    "legacy .trace rows omit the opcode byte following F3, so those "
                    "writes cannot be proven to be INSW from this archive alone."),
                "resets": resets,
                "commands": issued,
                "incomplete_commands_at_cutoff": [c for c in incomplete
                                                   if c["status"] != "aborted_by_reset"],
                "commands_aborted_by_reset": aborted,
            }
            return result


def _text_report(result):
    lines = [
        (f"ATA prefix {result['retirements']}/{result['archive_retirements']} retirements "
         f"(exclusive cutoff {result['cutoff_instruction']['physical_pc']} "
         f"opcode {result['cutoff_instruction']['opcode']})"),
        (f"Commands: {result['ata_command_count']} total; "
         f"{result['identify_commands']} IDENTIFY; {result['chs_read_commands']} CHS reads"),
        (f"Requested: {result['requested_chs_sectors']} CHS sectors, "
         f"{result['requested_blocks_including_identify']} blocks including IDENTIFY; "
         f"{result['expected_pio_words']} expected PIO words"),
        (f"Memory evidence: {result['observed_exact_pio_words']} exact + "
         f"{result['observed_rep_candidate_pio_words']} REP candidate words; "
         f"{result['unobserved_expected_pio_words']} expected words lack evidence"),
    ]
    if result["resets"]:
        lines.append(f"ATA control resets: {len(result['resets'])}")
    for command in result["commands"]:
        if command["kind"] == "identify":
            request = "IDENTIFY"
        else:
            chs = command["chs"]
            request = (f"CHS {chs['cylinder']}/{chs['head']}/{chs['sector']} "
                       f"count {command['sector_count']} LBA {command['start_lba']}")
        lines.append(
            f"  cmd {command['command_index']} @ retirement {command['retirement_index']}: "
            f"{request}; {command['expected_pio_words']} expected / "
            f"{command['observed_pio_words']} evidenced words; {command['status']}")
    if result["incomplete_commands_at_cutoff"]:
        lines.append("Incomplete command(s) at cutoff: " + ", ".join(
            str(command["command_index"])
            for command in result["incomplete_commands_at_cutoff"]))
    if result["commands_aborted_by_reset"]:
        lines.append("Command(s) aborted by reset: " + ", ".join(
            str(command["command_index"])
            for command in result["commands_aborted_by_reset"]))
    lines.append("REP-prefixed word-store evidence is a candidate; see transfer_observation_note.")
    return "\n".join(lines)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, required=True,
                        help="directory containing disk.trace and disk.mem")
    parser.add_argument("--retirements", type=int, required=True,
                        help="zero-based exclusive instruction retirement count")
    parser.add_argument("--name", default="disk",
                        help="archive basename (default: disk)")
    parser.add_argument("--format", choices=("text", "json"), default="text",
                        help="concise report or machine-readable JSON")
    args = parser.parse_args(argv)
    try:
        result = analyze_archive(args.archive, args.retirements, args.name)
    except (ArchiveFormatError, ValueError) as exc:
        parser.error(str(exc))
    if args.format == "json":
        print(json.dumps(result, indent=2, sort_keys=True))
    else:
        print(_text_report(result))
    return result


if __name__ == "__main__":
    main()
