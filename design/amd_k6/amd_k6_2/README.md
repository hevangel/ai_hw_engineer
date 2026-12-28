# AMD-K6-2 (Model 8)

The K6-2 was launched on 28 May 1998
([AMD at Hot Chips 10](https://old.hotchips.org/wp-content/uploads/hc_archives/hc10/3_Tue/HC10.S10/HC10.10.3.pdf);
[*Microprocessor Report*, 1 June 1998](https://www.cecs.uci.edu/~papers/mpr/MPR/19980601/120706.pdf)).
It is the K6 for a faster bus of 100 MHz ("Super7") with one new idea: 3DNow!, 21 instructions that work on two
single-precision numbers in one MMX register. Two of them per clock give up to four floating-point results
([*Microprocessor Report* on 3DNow!](https://www.cecs.uci.edu/~papers/mpr/MPR/19980601/120707.pdf)). It matters because
it brought floating-point SIMD to x86 before Intel did: the same article still calls Intel's answer, Katmai,
forthcoming. IDT and Cyrix agreed to use the same instructions.

It is built here from the [K6](../amd_k6/README.md): the cores share their files, and the parameter `GEN` chooses the processor.
Both kinds of Model 8 exist: steppings 0 to 7, and 8 to F with write merging, uncacheable ranges, page flushing and
global pages.

- [Specification](spec/spec.md): sources, differences from the K6, 3DNow! arithmetic, assumptions
- [Implementation plan](plans/implementation_plan.md), with what `GEN` changes in the shared files
- [Test plan](plans/testplan.md) and [formal plan](plans/formal_plan.md)
- [Report](report/final_report.md): results, errors found, limits

| Folder | Content |
| --- | --- |
| [`src`](src/) | What only the K6-2 has: top `k6_2.sv`, 3DNow! ALU, multiplier and reciprocal table, both multimedia units, write merge buffer, boundary scan order |
| [`../amd_k6/src`](../amd_k6/src/) | The shared core |
| [`tb`](tb/) | The 3DNow! oracle, the tracer that runs 3DNow! programs on a host without 3DNow!, rules for what is new, the data sheet's opcode tables |
| [`tools`](tools/) | Generator of the reciprocal table |

```sh
design/amd_k6/amd_k6_2/scripts/run_all.sh
```

This needs what the K6 needs: Verilator, Python, QEMU, a compiler for 32-bit programs, and a Yosys with `read_slang`, on an x86 host.
The host need not know 3DNow!.
