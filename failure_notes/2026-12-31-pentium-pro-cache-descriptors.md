# Pentium Pro CPUID returned the wrong cache and TLB descriptors

## Discovery

Comparing the RTL with Intel's [Pentium Pro Family Developer's Manual,
Volume 2](https://kib.kiev.ua/x86docs/Intel/PentiumPro/242691-001.pdf),
table 11-10 and the example on pages 11-77 and 11-78, exposed a mismatch.
With EAX=2 the 256 KiB processor must return EDX=06040A42h. Replacing the
low byte with 43h describes the 512 KiB cache. The model returned
00420A06h for both. It omitted the 04h large-page data TLB descriptor
and advertised the smaller L2 on a 512 KiB package.

## Cause and fix

The package passed the capacity to the L2 array alone. The identification
logic used one constant, and the directed test repeated that same value.
The reset matrix exercised both L2 capacities without asking the guest
what cache it saw. Unicorn cannot supply a Pentium Pro cache identity.

The package now propagates its capacity through the core and system
sequencer to the MSR unit. The directed test checks the complete Intel
example. A separate ROM checks all four registers at each cache size
and only emits the final I/O success marker after the comparisons.
The revised directed test failed on the pre-fix core at instruction 23.

## Prevention

Keep the manufacturer example in the test, including byte order and
null descriptors. Run the reset matrix in the full regression. For each
new package configuration check guest-visible discovery and the physical
array configuration together. The [leaf 2 proof](../design/intel_p6/pentium_pro/scripts/prove_cpuid.sh)
also checks the complete register result independently of prior MSR state.
