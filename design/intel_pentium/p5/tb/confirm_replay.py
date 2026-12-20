#!/usr/bin/env python3
"""Replay a long P5 reference prefix and confirm its first exact stop.

The reference archive is read-only. Each Verilator invocation gets a fresh
``work/`` directory under the requested output directory, and its complete
combined output is retained as ``verilator.log``.
"""
import argparse
import json
import math
import os
from pathlib import Path
import re
import subprocess

import diagnose_replay
from export_trace_prefix import TraceFormatError, export_prefix


PASS_RE = re.compile(
    r"PASS disk:\s+(?P<count>\d+) retirements, stopped at "
    r"(?P<pc>[0-9a-f]+) opcode (?P<opcode>[0-9a-f]+)", re.IGNORECASE)


class ReplayError(ValueError):
    """The replay inputs or observed result failed a required check."""


def _resolve_file(path, label, *, executable=False):
    path = Path(path).expanduser().resolve()
    if not path.is_file():
        raise ReplayError(f"{label} is not a file: {path}")
    if executable and not os.access(path, os.X_OK):
        raise ReplayError(f"bench is not executable: {path}")
    return path


def _prepare_output(path, archive):
    path = Path(path).expanduser().resolve()
    archive = Path(archive).resolve()
    if path == archive or archive in path.parents:
        raise ReplayError("output directory must be separate from the reference archive")
    if path.exists():
        if not path.is_dir():
            raise ReplayError(f"output path is not a directory: {path}")
        if any(path.iterdir()):
            raise ReplayError(f"output directory is not fresh: {path}")
    else:
        path.mkdir(parents=True)
    return path


def _source_header(archive):
    trace_path = archive / "disk.trace"
    if not archive.is_dir():
        raise ReplayError(f"archive is not a directory: {archive}")
    for filename in ("disk.trace", "disk.mem", "disk.hex", "vga.hex"):
        if not (archive / filename).is_file():
            raise ReplayError(f"archive is missing required disk replay file: {archive / filename}")
    return diagnose_replay._parse_header(trace_path)


def _reference_instruction(trace_path, index):
    header = diagnose_replay._parse_header(trace_path)
    if index < 0 or index >= header.count:
        raise ReplayError(
            f"failure step {index} is not a retired reference row (archive has {header.count})")
    selected = None
    for row in diagnose_replay._walk_trace(
            trace_path, header, stop_after=index + 1):
        selected = row
    if selected is None or selected.index != index:
        raise ReplayError(f"reference row {index} is missing")
    return selected


def _scan_log(path):
    first_error = None
    pass_lines = []
    has_error_hint = False
    with Path(path).open("r", encoding="utf-8", errors="replace") as stream:
        for line_number, line in enumerate(stream, 1):
            clean = diagnose_replay.ANSI_ESCAPE.sub("", line).strip()
            if first_error is None and diagnose_replay.ERROR_HINT.search(clean):
                first_error = {"line_number": line_number, "line": clean}
            if diagnose_replay.ERROR_HINT.search(clean):
                has_error_hint = True
            if "PASS disk:" in clean:
                pass_lines.append(clean)
    return first_error, pass_lines, has_error_hint


def _pass_matches(log_path, count, pc, opcode):
    first_error, pass_lines, has_error_hint = _scan_log(log_path)
    if first_error is not None or has_error_hint or len(pass_lines) != 1:
        return False, {
            "pass_lines": pass_lines,
            "first_error": first_error,
            "error_hint": has_error_hint,
        }
    match = PASS_RE.fullmatch(pass_lines[0])
    if match is None:
        return False, {"pass_lines": pass_lines, "malformed_pass": True}
    observed = {
        "count": int(match.group("count"), 10),
        "stop_pc": int(match.group("pc"), 16),
        "stop_opcode": int(match.group("opcode"), 16),
    }
    expected = {"count": count, "stop_pc": pc, "stop_opcode": opcode}
    return observed == expected, {"pass_lines": pass_lines, "observed_pass": observed,
                                  "expected_pass": expected}


def _run_bench(bench, disk, run_dir, timeout_seconds):
    log_path = run_dir / "verilator.log"
    command = [str(bench), "+vga", f"+disk={disk}"]
    try:
        with log_path.open("wb") as log:
            completed = subprocess.run(
                command, cwd=run_dir, stdin=subprocess.DEVNULL,
                stdout=log, stderr=subprocess.STDOUT, check=False,
                timeout=timeout_seconds)
        return {"command": command, "log": str(log_path),
                "returncode": completed.returncode, "timed_out": False}
    except subprocess.TimeoutExpired:
        return {"command": command, "log": str(log_path),
                "returncode": None, "timed_out": True}
    except OSError as exc:
        with log_path.open("ab") as log:
            log.write(f"bench launch failed: {exc}\n".encode("utf-8", "replace"))
        return {"command": command, "log": str(log_path),
                "returncode": None, "timed_out": False,
                "launch_error": str(exc)}


def _write_result(output_dir, result):
    destination = output_dir / "result.json"
    temporary = output_dir / ".result.json.tmp"
    temporary.write_text(json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
                         encoding="utf-8")
    temporary.replace(destination)


def _diagnose(archive, log_path, destination):
    try:
        index = diagnose_replay.diagnose(
            archive, log_path=log_path, before=3, after=3, output=destination)
        return index, None
    except (diagnose_replay.DiagnosticError, OSError, ValueError) as exc:
        return None, str(exc)


def _candidate_observation(archive, log_path, budget):
    """Return the candidate row only for the first exact unsupported stop."""
    try:
        observation = diagnose_replay.parse_failure_log(log_path)
    except (diagnose_replay.DiagnosticError, OSError) as exc:
        return None, None, f"could not parse first Verilator failure: {exc}"

    first_error, pass_lines, _ = _scan_log(log_path)
    if first_error is None:
        return None, observation, "failure log contains no recognized error line"
    if observation.line_number != first_error["line_number"]:
        return None, observation, "the first error is not the parsed instruction failure"
    if pass_lines:
        return None, observation, "failure log also contains a PASS disk line"
    if (observation.step_index is None or observation.pc is None or
            observation.opcode is None):
        return None, observation, "first failure lacks a retirement step, PC, or opcode"
    if observation.retire != 0 or observation.unsupported != 1:
        return None, observation, "first failure is not retire=0 unsupported=1"
    if observation.step_index >= budget:
        return None, observation, (
            f"failure step {observation.step_index} is outside the {budget}-row long prefix")

    trace_path = archive / "disk.trace"
    try:
        expected = _reference_instruction(trace_path, observation.step_index)
    except (ReplayError, diagnose_replay.DiagnosticError, OSError) as exc:
        return None, observation, str(exc)
    if observation.pc != expected.pc or observation.opcode != expected.opcode:
        return None, observation, (
            "first failure does not match the reference row: "
            f"step {observation.step_index} observed PC/opcode "
            f"{observation.pc:08x}/{observation.opcode:02x}, expected "
            f"{expected.pc:08x}/{expected.opcode:02x}")
    return expected, observation, None


def _export_and_replay(archive, bench, disk, run_dir, count, timeout_seconds):
    run_dir.mkdir()
    manifest = export_prefix(archive, run_dir / "work", count)
    if not (run_dir / "work" / "vga.hex").is_file():
        raise ReplayError("exported prefix is missing vga.hex required by the disk bench")
    expected_pc = int(manifest["stop_pc"], 16)
    expected_opcode = int(manifest["stop_opcode"], 16)
    run = _run_bench(bench, disk, run_dir, timeout_seconds)
    run["manifest"] = manifest
    run["pass_check"] = None
    if not run["timed_out"] and run["returncode"] == 0:
        matches, details = _pass_matches(
            run_dir / "verilator.log", count, expected_pc, expected_opcode)
        run["pass_check"] = {"matches": matches, **details}
    return run


def confirm_replay(archive, bench, disk, output_dir, retirement_budget,
                   timeout_seconds=1800):
    """Run the long prefix and, for a matching unsupported failure, confirm it."""
    result = {"schema_version": 1, "status": "error", "runs": {}}
    output_root = None
    output_created = False
    try:
        if (isinstance(retirement_budget, bool) or
                not isinstance(retirement_budget, int) or retirement_budget <= 0):
            raise ReplayError("retirement budget must be a positive integer")
        if (isinstance(timeout_seconds, bool) or
                not isinstance(timeout_seconds, (int, float)) or
                not math.isfinite(timeout_seconds) or timeout_seconds <= 0):
            raise ReplayError("timeout must be greater than zero")
        archive = Path(archive).expanduser().resolve()
        source = _source_header(archive)
        if retirement_budget > source.count:
            raise ReplayError(
                f"retirement budget {retirement_budget} exceeds archive rows {source.count}")
        bench = _resolve_file(bench, "bench", executable=True)
        disk = _resolve_file(disk, "disk image")
        output_root = _prepare_output(output_dir, archive)
        output_created = True
        result.update({
            "status": "running",
            "archive": str(archive),
            "bench": str(bench),
            "disk": str(disk),
            "output_dir": str(output_root),
            "retirement_budget": retirement_budget,
            "timeout_seconds": timeout_seconds,
            "source_retirements": source.count,
        })
        _write_result(output_root, result)

        long_dir = output_root / "long"
        long_run = _export_and_replay(
            archive, bench, disk, long_dir, retirement_budget, timeout_seconds)
        result["runs"]["long"] = long_run
        _write_result(output_root, result)

        if long_run["timed_out"]:
            result.update({"status": "rejected", "reason": "long replay timed out"})
            return result
        if long_run["returncode"] == 0:
            if long_run["pass_check"] and long_run["pass_check"]["matches"]:
                result.update({
                    "status": "budget_completed",
                    "reason": "long prefix completed cleanly; no failing stop was confirmed",
                })
            else:
                result.update({
                    "status": "rejected",
                    "reason": "long replay exited cleanly without the exact expected PASS line",
                })
            return result

        observation = None
        candidate, observation, candidate_error = _candidate_observation(
            archive, Path(long_run["log"]), retirement_budget)
        if observation is not None:
            result["first_failure"] = {
                "line_number": observation.line_number,
                "line": observation.line,
                "step": observation.step_index,
                "pc": observation.pc,
                "opcode": observation.opcode,
                "retire": observation.retire,
                "unsupported": observation.unsupported,
            }
        diagnosis_path = long_dir / "diagnosis.md"
        diagnosed_index, diagnosis_error = _diagnose(
            archive, Path(long_run["log"]), diagnosis_path)
        result["diagnosis"] = {
            "path": str(diagnosis_path) if diagnosed_index is not None else None,
            "retirement_index": diagnosed_index,
            "error": diagnosis_error,
        }
        if candidate is None:
            result.update({"status": "rejected", "reason": candidate_error})
            return result
        if diagnosis_error is not None or diagnosed_index != observation.step_index:
            result.update({
                "status": "rejected",
                "reason": "diagnostic report did not confirm the candidate retirement: " +
                          str(diagnosis_error or diagnosed_index),
            })
            return result

        result["candidate_stop"] = {
            "step": observation.step_index,
            "pc": f"0x{candidate.pc:08x}",
            "opcode": f"0x{candidate.opcode:02x}",
        }
        exact_dir = output_root / "exact"
        exact_run = _export_and_replay(
            archive, bench, disk, exact_dir, observation.step_index, timeout_seconds)
        result["runs"]["exact"] = exact_run
        _write_result(output_root, result)
        if exact_run["timed_out"]:
            result.update({"status": "rejected", "reason": "exact checkpoint replay timed out"})
        elif exact_run["returncode"] != 0:
            result.update({
                "status": "rejected",
                "reason": "exact checkpoint replay exited nonzero; strict bench checks failed",
            })
        elif not exact_run["pass_check"] or not exact_run["pass_check"]["matches"]:
            result.update({
                "status": "rejected",
                "reason": "exact checkpoint replay did not emit the exact expected PASS line",
            })
        else:
            result.update({
                "status": "confirmed_stop",
                "reason": "the exact N-retirement replay passed at the reference stop PC/opcode",
            })
        return result
    except (ReplayError, TraceFormatError, diagnose_replay.DiagnosticError,
            OSError, ValueError, subprocess.SubprocessError) as exc:
        result.update({"status": "error", "error": str(exc)})
        return result
    except Exception as exc:  # Fail closed on unexpected parser or process errors.
        result.update({"status": "error", "error": f"{type(exc).__name__}: {exc}"})
        return result
    finally:
        if output_created and output_root is not None:
            _write_result(output_root, result)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, required=True,
                        help="directory containing the long disk.trace/.mem/.hex/vga.hex archive")
    parser.add_argument("--bench", type=Path, required=True,
                        help="executable path to an already built Vtb_scalar")
    parser.add_argument("--disk", type=Path, required=True,
                        help="authorized raw disk image supplied to Vtb_scalar")
    parser.add_argument("--output-dir", type=Path, required=True,
                        help="fresh output directory for prefixes, logs, diagnosis, and JSON")
    parser.add_argument("--retirement-budget", type=int, required=True,
                        help="number of rows in the initial long prefix")
    parser.add_argument("--timeout-seconds", type=float, default=1800,
                        help="per-replay timeout in seconds (default: 1800)")
    args = parser.parse_args(argv)
    result = confirm_replay(
        args.archive, args.bench, args.disk, args.output_dir,
        args.retirement_budget, args.timeout_seconds)
    print(json.dumps(result, sort_keys=True, separators=(",", ":")))
    return 0 if result["status"] in ("confirmed_stop", "budget_completed") else 1


if __name__ == "__main__":
    raise SystemExit(main())
