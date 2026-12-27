# Ferranti Atlas · 1962

[Issue 522](https://github.com/hevangel/ai_engineer/issues/522) · [Starting reference](https://www.curation.cs.manchester.ac.uk/atlas/)

One-level storage with automatic page transfers. Manchester needed to run calculations larger than the available core memory. Atlas made the drum and core appear to be one store. Page transfers became a system responsibility.

B-line subset with two core frames, four drum pages and alternating replacement. Control transfers use listing word numbers. Stop is direct. Floating point, supervisor and general extracodes remain unimplemented.

## Execution model

The [Chilton example](https://www.chilton-computing.org.uk/acl/technology/atlas/p007.htm) uses orders 0–4 followed by stop 1117. The panel inserts three memory orders before stop. Fields are function (10 bits, octal), Ba (7), Bm (7), N (24). B0 reads zero and B127 represents the next order. B121/122/124/127 set, subtract, add or mask using N + Bm modulo 2²⁴. B215 assigns N if Bm is nonzero.

Following [Edinburgh HASE](https://www.icsa.inf.ed.ac.uk/research/groups/hase/models/atlas/), B101/102/104/113 use eighth-word addresses. This model uses aligned words and the low 24 bits for B-line data. Stores preserve the upper half and write through. Fetch and data misses retry after 512 copies. A deposit invalidates both frames. Unsupported functions and invalid addresses fault.
