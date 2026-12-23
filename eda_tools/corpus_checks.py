"""VHDL, SystemC, Icarus, and cross-tool waveform qualification probes."""

import json
import shlex
from pathlib import Path

ROOT = Path(__file__).resolve().parent


def case_json(directory):
    return json.loads((directory / "case.json").read_text(encoding="utf-8"))


def versions(audit):
    work = audit.work
    check = audit.check
    check("versions", "nvc", ["nvc", "--version"], work, marker="nvc 1.23.1")
    check("versions", "nvc-llvm", ["nvc", "--version"], work, marker="Using LLVM 21")
    check(
        "versions",
        "systemc-library",
        [
            "bash",
            "-c",
            "test -f /opt/systemc/lib/libsystemc.a && test -f /opt/systemc/include/systemc && echo SYSTEMC LIBRARY PRESENT",
        ],
        work,
        marker="SYSTEMC LIBRARY PRESENT",
    )
    check("versions", "compiler", ["g++", "--version"], work, marker="g++")
    check("versions", "ghdl", ["ghdl", "--version"], work, marker="GHDL 6.1.0")
    check(
        "versions",
        "ghdl-backend",
        ["ghdl", "--version"],
        work,
        marker="mcode JIT code generator",
    )
    check(
        "versions",
        "icarus",
        ["iverilog", "-V"],
        work,
        marker="Icarus Verilog version 13.0",
    )
    check(
        "versions",
        "icarus-vpi-helper-flags-fixed",
        [
            "bash",
            "-c",
            "test -x /usr/bin/iverilog-vpi && ! grep -q ' 0-3 ' /usr/bin/iverilog-vpi && echo VPI FLAGS CLEAN",
        ],
        work,
        marker="VPI FLAGS CLEAN",
    )


def nvc(audit):
    work = audit.work
    check = audit.check
    nvc_dir = work / "nvc"
    for directory in sorted(
        p for p in (ROOT / "nvc" / "corpus").iterdir() if p.is_dir()
    ):
        description = case_json(directory)
        std, top = description["std"], description["top"]
        sources = [str(p) for p in sorted(directory.glob("*.vhd"))]
        case_work = nvc_dir / directory.name
        case_work.mkdir(parents=True, exist_ok=True)
        name = directory.name
        if not check(
            "nvc", name + "-analyse", ["nvc", f"--std={std}", "-a", *sources], case_work
        ):
            continue
        if not check(
            "nvc", name + "-elaborate", ["nvc", f"--std={std}", "-e", top], case_work
        ):
            continue
        run_command = ["nvc", f"--std={std}", "-r", top]
        if description.get("wave"):
            run_command.append(f"--wave={name}.fst")
        check(
            "nvc",
            name + "-simulate",
            run_command,
            case_work,
            expected_file=directory / "expected.txt",
        )
        if description.get("wave"):
            check(
                "nvc",
                name + "-waveform-written",
                ["bash", "-c", f"test -s {name}.fst && echo WAVEFORM WRITTEN"],
                case_work,
                marker="WAVEFORM WRITTEN",
            )
            check(
                "nvc",
                name + "-vcd-format",
                [
                    "nvc",
                    f"--std={std}",
                    "-r",
                    top,
                    "--format=vcd",
                    f"--wave={name}.vcd",
                ],
                case_work,
                expected_file=directory / "expected.txt",
            )
            check(
                "nvc",
                name + "-vcd-written",
                ["bash", "-c", f'grep -q "\\$var" {name}.vcd && echo VCD WRITTEN'],
                case_work,
                marker="VCD WRITTEN",
            )
    negative = ROOT / "nvc" / "negative"
    neg = nvc_dir / "negative"
    neg.mkdir(parents=True, exist_ok=True)
    check(
        "nvc",
        "syntax-error-rejected",
        ["nvc", "--std=08", "-a", str(negative / "syntax_error.vhd")],
        neg,
        exit_code="nonzero",
        marker="unexpected end while parsing port clause",
    )
    check(
        "nvc",
        "missing-entity-fails-elaboration",
        [
            "bash",
            "-c",
            f"nvc --std=08 -a {shlex.quote(str(negative / 'missing_entity.vhd'))} && nvc --std=08 -e top_missing",
        ],
        neg,
        exit_code="nonzero",
        marker="NOT_DEFINED not found in library WORK",
    )
    check(
        "nvc",
        "failure-severity-nonzero-exit",
        [
            "bash",
            "-c",
            f"nvc --std=08 -a {shlex.quote(str(negative / 'assert_failure.vhd'))} && nvc --std=08 -e assert_failure && nvc --std=08 -r assert_failure",
        ],
        neg,
        exit_code="nonzero",
        marker="intentional failure",
        forbidden="after failure",
    )
    # Observed behavior of this pinned NVC: an error-severity assertion does not stop the
    # simulation but still makes the process exit nonzero; --exit-severity changes both.
    prefix = f"nvc --std=08 -a {shlex.quote(str(negative / 'assert_error.vhd'))} && nvc --std=08 -e assert_error && nvc --std=08 -r assert_error"
    check(
        "nvc",
        "error-severity-continues-but-exits-nonzero",
        ["bash", "-c", prefix],
        neg,
        exit_code="nonzero",
        marker="after error",
    )
    check(
        "nvc",
        "exit-severity-error-stops-immediately",
        ["bash", "-c", prefix + " --exit-severity=error"],
        neg,
        exit_code="nonzero",
        marker="intentional error",
        forbidden="after error",
    )
    check(
        "nvc",
        "exit-severity-failure-ignores-error",
        ["bash", "-c", prefix + " --exit-severity=failure"],
        neg,
        exit_code=0,
        marker="after error",
    )
    check(
        "nvc",
        "vhdl2008-construct-rejected-under-std93",
        ["nvc", "--std=93", "-a", str(negative / "std2008_only.vhd")],
        neg,
        exit_code="nonzero",
        marker="unexpected all",
    )
    check(
        "nvc",
        "vhdl2008-construct-accepted-under-std08",
        ["nvc", "--std=08", "-a", str(negative / "std2008_only.vhd")],
        neg,
    )
    vhpi = nvc_dir / "vhpi"
    vhpi.mkdir(parents=True, exist_ok=True)
    counter = ROOT / "nvc" / "corpus" / "counter"
    check(
        "nvc",
        "vhpi-plugin-builds",
        [
            "gcc",
            "-shared",
            "-fPIC",
            "-I/opt/nvc/include",
            "-o",
            "hello_vhpi.so",
            str(ROOT / "nvc" / "vhpi" / "hello_vhpi.c"),
        ],
        vhpi,
    )
    check(
        "nvc",
        "vhpi-plugin-loads",
        [
            "bash",
            "-c",
            f"nvc --std=08 -a {shlex.join(map(str, sorted(counter.glob('*.vhd'))))} && nvc --std=08 -e tb_counter && nvc --std=08 -r tb_counter --load=./hello_vhpi.so",
        ],
        vhpi,
        marker="VHPI STARTUP PASS",
    )


def ghdl(audit):
    work = audit.work
    check = audit.check
    ghdl_dir = work / "ghdl"
    ghdl_dir.mkdir(parents=True, exist_ok=True)

    # Differential check: run the shared VHDL corpus that the NVC profile is
    # held to through GHDL as well, and compare against the same expected.txt.
    # GHDL appends a "simulation finished @<time>" line when std.env.finish
    # runs; that is a tool difference, not a behavioural one, so it is dropped
    shared = ROOT / "nvc" / "corpus"
    for directory in sorted(p for p in shared.iterdir() if p.is_dir()):
        name = directory.name
        description = case_json(directory)
        std, top = description["std"], description["top"]
        sources = [str(p) for p in sorted(directory.glob("*.vhd"))]
        case_work = ghdl_dir / ("shared-" + name)
        case_work.mkdir(parents=True, exist_ok=True)
        label = "shared-" + name
        if not check(
            "ghdl",
            label + "-analyse",
            ["ghdl", "-a", f"--std={std}", *sources],
            case_work,
        ):
            continue
        if not check(
            "ghdl", label + "-elaborate", ["ghdl", "-e", f"--std={std}", top], case_work
        ):
            continue
        check(
            "ghdl",
            label + "-simulate",
            ["ghdl", "-r", f"--std={std}", top],
            case_work,
            expected_file=directory / "expected.txt",
            drop_prefix="simulation finished @",
        )

    # GHDL-specific corpus: waveform output and a VHDL-93 case.
    for directory in sorted(
        p for p in (ROOT / "ghdl" / "corpus").iterdir() if p.is_dir()
    ):
        name = directory.name
        description = case_json(directory)
        std, top = description["std"], description["top"]
        sources = [str(p) for p in sorted(directory.glob("*.vhd"))]
        case_work = ghdl_dir / name
        case_work.mkdir(parents=True, exist_ok=True)
        if not check(
            "ghdl",
            name + "-analyse",
            ["ghdl", "-a", f"--std={std}", *sources],
            case_work,
        ):
            continue
        if not check(
            "ghdl", name + "-elaborate", ["ghdl", "-e", f"--std={std}", top], case_work
        ):
            continue
        run_command = ["ghdl", "-r", f"--std={std}", top]
        if description.get("wave"):
            run_command.append(f"--vcd={name}.vcd")
        check(
            "ghdl",
            name + "-simulate",
            run_command,
            case_work,
            expected_file=directory / "expected.txt",
            drop_prefix="simulation finished @",
        )
        if description.get("wave"):
            check(
                "ghdl",
                name + "-vcd-written",
                ["bash", "-c", f'grep -q "\\$var" {name}.vcd && echo VCD WRITTEN'],
                case_work,
                marker="VCD WRITTEN",
            )
            check(
                "ghdl",
                name + "-fst-written",
                [
                    "bash",
                    "-c",
                    (
                        f"ghdl -r --std={std} {top} --fst={name}.fst "
                        f"> /dev/null 2>&1 && test -s {name}.fst && echo FST WRITTEN"
                    ),
                ],
                case_work,
                marker="FST WRITTEN",
            )

    # Negative cases: each must exit nonzero with its recorded diagnostic.
    negative = ROOT / "ghdl" / "negative"
    neg = ghdl_dir / "negative"
    neg.mkdir(parents=True, exist_ok=True)
    for spec in sorted(negative.glob("*.json")):
        description = json.loads(spec.read_text(encoding="utf-8"))
        source = spec.with_suffix(".vhd")
        std = description["std"]
        kind = description["kind"]
        stem = spec.stem
        if kind == "analyse":
            command = ["ghdl", "-a", f"--std={std}", str(source)]
        else:
            # analyse then elaborate or run
            command = [
                "bash",
                "-c",
                (
                    f"ghdl -a --std={std} {shlex.quote(str(source))} && ghdl -{'e' if kind == 'elaborate' else 'r'} "
                    f"--std={std} {stem}"
                ),
            ]
        check(
            "ghdl",
            stem + "-rejected",
            command,
            neg,
            exit_code="nonzero",
            marker=description["marker"],
        )

    # A VHDL-2008 construct must be accepted under --std=08.
    std2008 = negative / "std2008_only.vhd"
    check(
        "ghdl",
        "vhdl2008-construct-accepted-under-std08",
        ["ghdl", "-a", "--std=08", str(std2008)],
        neg,
    )
    check(
        "ghdl",
        "vhdl2008-construct-rejected-under-std93",
        ["ghdl", "-a", "--std=93", str(std2008)],
        neg,
        exit_code="nonzero",
        marker="not allowed before VHDL 2008",
    )


def icarus(audit):
    work = audit.work
    check = audit.check
    icarus_dir = work / "icarus"
    icarus_dir.mkdir(parents=True, exist_ok=True)

    for directory in sorted(
        p for p in (ROOT / "icarus" / "corpus").iterdir() if p.is_dir()
    ):
        name = directory.name
        sources = sorted(directory.glob("*.sv"))
        binary = str(icarus_dir / (name + ".vvp"))
        if not check(
            "icarus",
            name + "-compile",
            [
                "iverilog",
                "-g2012",
                "-s",
                name,
                "-o",
                binary,
                *[str(s) for s in sources],
            ],
            icarus_dir,
        ):
            continue
        check(
            "icarus",
            name + "-simulate",
            ["vvp", binary],
            icarus_dir,
            expected_file=directory / "expected.txt",
            drop_regex=r"\$finish called at",
        )

    # Packaged VPI helper: the 12.0-3 flag fix must let the helper build.
    vpi = icarus_dir / "vpi"
    vpi.mkdir(parents=True, exist_ok=True)
    host = ROOT / "icarus" / "vpi" / "vpi_host.sv"
    plugin = ROOT / "icarus" / "vpi" / "hello_vpi.c"
    if check(
        "icarus",
        "vpi-host-compile",
        [
            "iverilog",
            "-g2012",
            "-s",
            "vpi_host",
            "-o",
            str(vpi / "host.vvp"),
            str(host),
        ],
        vpi,
    ):
        check(
            "icarus", "vpi-packaged-helper-builds", ["iverilog-vpi", str(plugin)], vpi
        )
        check(
            "icarus",
            "vpi-module-loads",
            ["vvp", "-M" + str(vpi), "-mhello_vpi", str(vpi / "host.vvp")],
            vpi,
            marker="VPI HELLO PASS",
        )
        # The documented direct-cc path must keep working alongside the helper.
        check(
            "icarus",
            "vpi-direct-cc-build",
            [
                "cc",
                "-std=c11",
                "-shared",
                "-fPIC",
                "-O2",
                "-I/usr/include/iverilog",
                "-o",
                str(vpi / "direct.vpi"),
                str(plugin),
            ],
            vpi,
        )
        check(
            "icarus",
            "vpi-direct-cc-loads",
            ["vvp", "-M" + str(vpi), "-mdirect", str(vpi / "host.vvp")],
            vpi,
            marker="VPI HELLO PASS",
        )

    # Negative cases: compile failure and a required nonzero run.
    negative = ROOT / "icarus" / "negative"
    neg = icarus_dir / "negative"
    neg.mkdir(parents=True, exist_ok=True)
    check(
        "icarus",
        "syntax-error-rejected",
        [
            "iverilog",
            "-g2012",
            "-s",
            "broken",
            "-o",
            str(neg / "broken.vvp"),
            str(negative / "syntax_error.sv"),
        ],
        neg,
        exit_code="nonzero",
        marker="syntax error",
    )
    if check(
        "icarus",
        "fatal-case-compiles",
        [
            "iverilog",
            "-g2012",
            "-s",
            "fatal_case",
            "-o",
            str(neg / "fatal.vvp"),
            str(negative / "fatal.sv"),
        ],
        neg,
    ):
        check(
            "icarus",
            "fatal-case-exits-nonzero",
            ["vvp", str(neg / "fatal.vvp")],
            neg,
            exit_code="nonzero",
            marker="EXPECTED AUDIT FAILURE",
            forbidden="AFTER FATAL",
        )


def systemc(audit):
    work = audit.work
    check = audit.check
    sc_dir = work / "systemc"
    sc_dir.mkdir(parents=True, exist_ok=True)

    def build(source, binary):
        return check(
            "systemc",
            binary + "-compile",
            [
                "g++",
                "-std=c++17",
                "-O1",
                "-Wall",
                "-I/opt/systemc/include",
                str(source),
                "-L/opt/systemc/lib",
                "-lsystemc",
                "-pthread",
                "-o",
                binary,
            ],
            sc_dir,
        )

    for directory in sorted(
        p for p in (ROOT / "systemc" / "corpus").iterdir() if p.is_dir()
    ):
        name = directory.name
        if build(directory / (name + ".cpp"), name):
            check(
                "systemc",
                name + "-simulate",
                ["./" + name],
                sc_dir,
                expected_file=directory / "expected.txt",
                drop_info=True,
            )
    check(
        "systemc",
        "counter-vcd-written",
        [
            "bash",
            "-c",
            'test -s counter.vcd && grep -q "\\$var" counter.vcd && echo VCD WRITTEN',
        ],
        sc_dir,
        marker="VCD WRITTEN",
    )
    check(
        "systemc",
        "banner-version",
        ["./delta_events"],
        sc_dir,
        marker="SystemC 3.0.3-Accellera",
    )
    negative = ROOT / "systemc" / "negative"
    for name, code, marker, forbidden in [
        ("fatal", "nonzero", "intentional fatal report", "after fatal"),
        ("assert_fail", "nonzero", "assertion failed: 1 + 1 == 3", "after assert"),
        ("error_throw", "nonzero", "intentional error report", "after error"),
        ("exit_code", 3, "returning 3", None),
        (
            "unbound_port",
            "nonzero",
            "complete binding failed: port not bound",
            "simulation started",
        ),
    ]:
        if build(negative / (name + ".cpp"), name):
            check(
                "systemc",
                name + "-reports-failure",
                ["./" + name],
                sc_dir,
                exit_code=code,
                marker=marker,
                forbidden=forbidden,
            )


def interop(audit):
    work = audit.work
    check = audit.check
    # Waveform interoperability with the Surfer server: files written by NVC and by
    # SystemC must be accepted by Surver. This is file-level interoperability only;
    # no SV/VHDL or SV/SystemC co-simulation adapter is qualified.
    probes = [
        ("nvc-fst", work / "nvc" / "counter" / "counter.fst", 18101, "Fst"),
        ("nvc-vcd", work / "nvc" / "counter" / "counter.vcd", 18103, "Vcd"),
        ("systemc-vcd", work / "systemc" / "counter.vcd", 18102, "Vcd"),
    ]
    for label, path, port, fmt in probes:
        check(
            "interop",
            "surver-loads-" + label,
            ["bash", ROOT / "surver_status.sh", path, port, fmt],
            work,
            marker=f'"format":"{fmt}"',
        )
