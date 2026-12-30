# Intel 82423TX data path unit: specification

The 32-bit data paths of the 420TX between the Intel486, main memory and PCI.
The [82424TX](../../intel_82424tx/) supplies the addresses and drives the
control pins.

## Sources and what they give

Intel, *Peripheral Components*, 1994, has a one-page summary of the part
(order 290472) with its features and pin diagram
([bibliography](../../references.md)). The full data sheet was not located.

- **From Intel:** the pin names; two four-dword buffers posting processor
  writes to memory and to PCI; concurrent host and PCI operation; burst reads
  of memory from either side; byte parity on the host and memory buses, with
  optional generation or checking for processor writes, checking of memory
  reads, generation for PCI writes to memory, and a way to force bad parity.
- **Assumed:** everything about how the control pins are used, the buffering
  of PCI-side traffic, parity polarity and timing. All of it is below.

## Assumed protocol

ASSUMPTION: the CDC's nine control pins are three groups of strobe, partner
and direction. A strobe is sampled on the rising clock edge and moves one
dword per clock while low. This is this project's design, not Intel's.

| Group | Partner select | Direction |
|---|---|---|
| Host: HSTB# | HM/P#: 1 memory, 0 PCI | HW/R#: 1 the processor writes, 0 it reads |
| Memory: MSTB# | MH/P#: 1 the host's data, 0 PCI's | MR/W#: 1 read, 0 write |
| PCI: PSTB# | PM/H#: 1 a master uses memory, 0 the processor uses PCI | PW/R#: 1 a PCI write, 0 a PCI read |

A PCI data transfers at an edge with IRDY#, TRDY# and DEVSEL# low.

| Path | Behaviour |
|---|---|
| Processor writes memory | HSTB# pushes HD into the memory post buffer. MR/W# low drives its head on MD; MSTB# removes it at the edge |
| Processor writes PCI | HSTB# pushes HD into the PCI post buffer. PSTB# drives its head on AD; it is removed when the data transfers |
| Given-up PCI write | PSTB# low with IRDY# high, in a processor write, removes the head without a transfer (after a master or target abort) |
| Processor reads memory | MSTB# with MR/W# high takes MD into a register; HSTB# with HW/R# low drives it on HD |
| Processor reads PCI | PSTB# takes AD into a register when the data transfers; HSTB# drives it on HD |
| PCI master writes memory | PSTB# pushes AD into a four-dword buffer, with or without TRDY# (a write that is not posted is taken before it); MR/W# low with MH/P# low drives its head on MD; MSTB# removes it |
| PCI master reads memory | MSTB# with MH/P# low pushes MD into a four-dword buffer; PSTB# drives its head on AD; it is removed when the data transfers |

- A push into a full buffer and a pop from an empty one are ignored. The CDC
  keeps count; the chip reports nothing about its buffers.
- The PCI read buffer is emptied whenever PM/H# is low, so data fetched ahead
  for a master that stopped early is not left over.
- HD, MD and AD are driven only as above: HD while HSTB# and HW/R# are low,
  MD while MR/W# is low, AD while PSTB# is low in a processor write or a
  master's read.
- Bytes are not merged or masked here: byte enables are the CDC's CAS and
  C/BE# pins.

## Parity

ASSUMPTION: even parity, one bit per byte, as the Intel486 uses on DP[3:0].

- PMODE 0: memory parity is generated from the data. PMODE 1: the processor's
  HDP is stored with the data and checked when it is written.
- Data from PCI gets generated parity.
- Memory reads are checked. MDP is passed to HDP as read, so bad parity
  reaches the processor. Parity for PCI reads is generated.
- DPUPE# is low for the clock after a failed check.
- FPE inverts MDP while the chip writes memory.
- PCIDP is the parity of AD[31:0], driven or received, for the CDC to fold
  into PAR.

## Reset

RST# empties the buffers. It is synchronous here.

## Not modelled

Output delays, the 160-pin package and test modes.
