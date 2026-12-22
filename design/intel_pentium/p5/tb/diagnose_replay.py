"""Diagnose the first failing scalar RTL replay against a P5 reference archive.

The legacy trace is read one row at a time. Only the selected context window,
matching PR #462 JSONL records, and a small number of PC candidates are kept in
memory. No Unicorn execution is started by this tool.
"""
import argparse
from dataclasses import dataclass
import json
from pathlib import Path
import re
import sys


MAX_CONTEXT_ROWS = 1001
MAX_CANDIDATE_DISPLAY = 32
MAX_MEMORY_MATCH_DISPLAY = 16
REGISTER_NAMES = ("eax", "ecx", "edx", "ebx", "esp", "ebp", "esi", "edi")
FLAG_NAMES = (("CF", 0), ("PF", 2), ("AF", 4), ("ZF", 6), ("SF", 7),
              ("TF", 8), ("IF", 9), ("DF", 10), ("OF", 11))

ANSI_ESCAPE = re.compile(r"\x1b\[[0-9;]*m")
ERROR_HINT = re.compile(
    r"%error|%fatal|assertion failed|\bfatal\b|\bmismatch\b|\bincorrect\b|"
    r"\bunsupported\b|out of range|extra data|short trace|timeout|incomplete|"
    r"missing terminal|missing trace|bad fetch|request dropped",
    re.IGNORECASE)
STEP_RE = re.compile(r"\bstep\s+(\d+)\b", re.IGNORECASE)
STEP_PC_RE = re.compile(
    r"\bstep\s+(?P<step>\d+)\s+PC\s+(?P<pc>(?:0x)?[0-9a-f]+)\s+"
    r"opcode\s+(?P<opcode>(?:0x)?[0-9a-f]+)\s+next\s+(?P<next>(?:0x)?[0-9a-f]+)",
    re.IGNORECASE)
STATE_RE = re.compile(
    r"CS:IP\s+(?P<cs>(?:0x)?[0-9a-f]+):(?P<ip>(?:0x)?[0-9a-f]+)\s+"
    r"GPR\s+(?P<gpr>(?:0x)?[0-9a-f]+)\s+FLAGS\s+(?P<flags>(?:0x)?[0-9a-f]+)",
    re.IGNORECASE)
MEMORY_RE = re.compile(
    r"\bstep\s+(?P<step>\d+)\s+write=(?P<write>[01])\s+"
    r"dword=(?P<dword>[01])\s+word=(?P<word>[01])\s+data\s+"
    r"(?P<data>(?:0x)?[0-9a-f]+)\s+expected\s+"
    r"(?P<expected_value>(?:0x)?[0-9a-f]+)\s+at\s+"
    r"(?P<address>(?:0x)?[0-9a-f]+)\s+expected\s+"
    r"(?P<expected_address>(?:0x)?[0-9a-f]+)", re.IGNORECASE)
PC_LABEL_RE = re.compile(r"\bPC\s*(?:=|:)?\s*(0x[0-9a-f]+|[0-9a-f]{1,8})\b", re.IGNORECASE)
IO_MISMATCH_RE = re.compile(r"\bI/O mismatch\s+(0x[0-9a-f]+|[0-9a-f]{1,8})\b", re.IGNORECASE)
BAD_FETCH_RE = re.compile(r"\bbad fetch at\s+(?:0x[0-9a-f]+|[0-9a-f]{1,8})\s+PC\s+(0x[0-9a-f]+|[0-9a-f]{1,8})", re.IGNORECASE)
STOP_PC_RE = re.compile(r"\b(?:incorrect stop|terminal HLT\s+\S+)\s+at\s+(0x[0-9a-f]+|[0-9a-f]{1,8})", re.IGNORECASE)
MEMORY_ONLY_RE = re.compile(r"\b(?:RAM access out of range|extra data request) at\s+(0x[0-9a-f]+|[0-9a-f]{1,8})", re.IGNORECASE)


class DiagnosticError(ValueError):
    """The log, archive, or selected context is not usable."""


class AmbiguousRetirement(DiagnosticError):
    """A PC-only log matches more than one retirement index."""


@dataclass(frozen=True)
class TraceHeader:
    count: int
    stop_pc: int
    stop_opcode: int


@dataclass(frozen=True)
class TraceRow:
    index: int
    pc: int
    opcode: int
    next_pc: int
    cs: int
    ip: int
    low_registers: int
    eflags: int
    event_type: int
    io_port: int
    io_value: int
    ds: int
    es: int
    ss: int
    transaction_count: int
    high_registers: int
    flag_mask: int
    io_size: int

    @property
    def registers(self):
        result = {}
        for slot, name in enumerate(REGISTER_NAMES):
            low = (self.low_registers >> (slot * 16)) & 0xffff
            high = (self.high_registers >> (slot * 16)) & 0xffff
            result[name] = (high << 16) | low
        return result

    @property
    def post_state(self):
        return {
            **self.registers,
            "eip": self.ip,
            "eflags": self.eflags,
            "cs": self.cs,
            "ds": self.ds,
            "es": self.es,
            "ss": self.ss,
        }


@dataclass(frozen=True)
class MemoryTransaction:
    owner: int
    write: int
    address: int
    size: int
    value: int


@dataclass
class FailureObservation:
    line_number: int | None = None
    line: str | None = None
    step_index: int | None = None
    pc: int | None = None
    opcode: int | None = None
    next_pc: int | None = None
    retire: int | None = None
    unsupported: int | None = None
    cs: int | None = None
    ip: int | None = None
    gpr: int | None = None
    eflags: int | None = None
    memory_write: int | None = None
    memory_size: int | None = None
    memory_data: int | None = None
    memory_expected_data: int | None = None
    memory_address: int | None = None
    memory_expected_address: int | None = None


@dataclass
class WindowRecord:
    index: int
    physical_pc: int
    instruction_bytes: bytes
    registers_before: dict
    registers_after: dict
    data_accesses: tuple


def _number(text, *, default_base=16):
    if isinstance(text, bool):
        raise ValueError("boolean is not a numeric trace value")
    if isinstance(text, int):
        return text
    value = str(text).strip()
    if value.lower().startswith("0x"):
        return int(value, 16)
    return int(value, default_base)


def _parse_header(trace_path):
    with Path(trace_path).open("r", encoding="ascii") as trace:
        line = trace.readline()
    if not line or not line.endswith("\n"):
        raise DiagnosticError(f"{trace_path}: missing or truncated trace header")
    fields = line.split()
    if len(fields) != 3:
        raise DiagnosticError(f"{trace_path}: trace header must have three fields")
    try:
        header = TraceHeader(int(fields[0], 10), int(fields[1], 16), int(fields[2], 16))
    except ValueError as exc:
        raise DiagnosticError(f"{trace_path}: invalid trace header") from exc
    if header.count < 0 or not 0 <= header.stop_pc <= 0xffffffff or not 0 <= header.stop_opcode <= 0xff:
        raise DiagnosticError(f"{trace_path}: trace header value out of range")
    return header


def _parse_trace_row(line, trace_path, index):
    if not line:
        raise DiagnosticError(f"{trace_path}: missing retirement row {index}")
    if not line.endswith("\n"):
        raise DiagnosticError(f"{trace_path}: truncated retirement row {index}")
    fields = line.split()
    if len(fields) != 17:
        raise DiagnosticError(
            f"{trace_path}: row {index} has {len(fields)} fields, expected 17")
    try:
        values = [int(field, 16) for field in fields]
    except ValueError as exc:
        raise DiagnosticError(f"{trace_path}: invalid hex in row {index}") from exc
    if any(value < 0 for value in values):
        raise DiagnosticError(f"{trace_path}: negative value in row {index}")
    if values[0] > 0xffffffff or values[1] > 0xff or values[2] > 0xffffffff:
        raise DiagnosticError(f"{trace_path}: invalid PC or opcode in row {index}")
    if any(values[pos] > 0xffff for pos in (3, 4, 10, 11, 12, 15)):
        raise DiagnosticError(f"{trace_path}: 16-bit field out of range in row {index}")
    if values[6] > 0xffffffff:
        raise DiagnosticError(f"{trace_path}: EFLAGS out of range in row {index}")
    if values[5] >= 1 << 128 or values[14] >= 1 << 128:
        raise DiagnosticError(f"{trace_path}: packed register field out of range in row {index}")
    if values[7] not in (0, 1, 2) or values[8] > 0xffff or values[9] > 0xffffffff:
        raise DiagnosticError(f"{trace_path}: invalid event fields in row {index}")
    if values[16] not in (0, 1, 2, 4):
        raise DiagnosticError(f"{trace_path}: invalid I/O fields in row {index}")
    return TraceRow(index, *values)


def _validate_continuity(previous, row, trace_path):
    # The archive records HLT's fall-through state before the oracle injects
    # an interrupt, so its next row can start at the interrupt handler.
    if previous is not None and previous.opcode != 0xf4 and previous.next_pc != row.pc:
        raise DiagnosticError(
            f"{trace_path}: PC discontinuity at row {row.index}: "
            f"previous next PC {previous.next_pc:08x}, row PC {row.pc:08x}")


def _validate_terminal(last_row, header, trace_path):
    if last_row is not None and last_row.opcode != 0xf4 and last_row.next_pc != header.stop_pc:
        raise DiagnosticError(
            f"{trace_path}: terminal PC {header.stop_pc:08x} does not match "
            f"last row next PC {last_row.next_pc:08x}")


def _walk_trace(trace_path, header, *, stop_after=None):
    """Yield rows from zero, validating continuity with constant memory."""
    with Path(trace_path).open("r", encoding="ascii") as trace:
        trace.readline()
        previous = None
        limit = header.count if stop_after is None else min(header.count, stop_after)
        for index in range(limit):
            row = _parse_trace_row(trace.readline(), trace_path, index)
            _validate_continuity(previous, row, trace_path)
            previous = row
            yield row
        if limit == header.count:
            if trace.readline():
                raise DiagnosticError(f"{trace_path}: contains rows beyond header count")
            _validate_terminal(previous, header, trace_path)


def _same_pc(index, trace_pc, other_pc):
    if trace_pc == other_pc:
        return True
    # Oracle-window records use Unicorn's FFFF0h reset alias; the bench trace
    # uses the Pentium bus address FFFFFFF0h for the same first instruction.
    return index == 0 and {trace_pc, other_pc} == {0xfffffff0, 0x000ffff0}


def _find_pc_candidates(trace_path, header, pc):
    count = 0
    shown = []
    for row in _walk_trace(trace_path, header):
        if _same_pc(row.index, row.pc, pc):
            count += 1
            if len(shown) < MAX_CANDIDATE_DISPLAY:
                shown.append(row.index)
    if _same_pc(header.count, header.stop_pc, pc):
        count += 1
        if len(shown) < MAX_CANDIDATE_DISPLAY:
            shown.append(header.count)
    return count, shown


def _parse_failure_line(line, line_number):
    clean = ANSI_ESCAPE.sub("", line).strip()
    observation = FailureObservation(line_number=line_number, line=clean)
    step_pc = STEP_PC_RE.search(clean)
    if step_pc:
        observation.step_index = int(step_pc.group("step"), 10)
        observation.pc = _number(step_pc.group("pc"))
        observation.opcode = _number(step_pc.group("opcode"))
        observation.next_pc = _number(step_pc.group("next"))
        status = re.search(r"\bretire=([01])\s+unsupported=([01])\b", clean)
        if status:
            observation.retire, observation.unsupported = map(int, status.groups())
    else:
        step = STEP_RE.search(clean)
        if step:
            observation.step_index = int(step.group(1), 10)
        timeout = re.search(r"\btimeout\s+\S+\s+(\d+)\b", clean, re.IGNORECASE)
        if observation.step_index is None and timeout:
            observation.step_index = int(timeout.group(1), 10)

    state = STATE_RE.search(clean)
    if state:
        observation.cs = _number(state.group("cs"))
        observation.ip = _number(state.group("ip"))
        observation.gpr = _number(state.group("gpr"))
        observation.eflags = _number(state.group("flags"))

    memory = MEMORY_RE.search(clean)
    if memory:
        observation.step_index = int(memory.group("step"), 10)
        observation.memory_write = int(memory.group("write"), 10)
        observation.memory_size = 4 if int(memory.group("dword")) else (
            2 if int(memory.group("word")) else 1)
        observation.memory_data = _number(memory.group("data"))
        observation.memory_expected_data = _number(memory.group("expected_value"))
        observation.memory_address = _number(memory.group("address"))
        observation.memory_expected_address = _number(memory.group("expected_address"))

    if observation.pc is None:
        pc_match = BAD_FETCH_RE.search(clean)
        if pc_match:
            # The first field is the bus fetch address; the second is the
            # testbench's instruction PC and is the one present in the archive.
            observation.pc = _number(pc_match.group(1))
        else:
            pc_match = PC_LABEL_RE.search(clean)
            if pc_match:
                observation.pc = _number(pc_match.group(1))
            else:
                pc_match = IO_MISMATCH_RE.search(clean)
                if pc_match:
                    observation.pc = _number(pc_match.group(1))
                else:
                    pc_match = STOP_PC_RE.search(clean)
                    if pc_match:
                        observation.pc = _number(pc_match.group(1))
    # Older scalar benches printed the instruction PC after "extra data request".
    # Newer logs explicitly label the PC after the bus address.
    if observation.pc is None:
        legacy = re.search(r"extra data request at\s+(?:0x)?([0-9a-f]{1,8})\b", clean, re.I)
        if legacy:
            observation.pc = int(legacy.group(1), 16)
    if observation.pc is None and not MEMORY_ONLY_RE.search(clean):
        pc_match = re.search(r"\bPC\s*[:=]?\s*(?:0x)?([0-9a-f]{1,8})\b", clean, re.IGNORECASE)
        if pc_match:
            observation.pc = int(pc_match.group(1), 16)
    return observation


def _has_diagnostic_fields(line):
    return bool(STEP_RE.search(line) or STATE_RE.search(line) or MEMORY_RE.search(line) or
                PC_LABEL_RE.search(line) or IO_MISMATCH_RE.search(line) or
                BAD_FETCH_RE.search(line) or STOP_PC_RE.search(line))


def parse_failure_log(log_path):
    """Return the first Verilator failure line that identifies a step or PC."""
    first_error = None
    later_diagnostic_budget = 0
    with Path(log_path).open("r", encoding="utf-8", errors="replace") as log:
        for line_number, line in enumerate(log, 1):
            clean = ANSI_ESCAPE.sub("", line)
            if ERROR_HINT.search(clean):
                if first_error is None:
                    first_error = (line_number, line)
                    later_diagnostic_budget = 4
                if _has_diagnostic_fields(clean):
                    return _parse_failure_line(line, line_number)
            elif first_error is not None and later_diagnostic_budget:
                if _has_diagnostic_fields(clean):
                    return _parse_failure_line(line, line_number)
                later_diagnostic_budget -= 1
    if first_error is not None:
        return _parse_failure_line(first_error[1], first_error[0])
    raise DiagnosticError(f"{log_path}: no Verilator failure line found")


def _select_index(trace_path, header, observation, requested_index):
    if requested_index is not None:
        index = requested_index
        source = "explicit retirement index"
    elif observation.step_index is not None:
        index = observation.step_index
        source = "retirement step parsed from log"
    elif observation.pc is not None:
        matches, candidates = _find_pc_candidates(trace_path, header, observation.pc)
        if matches == 0:
            raise DiagnosticError(
                f"PC 0x{observation.pc:08x} from the log does not occur in the archive")
        if matches > 1:
            shown = ", ".join(str(value) for value in candidates)
            more = " (candidate list capped)" if matches > len(candidates) else ""
            raise AmbiguousRetirement(
                f"PC 0x{observation.pc:08x} matches {matches} retirement indices: "
                f"{shown}{more}. Supply --retirement-index to select one.")
        index = candidates[0]
        source = "unique PC match from log"
    else:
        raise DiagnosticError(
            "could not identify a retirement index or instruction PC; pass --retirement-index")
    if index < 0 or index > header.count:
        raise DiagnosticError(
            f"retirement index {index} is outside archive rows 0..{header.count} "
            "(the final index is the terminal stop)")
    return index, source


def _read_context(trace_path, header, index, before, after):
    start = max(0, index - before)
    end = min(header.count, index + after + 1)
    rows = {}
    predecessor = None
    previous = None
    with Path(trace_path).open("r", encoding="ascii") as trace:
        trace.readline()
        for row_index in range(end):
            row = _parse_trace_row(trace.readline(), trace_path, row_index)
            _validate_continuity(previous, row, trace_path)
            if row_index == start - 1:
                predecessor = row
            if start <= row_index < end:
                rows[row_index] = row
            previous = row
        if end == header.count:
            if trace.readline():
                raise DiagnosticError(f"{trace_path}: contains rows beyond header count")
            _validate_terminal(previous, header, trace_path)
    if index < header.count and index not in rows:
        raise DiagnosticError(f"{trace_path}: selected retirement row {index} is missing")
    return start, end, predecessor, rows


def _parse_window_registers(value, path, line_number, field):
    if not isinstance(value, dict):
        raise DiagnosticError(f"{path}: line {line_number} has invalid {field}")
    result = {}
    for name, number in value.items():
        try:
            result[name] = _number(number)
        except (TypeError, ValueError) as exc:
            raise DiagnosticError(
                f"{path}: invalid {field}.{name} on line {line_number}") from exc
    return result


def _check_window_state(record, trace_row, path, line_number):
    after = record.registers_after
    expected = trace_row.post_state
    for name in (*REGISTER_NAMES, "eflags", "cs", "ds", "es", "ss"):
        if name in after and after[name] != expected[name]:
            raise DiagnosticError(
                f"{path}: line {line_number} {name} disagrees with trace row {trace_row.index}")
    if "eip" in after and (after["eip"] & 0xffff) != trace_row.ip:
        raise DiagnosticError(
            f"{path}: line {line_number} EIP disagrees with trace row {trace_row.index}")


def _read_window_jsonl(window_path, start, end, header, rows):
    if window_path is None:
        return {}
    records = {}
    path = Path(window_path)
    with path.open("r", encoding="utf-8") as stream:
        for line_number, line in enumerate(stream, 1):
            if not line.endswith("\n"):
                raise DiagnosticError(f"{path}: unterminated JSONL line {line_number}")
            try:
                value = json.loads(line)
            except json.JSONDecodeError as exc:
                raise DiagnosticError(f"{path}: malformed JSON on line {line_number}") from exc
            if (not isinstance(value, dict) or
                    isinstance(value.get("retirement_index"), bool) or
                    not isinstance(value.get("retirement_index"), int)):
                raise DiagnosticError(f"{path}: invalid window row on line {line_number}")
            try:
                index = value["retirement_index"]
                physical_pc = _number(value["physical_pc"])
                instruction_bytes = bytes.fromhex(value["instruction_bytes"])
            except (KeyError, TypeError, ValueError) as exc:
                raise DiagnosticError(f"{path}: incomplete window row on line {line_number}") from exc
            if index < 0 or index > header.count or not instruction_bytes:
                raise DiagnosticError(f"{path}: invalid index or opcode bytes on line {line_number}")
            if index in records:
                raise DiagnosticError(f"{path}: duplicate retirement index {index}")
            before_regs = _parse_window_registers(
                value.get("registers_before"), path, line_number, "registers_before")
            after_regs = _parse_window_registers(
                value.get("registers_after"), path, line_number, "registers_after")
            if not isinstance(value.get("data_accesses"), list):
                raise DiagnosticError(f"{path}: invalid data_accesses on line {line_number}")
            if len(instruction_bytes) > 15:
                raise DiagnosticError(f"{path}: instruction exceeds 15 bytes on line {line_number}")
            if start <= index < end:
                trace_row = rows.get(index)
                if trace_row is None:
                    raise DiagnosticError(
                        f"{path}: row {index} has no matching retirement in the archive")
                if not _same_pc(index, trace_row.pc, physical_pc):
                    raise DiagnosticError(
                        f"{path}: row {index} PC 0x{physical_pc:08x} does not match "
                        f"archive PC 0x{trace_row.pc:08x}")
                if instruction_bytes[0] != trace_row.opcode:
                    raise DiagnosticError(
                        f"{path}: row {index} opcode byte {instruction_bytes[0]:02x} "
                        f"does not match archive opcode {trace_row.opcode:02x}")
                record = WindowRecord(index, physical_pc, instruction_bytes,
                                      before_regs, after_regs,
                                      _parse_window_accesses(value["data_accesses"], path,
                                                             line_number, index))
                _check_window_state(record, trace_row, path, line_number)
                records[index] = record
    return records


def _parse_window_accesses(value, path, line_number, owner):
    accesses = []
    for ordinal, item in enumerate(value):
        if (not isinstance(item, dict) or isinstance(item.get("order"), bool) or
                not isinstance(item.get("order"), int) or
                isinstance(item.get("size"), bool) or
                not isinstance(item.get("size"), int)):
            raise DiagnosticError(f"{path}: invalid data access on line {line_number}")
        try:
            order = item["order"]
            kind = item["kind"]
            address = _number(item["address"])
            size = item["size"]
            data = _number(item["value"])
        except (KeyError, TypeError, ValueError) as exc:
            raise DiagnosticError(f"{path}: invalid data access on line {line_number}") from exc
        if (order != ordinal or kind not in ("read", "write") or
                size not in (1, 2, 4) or address < 0 or address > 0xffffffff or
                data < 0 or data >= 1 << (size * 8)):
            raise DiagnosticError(f"{path}: malformed ordered data access on line {line_number}")
        accesses.append(MemoryTransaction(owner, int(kind == "write"), address, size, data))
    return tuple(accesses)


def _parse_memory_line(line, path, line_number, row_count):
    if not line.endswith("\n"):
        raise DiagnosticError(f"{path}: truncated memory line {line_number}")
    fields = line.split()
    if len(fields) != 5:
        raise DiagnosticError(f"{path}: line {line_number} must have five memory fields")
    try:
        values = [int(field, 16) for field in fields]
    except ValueError as exc:
        raise DiagnosticError(f"{path}: invalid memory hex on line {line_number}") from exc
    owner, write, address, size, value = values
    if not 0 <= owner < row_count or write not in (0, 1) or size not in (1, 2, 4):
        raise DiagnosticError(f"{path}: invalid memory owner, direction, or size on line {line_number}")
    if address > 0xffffffff - (size - 1) or value >= 1 << (size * 8):
        raise DiagnosticError(f"{path}: memory value out of range on line {line_number}")
    return MemoryTransaction(owner, write, address, size, value)


class MemoryCursor:
    """Single-record lookahead over the ordered legacy memory transaction file."""

    def __init__(self, memory_path, row_count):
        self.path = Path(memory_path)
        self.row_count = row_count
        self.stream = self.path.open("r", encoding="ascii")
        self.line_number = 0
        self.last_owner = -1
        self.total = 0
        self.next_record = None
        self._advance()

    def close(self):
        self.stream.close()

    def _advance(self):
        line = self.stream.readline()
        if not line:
            self.next_record = None
            return
        self.line_number += 1
        record = _parse_memory_line(line, self.path, self.line_number, self.row_count)
        if record.owner < self.last_owner:
            raise DiagnosticError(f"{self.path}: transaction owner order decreases on line {self.line_number}")
        self.last_owner = record.owner
        self.next_record = record

    def skip_before(self, start):
        while self.next_record is not None and self.next_record.owner < start:
            self.total += 1
            self._advance()
        return self.total

    def take_owner(self, owner):
        while self.next_record is not None and self.next_record.owner < owner:
            raise DiagnosticError(
                f"{self.path}: owner {self.next_record.owner} was skipped before row {owner}")
        while self.next_record is not None and self.next_record.owner == owner:
            record = self.next_record
            self.total += 1
            self._advance()
            yield record

    def check_exhausted(self):
        if self.next_record is not None:
            raise DiagnosticError(f"{self.path}: transaction owner {self.next_record.owner} is past the selected rows")


def _validate_memory_window(memory_path, header, start, end, predecessor, rows,
                            selected_index, observation, window_records):
    cursor = MemoryCursor(memory_path, header.count)
    matches = []
    match_count = 0
    try:
        prefix_count = cursor.skip_before(start)
        expected_before_start = predecessor.transaction_count if predecessor is not None else 0
        if prefix_count != expected_before_start:
            raise DiagnosticError(
                f"{memory_path}: {prefix_count} transactions precede row {start}, "
                f"trace cumulative count is {expected_before_start}")
        for index in range(start, end):
            row = rows[index]
            ordinal = 0
            # Compare in order without buffering a second copy of REP transfers.
            window_record = window_records.get(index)
            accesses = window_record.data_accesses if window_record is not None else None
            for record in cursor.take_owner(index):
                if accesses is not None and (ordinal >= len(accesses) or record != accesses[ordinal]):
                    raise DiagnosticError(
                        f"{index}: window JSONL memory order or values disagree with archive")
                if (index == selected_index and observation.memory_expected_address is not None and
                        observation.memory_expected_data is not None and
                        record.address == observation.memory_expected_address and
                        record.value == observation.memory_expected_data and
                        record.write == observation.memory_write and
                        record.size == observation.memory_size):
                    match_count += 1
                    if len(matches) < MAX_MEMORY_MATCH_DISPLAY:
                        matches.append((ordinal, record))
                ordinal += 1
            if accesses is not None and ordinal != len(accesses):
                raise DiagnosticError(
                    f"{window_record.index}: window JSONL memory order or values disagree with archive")
            if cursor.total != row.transaction_count:
                raise DiagnosticError(
                    f"{memory_path}: row {index} has {ordinal} transactions but trace count is "
                    f"{row.transaction_count} (cumulative file count {cursor.total})")
        if end == header.count:
            cursor.check_exhausted()
    finally:
        cursor.close()
    return matches, match_count


def _hex(value, width=0):
    if value is None:
        return "unknown"
    return f"0x{value:0{width}x}"


def _csip(state):
    if state is None or "cs" not in state or "eip" not in state:
        return "unknown"
    return f"{state['cs'] & 0xffff:04x}:{state['eip'] & 0xffff:04x}"


def _pre_state(index, rows, predecessor, window_records):
    record = window_records.get(index)
    if record is not None:
        return record.registers_before
    previous = rows.get(index - 1) if index > 0 else None
    if previous is None:
        previous = predecessor
    if previous is None and index == 0:
        return {"cs": 0xf000, "eip": 0xfff0}
    if previous is None or previous.opcode == 0xf4:
        return None
    return previous.post_state


def _format_flag_changes(before, after, mask):
    if before is None or after is None:
        return "unknown (reliable pre-instruction flags are unavailable)"
    changes = []
    for name, bit in FLAG_NAMES:
        if mask & (1 << bit) and ((before ^ after) & (1 << bit)):
            changes.append(f"{name} {((before >> bit) & 1)}->{((after >> bit) & 1)}")
    return ", ".join(changes) if changes else "none among named defined flags"


def _write_row_report(stream, row, rows, predecessor, window_records, cursor, selected_index):
    record = window_records.get(row.index)
    before = _pre_state(row.index, rows, predecessor, window_records)
    after = row.post_state
    label = " — selected failure" if row.index == selected_index else ""
    stream.write(f"\n### Retirement {row.index}{label}\n\n")
    stream.write(f"- Expected physical PC/opcode: `{_hex(row.pc, 8)}` / `{row.opcode:02x}`\n")
    stream.write(f"- Expected next physical PC: `{_hex(row.next_pc, 8)}`\n")
    stream.write(f"- Expected CS:IP: `{_csip(before)}` -> `{row.cs:04x}:{row.ip:04x}`\n")
    if record is None:
        stream.write(f"- Instruction bytes: `{row.opcode:02x}`; remaining bytes unknown (legacy trace stores only the opcode).\n")
    else:
        byte_text = " ".join(f"{byte:02x}" for byte in record.instruction_bytes)
        stream.write(f"- Instruction bytes from matching window: `{byte_text}`\n")

    if before is None or any(name not in before for name in REGISTER_NAMES):
        stream.write("- Expected register changes: unknown (no reliable pre-state is available).\n")
    else:
        changes = [f"{name.upper()} `{_hex(before[name], 8)}` -> `{_hex(after[name], 8)}`"
                   for name in REGISTER_NAMES
                   if name in before and before[name] != after[name]]
        stream.write("- Expected register changes: " + ("; ".join(changes) if changes else "none") + ".\n")
    before_flags = before.get("eflags") if before is not None else None
    stream.write(f"- Defined EFLAGS mask: `{_hex(row.flag_mask, 4)}`\n")
    stream.write(f"- Defined flag changes: {_format_flag_changes(before_flags, row.eflags, row.flag_mask)}.\n")
    stream.write("- Expected ordered memory transactions:\n")
    ordinal = 0
    for transaction in cursor.take_owner(row.index):
        direction = "WRITE" if transaction.write else "READ"
        stream.write(
            f"  - {ordinal}: {direction} {transaction.size} byte(s) at "
            f"`{_hex(transaction.address, 8)}` value `{_hex(transaction.value, transaction.size * 2)}`\n")
        ordinal += 1
    if ordinal == 0:
        stream.write("  - none\n")


def _render_report(stream, trace_path, memory_path, header, index, selection,
                   observation, before, after, predecessor, rows, window_records,
                   memory_matches, memory_match_count):
    center = rows.get(index)
    is_terminal = index == header.count
    stream.write("# P5 RTL replay diagnostic\n\n")
    stream.write(f"- Archive: `{trace_path}` ({header.count} retirement rows)\n")
    stream.write(f"- Failure selection: retirement `{index}` ({selection})\n")
    stream.write(f"- Context window: [{before}, {after})\n")
    if observation.line:
        stream.write(f"- First failure log line ({observation.line_number}): `{observation.line}`\n")
    else:
        stream.write("- First failure log line: unknown (no log supplied)\n")

    expected_pc = center.pc if center is not None else header.stop_pc
    expected_opcode = center.opcode if center is not None else header.stop_opcode
    expected_next = center.next_pc if center is not None else None
    expected_csip = f"{center.cs:04x}:{center.ip:04x}" if center is not None else None
    stream.write("\n## Expected versus observed RTL values\n\n")
    stream.write("| Field | Reference expectation | Observed RTL from log |\n")
    stream.write("|---|---|---|\n")
    stream.write(f"| Retirement | `{index}` | `{observation.step_index if observation.step_index is not None else 'unknown'}` |\n")
    if not is_terminal:
        for label, expected, observed in (("Retire", 1, observation.retire),
                                          ("Unsupported", 0, observation.unsupported)):
            value = "unknown" if observed is None else str(observed)
            stream.write(f"| {label} | `{expected}` | `{value}` |\n")
    stream.write(f"| Physical PC | `{_hex(expected_pc, 8)}` | `{_hex(observation.pc, 8)}` |\n")
    stream.write(f"| Opcode | `{expected_opcode:02x}` | `{_hex(observation.opcode, 2)}` |\n")
    stream.write(f"| Next PC | `{_hex(expected_next, 8)}` | `{_hex(observation.next_pc, 8)}` |\n")
    stream.write(f"| Post CS:IP | `{expected_csip or 'unknown (terminal stop)'}` | "
                 f"`{f'{observation.cs:04x}:{observation.ip:04x}' if observation.cs is not None and observation.ip is not None else 'unknown'}` |\n")
    # tb_scalar.sv reads EFLAGS into a 16-bit expected_flags value and masks
    # the comparison with the 16-bit trace mask. Keep reserved upper bits out
    # of the RTL comparison column even when the archive retains them.
    expected_flags = (center.eflags & 0xffff) if center is not None else None
    stream.write(f"| Post EFLAGS | `{_hex(expected_flags, 4) if center else 'unknown (terminal stop)'}` | `{_hex(observation.eflags, 4)}` |\n")
    if center is not None:
        observed_words = None
        if observation.gpr is not None:
            observed_words = [(observation.gpr >> (slot * 16)) & 0xffff
                              for slot in range(len(REGISTER_NAMES))]
        stream.write("\n| Register | Reference post-state | Observed RTL post-state |\n")
        stream.write("|---|---|---|\n")
        for slot, name in enumerate(REGISTER_NAMES):
            expected = center.registers[name]
            observed = (f"low16={_hex(observed_words[slot], 4)}, high16=unknown"
                        if observed_words is not None else "unknown")
            stream.write(f"| {name.upper()} | `{_hex(expected, 8)}` | `{observed}` |\n")
        if observation.eflags is not None:
            stream.write(f"\nReference defined EFLAGS mask: `{_hex(center.flag_mask, 4)}`. "
                         f"Masked XOR: `{_hex((center.eflags ^ observation.eflags) & center.flag_mask, 4)}`.\n")

    if observation.memory_write is not None:
        direction = "WRITE" if observation.memory_write else "READ"
        stream.write("\nObserved RTL memory request from log:\n\n")
        stream.write(f"- Direction: `{direction}`\n")
        stream.write(f"- Size: `{observation.memory_size}` byte(s)\n")
        stream.write(f"- Address: `{_hex(observation.memory_address, 8)}`\n")
        data_label = ("RTL write data" if observation.memory_write else
                      "RTL data output (not the read payload)")
        stream.write(f"- {data_label}: `{_hex(observation.memory_data, (observation.memory_size or 1) * 2)}`\n")
        stream.write(f"- Reference address/value printed by bench: `"
                     f"{_hex(observation.memory_expected_address, 8)}` / `"
                     f"{_hex(observation.memory_expected_data, (observation.memory_size or 1) * 2)}`\n")
        if memory_matches:
            candidates = ", ".join(
                f"#{ordinal} {'WRITE' if tx.write else 'READ'} {tx.size}B at {_hex(tx.address, 8)}"
                for ordinal, tx in memory_matches)
            suffix = " (display capped)" if memory_match_count > len(memory_matches) else ""
            stream.write(f"- Matching archived transaction(s): {candidates}{suffix}\n")
        else:
            stream.write("- Matching archived transaction: unknown or no address/value match\n")

    stream.write("\n## Reference instruction context\n")
    if is_terminal:
        stream.write(
            f"\n### Terminal stop at retirement {index} (not retired)\n\n"
            f"- Expected stop PC/opcode from archive header: `{_hex(header.stop_pc, 8)}` / `"
            f"{header.stop_opcode:02x}`\n"
            "- CS:IP, next PC, registers and flags: unknown (the archive has no retired row here).\n"
            "- Instruction bytes: unknown unless an executed row exists at this index in another matching source.\n"
            "- Expected memory transactions: none for a non-retired terminal instruction.\n")

    cursor = MemoryCursor(memory_path, header.count)
    try:
        cursor.skip_before(before)
        for row_index in range(before, after):
            row = rows.get(row_index)
            if row is not None:
                _write_row_report(stream, row, rows, predecessor, window_records,
                                  cursor, index)
        if after == header.count:
            cursor.check_exhausted()
    finally:
        cursor.close()
    stream.write("\nObserved values absent from the log are reported as `unknown`; "
                 "reference expectations are never substituted for RTL observations.\n")


def diagnose(trace_dir, *, log_path=None, retirement_index=None, before=3, after=3,
             window_jsonl=None, name="disk", output=None):
    """Create a streaming Markdown report and return the selected index."""
    if before < 0 or after < 0 or before + after + 1 > MAX_CONTEXT_ROWS:
        raise DiagnosticError(
            f"window must include 1..{MAX_CONTEXT_ROWS} instructions with nonnegative radii")
    if not name or Path(name).name != name or name in (".", ".."):
        raise DiagnosticError("fixture name must be a plain filename prefix")
    trace_dir = Path(trace_dir)
    trace_path = trace_dir / f"{name}.trace"
    memory_path = trace_dir / f"{name}.mem"
    if not trace_path.is_file() or not memory_path.is_file():
        raise DiagnosticError(f"trace archive needs both {trace_path} and {memory_path}")
    header = _parse_header(trace_path)

    observation = FailureObservation()
    if log_path is not None:
        try:
            observation = parse_failure_log(log_path)
        except DiagnosticError:
            if retirement_index is None:
                raise
            observation.line = "no parseable Verilator failure line"
    if retirement_index is None and log_path is None:
        raise DiagnosticError("pass --retirement-index or --log")
    index, selection = _select_index(trace_path, header, observation, retirement_index)
    start = max(0, index - before)
    end = min(header.count, index + after + 1)
    start, end, predecessor, rows = _read_context(
        trace_path, header, index, before, after)
    window_records = _read_window_jsonl(window_jsonl, start, end, header, rows)
    memory_matches, memory_match_count = _validate_memory_window(
        memory_path, header, start, end, predecessor, rows, index, observation,
        window_records)

    if output is None:
        stream = sys.stdout
        _render_report(stream, trace_path, memory_path, header, index, selection,
                       observation, start, end, predecessor, rows, window_records,
                       memory_matches, memory_match_count)
    else:
        output = Path(output)
        output.parent.mkdir(parents=True, exist_ok=True)
        temp_path = output.with_name(output.name + ".tmp")
        try:
            with temp_path.open("w", encoding="utf-8") as stream:
                _render_report(stream, trace_path, memory_path, header, index, selection,
                               observation, start, end, predecessor, rows, window_records,
                               memory_matches, memory_match_count)
            temp_path.replace(output)
        finally:
            if temp_path.exists():
                temp_path.unlink()
    return index


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trace-dir", type=Path, required=True,
                        help="directory containing disk.trace and disk.mem from PR #464")
    parser.add_argument("--name", default="disk", help="trace fixture basename (default: disk)")
    parser.add_argument("--log", type=Path,
                        help="Verilator output log; use --retirement-index if it has no usable step/PC")
    parser.add_argument("--retirement-index", type=int,
                        help="explicit zero-based retirement index; count selects the terminal stop")
    parser.add_argument("--before", type=int, default=3,
                        help="instructions before the failure (default: 3)")
    parser.add_argument("--after", type=int, default=3,
                        help="instructions after the failure (default: 3)")
    parser.add_argument("--window-jsonl", type=Path,
                        help="matching PR #462 window JSONL for bytes and pre-instruction state")
    parser.add_argument("--output", type=Path,
                        help="write the Markdown report here instead of stdout")
    args = parser.parse_args(argv)
    try:
        diagnose(args.trace_dir, log_path=args.log,
                 retirement_index=args.retirement_index,
                 before=args.before, after=args.after,
                 window_jsonl=args.window_jsonl, name=args.name,
                 output=args.output)
    except (DiagnosticError, OSError) as exc:
        parser.error(str(exc))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
