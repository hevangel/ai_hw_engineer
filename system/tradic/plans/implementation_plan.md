# Bell Labs TRADIC

Implement the following in synchronous SystemVerilog. Expose the state through the shared panel.

J. H. Felker, [Performance of TRADIC Transistor Digital Computer](https://bitsavers.trailing-edge.com/pdf/afips/1954-12_%2306.pdf), p. 46, describes 16-digit serial words and 16 µs addition. Lines 0–17 represent one-word electric delay lines by indexing the current bit. Lines 18–30 represent toggle constants. Only maintenance can change those constants. Line 31 is reserved. Lines 32–63 hold 32 plugboard rows, selected by a five-bit counter.

Each teaching row is hexadecimal 0xFNN. F selects stop (0), load (1), add (2), subtract (3), store (4) or branch on nonzero (5). NN selects a decimal line encoded in hex or a zero-based row for a branch. Arithmetic wraps at 16 bits. A store takes one circulation. Stop and branch take one pulse. Patch rows while stopped at a word boundary.
