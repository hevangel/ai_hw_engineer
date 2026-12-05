# Cache array test plan

Check reset and flush, all 128 sets and four ways, every word offset, conflicting tags, replacement isolation, refresh of resident lines, partial and empty store masks, store miss, and line invalidation including an address within the line. Check command priority with coincident inputs. Expected values come from the written line, with independent byte-by-byte construction of store results.

Full CPU qualification requires historical software and an independent execution and bus oracle. Cache array tests do not exercise those paths.
