# Formal plan

| Target | Property | Method |
|---|---|---|
| amd640_ecc | Corrects any single and detects any double error, all data words | Yosys SAT (SMT solvers do not finish) |
| amd640_arbiter | One grant, only to a requester, held while requested without a timeout | induction |
| amd640_refresh | Pending count moves only for legal reasons | induction |
| amd640_decode | Window, bank, shadow, SMM and protect invariants for any register values | induction |
| amd640_dram_ctrl | One bank selected (or all for refresh), exclusive completions | induction |
| amd640_pci_initiator | FRAME#/IRDY# sequence, single completion, abort data | induction |
| amd645_ide_bm | Strobes, ownership, alignment, direction and stop | induction |
| amd645_pm | SCI/SMI need their enables; sleep only from SLP_EN | induction |
| amd645_irq_route | Reserved IRQs untouched, ISA requests preserved | induction |
| amd645_uhci | Transfer count bounds, handshake direction, stable token | induction |
| amd640_socket7 | BRDY#/BOFF# pulses, four-beat bursts, EADS# only under AHOLD | induction |

Each set has a cover run for non-vacuity. The dram_ctrl, arbiter, ide_bm and
others assume what their callers guarantee; see the assumptions in the
property files. Configuration spaces, L2, the PCI targets, the
keyboard controller and the top levels have no formal properties.
