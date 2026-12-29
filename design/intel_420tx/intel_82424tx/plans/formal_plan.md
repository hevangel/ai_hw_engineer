# Formal plan

Core, for any I/O traffic and memory address:

- a cacheable cycle is a DRAM read outside A0000-BFFFFh;
- a DRAM cycle is below 256 MB and in exactly the first row that covers it;
- A0000-BFFFFh reaches DRAM only with SMRAM enabled, and only in SMM or open;
- a locked SMRAM stays locked and closed;
- an I/O access is answered or forwarded, not both; only one reset is asked.

Bus interface, for any pins (the CPU is not constrained):

- BRDY# is one clock; a new address is taken only between transfers;
- a DRAM or PCI request is held unchanged until done, and never both;
- a DRAM request comes only from a memory cycle, with all bytes for a fill;
- KEN# only on memory reads; register writes only in I/O write cycles.

PCI master, for any bus behaviour:

- a transaction starts only when granted on an idle bus;
- bursts only on writes; FRAME# goes off only with IRDY# on; AD released for
  read data; IRDY# driven high before release;
- parity matches what was driven; one done per request.

DRAM controller, with a shortened refresh interval:

- one row strobed at a time except in refresh, and the open page is that row;
- RAS# precharge and pulse minimums; CAS# only on an open row or ahead of a
  refresh; WE# and data only around CAS#;
- a due refresh is served within 24 clocks.

PCI target, for any pins and any DRAM and snoop timing:

- DEVSEL# only for an address the decoder sends to DRAM; TRDY# only with it;
- AD driven only for read data, held with TRDY# until taken;
- buffered bytes leave only when the line is invalidated; no read is answered
  while any are held; the buffer is not filled while it empties;
- a DRAM request is held unchanged until done.

On the processor bus, EADS# comes only with the address driven, a clock after
AHOLD. The DRAM arbiter has no proof of its own.

CPU to memory buffer, for one arbitrary dword and any traffic: DRAM plus the
queued writes always equals what the processor wrote, and a read returns it.
The CPU to PCI buffer has no proof of its own.

Second level cache, for one arbitrary dword, any size and policy, from an
invalid cache: every processor or PCI read of it returns the value last
written. Invariants tie the tag, valid, dirty and data bits to DRAM through
fills, write-backs and flushes, and a PCI master never writes the data SRAMs.
Not proved: that a flush ends.

The two data proofs model what is outside the block: HD and the SRAMs for the
cache, and the 82423TX's memory post buffer for the posting buffer.

BOFF#: on the processor bus, no BRDY# from BOFF# to the rerun, no DRAM request
and nothing decoded from the floated bus; in the cache, BOFF# only for a PCI
write back, from the clock before the SRAMs drive HD.
