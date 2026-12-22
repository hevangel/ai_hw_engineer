"""SystemVerilog, formal, waveform, and Java qualification probes."""

import shutil
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parent


def fixture(name):
    return str(ROOT / "fixtures" / name)


def xezim(audit):
    check = audit.check
    good = fixture("good/audit_and.sv")
    tb = fixture("tb.sv")
    fatal = fixture("negative.sv")
    check("xezim", "version", ["xezim", "-V"])
    check(
        "xezim",
        "simulate",
        [
            "xezim",
            "--simulate",
            "--sv2017",
            "--error-exit",
            "--wave",
            "-s",
            "tb",
            good,
            tb,
        ],
        marker="AUDIT PASS",
    )
    check(
        "xezim",
        "fatal-exit",
        ["xezim", "--simulate", "--error-exit", "-s", "negative", fatal],
        exit_code="nonzero",
        marker="EXPECTED AUDIT FAILURE",
    )


def uvm(audit):
    check = audit.check
    write = audit.write
    # UVM's fatal action calls $finish; inspect severity counts and stopped
    # execution instead of assuming a direct SystemVerilog $fatal exit code.
    uvm = "/opt/uvm/1800.2-2017/src"
    for label, statement in [
        ("positive", '`uvm_info("AUDIT", "UVM AUDIT PASS", UVM_LOW)'),
        ("negative", '`uvm_fatal("AUDIT", "EXPECTED UVM AUDIT FAILURE")'),
    ]:
        source = write(
            "uvm_" + label + ".sv",
            """`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;
class audit_test extends uvm_test;
  `uvm_component_utils(audit_test)
  function new(string name="audit_test", uvm_component parent=null);
    super.new(name,parent);
  endfunction
  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    """
            + statement
            + """
    $display("UVM AFTER REPORT");
    #1; phase.drop_objection(this);
  endtask
endclass
module uvm_top;
  initial run_test("audit_test");
endmodule
""",
        )
        check(
            "uvm",
            label,
            [
                "xezim",
                "--simulate",
                "--sv2017",
                "--error-exit",
                "-I",
                uvm,
                "-D",
                "UVM_NO_DPI",
                "-D",
                "UVM_REPORT_DISABLE_FILE_LINE",
                "-s",
                "uvm_top",
                uvm + "/uvm_pkg.sv",
                source,
            ],
            marker="UVM AUDIT PASS"
            if label == "positive"
            else "EXPECTED UVM AUDIT FAILURE",
            pattern=r"UVM_FATAL\s*:\s*1"
            if label == "negative"
            else r"UVM_FATAL\s*:\s*0",
            forbidden="UVM AFTER REPORT" if label == "negative" else None,
        )


def verilator(audit):
    audit.check("verilator", "version", ["verilator", "--version"])
    # Verilator's generated Makefiles cannot build in paths containing spaces.
    with TemporaryDirectory(prefix="eda-verilator-", dir="/tmp") as directory:
        build = Path(directory)
        shutil.copyfile(fixture("good/audit_and.sv"), build / "audit_and.sv")
        shutil.copyfile(fixture("tb.sv"), build / "tb.sv")
        profiles = {
            "verilator": [],
            "verilator-trace": ["--trace-fst", "--coverage", "-DAUDIT_FST"],
        }
        for tool, flags in profiles.items():
            command = [
                "verilator",
                "--binary",
                "--timing",
                "--assert",
                "-Wall",
                "--top-module",
                "tb",
                "--Mdir",
                tool,
                *flags,
                "audit_and.sv",
                "tb.sv",
            ]
            if audit.check(tool, "compile", command, cwd=build):
                audit.check(
                    tool, "simulate", [build / tool / "Vtb"], marker="AUDIT PASS"
                )
                if tool == "verilator-trace":
                    audit.check(
                        tool,
                        "fst-and-coverage",
                        ["bash", "-c", "test -s audit.fst && test -s coverage.dat"],
                    )
    audit.check(
        "verilator",
        "bad-syntax",
        ["verilator", "--lint-only", fixture("broken.sv")],
        exit_code="nonzero",
        marker="%Error",
    )


def yosys(audit):
    check = audit.check
    good = fixture("good/audit_and.sv")
    check("yosys", "version", ["yosys", "--version"])
    check(
        "yosys",
        "synthesis",
        [
            "yosys",
            "-Q",
            "-p",
            f'read_verilog -sv "{good}"; hierarchy -check -top audit_and; synth -top audit_and; check -assert; write_json synth.json',
        ],
    )
    missing = fixture("missing.v")
    check(
        "yosys",
        "missing-cell",
        [
            "yosys",
            "-Q",
            "-p",
            f'read_verilog "{missing}"; hierarchy -check -top missing',
        ],
        exit_code="nonzero",
        marker="ERROR",
    )


def eqy(audit):
    check = audit.check
    write = audit.write
    good = fixture("good/audit_and.sv")
    bad_gate = write(
        "bad/audit_and.sv", Path(good).read_text().replace("a_i & b_i", "a_i | b_i")
    )
    for name, gate in [("equivalent", good), ("inequivalent", bad_gate)]:
        cfg = name + ".eqy"
        write(
            cfg,
            f'[gold]\nread_verilog -sv "{good}"\nprep -top audit_and\n\n[gate]\nread_verilog -sv "{gate}"\nsynth -top audit_and\n\n[strategy prove]\nuse sat\ndepth 4\n',
        )
        check(
            "eqy",
            name,
            ["eqy", "-f", "-d", "eqy-" + name, cfg],
            exit_code="nonzero" if name == "inequivalent" else 0,
            marker="DONE (FAIL" if name == "inequivalent" else "DONE (PASS",
        )


def sby(audit):
    check = audit.check
    write = audit.write
    source = Path(fixture("counter.sv")).read_text(encoding="utf-8")
    write("counter.sv", source)
    write(
        "counter.sby",
        "[tasks]\nbmc\nprove\ncover\n[options]\nbmc: mode bmc\nprove: mode prove\ncover: mode cover\ndepth 10\n[engines]\nsmtbmc z3\n[script]\nread -formal counter.sv\nprep -top counter\n[files]\ncounter.sv\n",
    )
    check("sby", "bmc-prove-cover", ["sby", "-f", "counter.sby"], marker="DONE (PASS")
    write(
        "counter_bad.sv",
        source.replace("assert(count == $past(count) + 4'd1);", "assert(count < 2);"),
    )
    write(
        "counter_bad.sby",
        "[options]\nmode bmc\ndepth 10\n[engines]\nsmtbmc z3\n[script]\nread -formal counter_bad.sv\nprep -top counter\n[files]\ncounter_bad.sv\n",
    )
    check(
        "sby",
        "counterexample",
        ["sby", "-f", "counter_bad.sby"],
        exit_code="nonzero",
        marker="DONE (FAIL",
    )


def verible(audit):
    check = audit.check
    check("verible", "version", ["verible-verilog-lint", "--version"])
    source = audit.write(
        "format/audit_and.sv",
        Path(fixture("good/audit_and.sv")).read_text(encoding="utf-8"),
    )
    check("verible", "format", ["verible-verilog-format", "--inplace", source])
    check("verible", "lint", ["verible-verilog-lint", source])
    check(
        "verible",
        "bad-syntax",
        ["verible-verilog-syntax", fixture("parse_error.sv")],
        exit_code="nonzero",
        marker="syntax error",
    )


def icarus_vpi(audit):
    check = audit.check
    work = audit.work
    fatal = fixture("negative.sv")
    check("icarus", "version", ["iverilog", "-V"])
    source = fixture("four_state.sv")
    check(
        "icarus",
        "compile",
        [
            "iverilog",
            "-g2012",
            "-s",
            "four_state",
            "-o",
            str(work / "four_state.vvp"),
            source,
        ],
    )
    c = fixture("audit_vpi.c")
    check("icarus", "packaged-vpi-helper", ["iverilog-vpi", c])
    check(
        "icarus",
        "packaged-c-vpi-load",
        ["vvp", "-M", str(work), "-maudit_vpi", str(work / "four_state.vvp")],
        marker="VPI AUDIT PASS",
    )
    check(
        "icarus",
        "documented-vpi-build",
        [
            "cc",
            "-std=c11",
            "-shared",
            "-fPIC",
            "-O2",
            "-I/usr/include/iverilog",
            "-o",
            str(work / "audit_vpi.vpi"),
            c,
        ],
    )
    check(
        "icarus",
        "four-state-vpi",
        ["vvp", "-M", str(work), "-m", "audit_vpi", str(work / "four_state.vvp")],
        marker="VPI AUDIT PASS",
    )
    cpp = fixture("audit_vpi_cpp.cpp")
    check("icarus", "packaged-vpi-cxx-helper", ["iverilog-vpi", cpp])
    check(
        "icarus",
        "cxx-vpi-load",
        ["vvp", "-M", str(work), "-m", "audit_vpi_cpp", str(work / "four_state.vvp")],
        marker="VPI CXX AUDIT PASS",
    )
    check(
        "icarus",
        "negative-compile",
        [
            "iverilog",
            "-g2012",
            "-s",
            "negative",
            "-o",
            str(work / "negative.vvp"),
            fatal,
        ],
    )
    check(
        "icarus",
        "fatal-exit",
        ["vvp", str(work / "negative.vvp")],
        exit_code="nonzero",
        marker="EXPECTED AUDIT FAILURE",
    )


def compat(audit):
    check = audit.check
    write = audit.write
    # Version, plugin and solver boundaries between the pinned tools. Each
    # supported combination has a positive probe; each documented unsupported
    # combination has a probe that must fail with its recorded diagnostic.
    write("compat/counter.sv", Path(fixture("counter.sv")).read_text(encoding="utf-8"))

    def sby_config(name, tasks, engine):
        body = (
            "[tasks]\n"
            + "\n".join(tasks)
            + "\n[options]\n"
            + "\n".join(t + ": mode " + t for t in tasks)
            + "\ndepth 10\n[engines]\n"
            + engine
            + "\n[script]\nread -formal counter.sv\nprep -top counter\n[files]\ncompat/counter.sv\n"
        )
        config = "compat/" + name + ".sby"
        write(config, body)
        return config

    check(
        "compat",
        "yosys-version-and-eqy-plugin-abi",
        [
            "yosys",
            "-m",
            "/opt/eqy/share/yosys/plugins/eqy_combine.so",
            "-p",
            "help eqy_combine",
        ],
        marker="eqy_combine",
    )
    check(
        "compat",
        "sby-smtbmc-z3",
        ["sby", "-f", sby_config("z3", ["bmc", "prove"], "smtbmc z3")],
        marker="PASS",
    )
    check(
        "compat",
        "sby-smtbmc-yices",
        ["sby", "-f", sby_config("yices", ["bmc", "prove"], "smtbmc yices")],
        marker="PASS",
    )
    check(
        "compat",
        "sby-abc-pdr",
        ["sby", "-f", sby_config("pdr", ["prove"], "abc pdr")],
        marker="PASS",
    )
    check(
        "compat",
        "solver-versions",
        ["bash", "-c", "z3 --version && yices-smt2 --version"],
        marker="Yices 2.8.0",
    )
    check(
        "compat",
        "sby-boolector-unsupported",
        ["sby", "-f", sby_config("boolector", ["bmc"], "smtbmc boolector")],
        exit_code="nonzero",
        marker="SMT Solver 'boolector' not found in path",
    )
    check(
        "compat",
        "yosys-slang-plugin-unsupported",
        ["yosys", "-m", "slang", "-p", "help"],
        exit_code="nonzero",
        marker="Can't load module",
    )


def surfer(audit):
    check = audit.check
    vcd = fixture("surfer/audit.vcd")
    check("surfer", "version", ["surfer", "--version"], marker="surfer 0.7.0")
    check(
        "surfer",
        "webapp-and-server-files",
        [
            "bash",
            "-c",
            "test -s /opt/surfer/webapp/index.html && test -x /opt/surfer/serve_web.sh && surver --version",
        ],
    )
    # The Surver token is the first URL path segment; a wrong token must be rejected.
    check(
        "surfer",
        "surver-serves-vcd",
        ["bash", ROOT / "surver_status.sh", vcd, "18089", "Vcd", "check-token"],
        marker="surfer_version",
    )
    check(
        "surfer",
        "surver-short-token-rejected",
        ["surver", "--port", "18090", "--token", "short", vcd],
        exit_code="nonzero",
        marker="too short",
    )


def uvm_versions(audit):
    check = audit.check
    write = audit.write
    for version in ("1.2", "1800.2-2017", "1800.2-2020"):
        src = f"/opt/uvm/{version}/src"
        probe = write(
            "uvm_" + version + ".sv",
            """`include "uvm_macros.svh"
import uvm_pkg::*;
class version_test extends uvm_test;
  `uvm_component_utils(version_test)
  function new(string name, uvm_component parent); super.new(name,parent); endfunction
  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    `uvm_info("VERSION","UVM VERSION PASS",UVM_LOW)
    #1; phase.drop_objection(this);
  endtask
endclass
module version_top; initial run_test("version_test"); endmodule
""",
        )
        check(
            "uvm-versions",
            version,
            [
                "xezim",
                "--simulate",
                "--sv2017",
                "--error-exit",
                "-I",
                src,
                "-D",
                "UVM_NO_DPI",
                "-s",
                "version_top",
                src + "/uvm_pkg.sv",
                probe,
            ],
            marker="UVM VERSION PASS",
        )


def java(audit):
    check = audit.check
    work = audit.work
    java = fixture("java/Audit.java")
    if check("java", "javac", ["javac", "-d", work, java]):
        check("java", "java", ["java", "-cp", work, "Audit"], marker="JAVA AUDIT PASS")
