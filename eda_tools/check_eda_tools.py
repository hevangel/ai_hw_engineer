#!/usr/bin/env python3
"""Run functional EDA qualification probes inside the repository's Docker image."""

import argparse
import json
import re
import shlex
import subprocess
from datetime import UTC, datetime
from pathlib import Path
from tempfile import mkdtemp

import corpus_checks
import hdl_checks

CHECKS = {
    "xezim": (hdl_checks.xezim,),
    "uvm": (hdl_checks.uvm,),
    "verilator": (hdl_checks.verilator,),
    "yosys": (hdl_checks.yosys,),
    "eqy": (hdl_checks.eqy,),
    "sby": (hdl_checks.sby,),
    "verible": (hdl_checks.verible,),
    "compat": (hdl_checks.compat,),
    "surfer": (hdl_checks.surfer,),
    "uvm-versions": (hdl_checks.uvm_versions,),
    "java": (hdl_checks.java,),
    "versions": (corpus_checks.versions,),
    "nvc": (corpus_checks.nvc,),
    "ghdl": (corpus_checks.ghdl,),
    "icarus": (
        hdl_checks.icarus_vpi,
        corpus_checks.icarus,
    ),
    "systemc": (corpus_checks.systemc,),
    "interop": (corpus_checks.interop,),
}
ALIASES = {
    "iverilog": "icarus",
    "verilator-trace": "verilator",
}


def output_lines(output, *, drop_info=False, drop_prefix=None, drop_regex=None):
    return [
        line
        for line in output.splitlines()
        if line.strip()
        and not (drop_info and line.startswith("Info:"))
        and not (drop_prefix and line.startswith(drop_prefix))
        and not (drop_regex and re.search(drop_regex, line))
    ]


class Audit:
    def __init__(self, destination):
        destination.mkdir(parents=True, exist_ok=True)
        self.destination = destination
        self.work = Path(mkdtemp(prefix="run-", dir=destination))
        (self.work / "logs").mkdir()
        self.results = []

    def write(self, name, content):
        path = self.work / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")
        return str(path)

    def check(
        self,
        tool,
        name,
        command,
        cwd=None,
        *,
        exit_code=0,
        marker=None,
        forbidden=None,
        pattern=None,
        expected_file=None,
        drop_info=False,
        drop_prefix=None,
        drop_regex=None,
        timeout=600,
    ):
        command = [str(arg) for arg in command]
        cwd = cwd or self.work
        error = None
        try:
            process = subprocess.run(
                command,
                check=False,
                cwd=cwd,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=timeout,
            )
            code, stdout, stderr = process.returncode, process.stdout, process.stderr
        except (OSError, subprocess.TimeoutExpired) as exc:
            error = str(exc)
            code, stdout, stderr = None, "", error

        combined = stdout + stderr
        passed = code is not None and (
            code != 0 if exit_code == "nonzero" else code == exit_code
        )
        if marker:
            passed = passed and marker in combined
        if forbidden:
            passed = passed and forbidden not in combined
        if pattern:
            passed = passed and re.search(pattern, combined) is not None

        expected = ""
        if expected_file:
            expected = expected_file.read_text(encoding="utf-8")
            passed = passed and output_lines(
                stdout,
                drop_info=drop_info,
                drop_prefix=drop_prefix,
                drop_regex=drop_regex,
            ) == output_lines(expected)

        log = self.work / "logs" / f"{tool}-{name}.log"
        log.write_text(
            f"$ {shlex.join(command)}\ncwd={cwd}\nexit={code}\n"
            f"--- stdout\n{stdout}\n--- stderr\n{stderr}"
            + (f"\n--- expected stdout\n{expected}" if expected_file else ""),
            encoding="utf-8",
        )
        result = {
            "tool": tool,
            "check": name,
            "command": command,
            "cwd": str(cwd),
            "returncode": code,
            "expectedExit": exit_code,
            "passed": passed,
            "log": log.relative_to(self.work).as_posix(),
        }
        if error:
            result["error"] = error
        self.results.append(result)
        print(f"{'PASS' if passed else 'FAIL'} {tool} {name}", flush=True)
        return passed

    def finish(self):
        passed = bool(self.results) and all(result["passed"] for result in self.results)
        summary = {
            "recordedAt": datetime.now(UTC).isoformat(),
            "checks": self.results,
            "passed": passed,
        }
        report = self.work / "results.json"
        report.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        result = self.destination / "results.json"
        # Publish a complete report even when two invocations share the output directory.
        temporary = self.destination / f".{self.work.name}-results.json"
        latest = {
            **summary,
            "checks": [
                {**check, "log": f"{self.work.name}/{check['log']}"}
                for check in self.results
            ],
        }
        temporary.write_text(json.dumps(latest, indent=2) + "\n", encoding="utf-8")
        temporary.replace(result)
        print(
            f"Passed {sum(check['passed'] for check in self.results)}/{len(self.results)} checks"
        )
        print(f"Results: {report}", flush=True)
        return 0 if passed else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--work-dir", type=Path, default=Path("scratchpad/eda-audit"))
    parser.add_argument("--tools", help="comma-separated check groups (default: all)")
    parser.add_argument(
        "--list", action="store_true", help="list check groups without running them"
    )
    args = parser.parse_args()
    if args.list:
        print("\n".join(CHECKS))
        return 0

    selected = (
        set(CHECKS)
        if args.tools is None
        else {ALIASES.get(name.strip(), name.strip()) for name in args.tools.split(",")}
    )
    unknown = selected - CHECKS.keys()
    if unknown:
        parser.error(f"unknown check groups: {', '.join(map(repr, sorted(unknown)))}")

    # Interop generates fresh waveforms using these simulators.
    if "interop" in selected:
        selected.update(("nvc", "systemc"))

    audit = Audit(args.work_dir.resolve())
    for name, probes in CHECKS.items():
        if name in selected:
            for probe in probes:
                probe(audit)
    return audit.finish()


if __name__ == "__main__":
    raise SystemExit(main())
