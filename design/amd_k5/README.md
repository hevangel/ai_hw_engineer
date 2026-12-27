# AMD K5 family

The K5 (March 1996) is AMD's first x86 processor of its own design: four-way
superscalar, out of order, on Intel's Pentium bus and socket.
[Microprocessor Report 10-4, 25 March 1996](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/100401.pdf)

AMD sold it under several names. "K5" was the project and later the product
name, "SSA/5" and "5K86" marked the first parts. AMD's data sheet and
developer guides separate the parts by CPUID model:

| CPUID model | Parts | Core / bus MHz | Source |
| --- | --- | --- | --- |
| 0 (SSA/5, 5K86-P75 and P90) | PR75, PR90, PR100 | 75/50, 90/60, 100/66 | [Data sheet 18522F](https://www.ardent-tool.com/CPU/docs/AMD/K5/18522f.pdf) |
| 1 | PR120, PR133 | 90/60, 100/66 | Data sheet 18522F |
| 2 | PR166 | 116.7/66 | Data sheet 18522F |
| 3 | PR200 | 133/66 | [Software guide 20007E](https://www.ardent-tool.com/CPU/docs/AMD/K5/20007e.pdf) and developer guide 21062E; not in the data sheet |

| Member folder | Scope |
| --- | --- |
| [amd_k5](amd_k5/) | One RTL for Models 0 to 3, chosen by a parameter |

The models share one folder because the documents describe one architecture
with a short list of differences; the
[specification](amd_k5/spec/spec.md) has that list. Developer guide 21062E also
names a PR150 (105/60 MHz, Model 1) that the data sheet does not offer. The
486-class [Am5x86](../amd_am5x86/) and the later K6 are different families.

[Family tracker #388](https://github.com/hevangel/ai_hw_engineer/issues/388)
