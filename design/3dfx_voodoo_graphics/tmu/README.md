# 3dfx SST-1 Texture Mapping Unit

The TMU provided perspective-correct filtered textures on the original
[1996 Voodoo Graphics](https://fabiensanglard.net/3dfx_sst1/) PCI accelerator.
This model targets revision 1 in the [3dfx SST-1 revision table](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/incsrc/sst.h#L745-L754).
It shares the color equation with the [FBI](../fbi/) and uses a separate
2 MiB memory interface.

Run `./scripts/run_all.sh` here with Verilator, a C++ compiler, make,
Yosys, SymbiYosys and Z3 on PATH. Outputs go under ignored `work/`.

* [Register and memory contract](spec/spec.md)
* [Implementation](plans/implementation_plan.md), [simulation](plans/testplan.md) and [formal](plans/formal_plan.md) plans
* [Verification results and limitations](report/final_report.md)
