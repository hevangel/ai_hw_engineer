# Parallel DOS/16M work for issue #414

Start each job in a separate worktree or clone from the same commit of
`design/pentium-p5`. Run commands under `design/intel_pentium/p5`.
Use the README for dependencies. Each worktree needs its own ignored
`work/` directory. Keep ROMs, disk images and guest traces out of Git.
Submit each change on its own branch with test results and any remaining
unsupported cases.

## Sol — word shifts in the P5 execution path

Integrated from PR #456. Run `tb/run_word_shifts.sh` for the standalone regression.

The original RTL stopped at 182B:27A4, physical 1AA54h. The bytes
`D1 FA D1 D8 E2 FA` implement SAR DX,1 followed by RCR AX,1 and LOOP.
Implement D1 /7 for word registers using the existing immediate SAR
datapath. Check sign extension, outgoing carry, cleared overflow and
defined result flags. Exercise the carry chain on positive and negative
DX:AX values, including an odd high word. Compare against Unicorn or
independently computed vectors and Intel 241430-004.

Own `src/p5_decode.sv`, `src/p5_scalar.sv` and new shift tests.
Run the decoder formal checks and the firmware suite without the optional
disk. Coordinate the disk stop change with integration since passing the
old stop will deliberately invalidate its assertion. Leave the disk oracle
and system bench to the other jobs.

## Luna — protected interrupt reference model

Integrated from PR #457. Run `python3 -m unittest discover -s tb -p test_protected_interrupt.py` for the standalone regression. The scalar suite also checks the RTL round trip in `cross_gate`.

An exploratory Unicorn run reached physical 1C9EAh at 0018:272A
after 1,501,867 instructions. This is ahead of the verified RTL.
INT 21h fetched IDT dwords 00700C9Eh and 00008E00h from 160F8h
and 160FCh. The gate selects 0070:0C9E. The protected interrupt hook
originally required the target selector to equal the current CS.

Own `tb/oracle.py` and new Python tests. Implement and test a same-CPL
32-bit interrupt gate to a different 16-bit code segment with an
independent synthetic GDT, IDT and nonzero stack base. Check the target
descriptor, cached base, saved EFLAGS/CS/return IP, IF clearing and
IRETD back to the caller. Keep invalid selectors and privilege changes
explicitly unsupported. Preserve the existing disk stop and default
trace format. Test without requiring the DOS image. Document how to run
the synthetic test and why each expected bus transaction occurs.

## Integration

Own `tb/tb_scalar.sv`, disk checkpoints and the final reports. Merge
the independent tests first. Extend the disk trace to the next actual
unsupported instruction, keeping the earlier shift, LDT and memory-clear
checks. Coordinate any later RTL gate changes after the shift branch
merges. Run `scripts/run_all.sh` with the external media and report
the exact stop, transfer counts and regressions.
