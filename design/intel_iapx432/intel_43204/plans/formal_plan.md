# Formal Plan: intel_43204

**Status: stages 1 and 2 (address map, registers, arbiter) proved. The properties of stages 3 to 7 are not written; simulation alone covers those blocks.** Each property set gets a cover task that shows its cases can be reached.

| Property | Block | Stage |
| --- | --- | --- |
| Every byte of an access belongs to exactly one bus, for all addresses, lengths and masks | Access map | 1 |
| Address reordering loses nothing: two addresses never become one | Access map | 1 |
| Reserved bits read zero; module and bus ID change only in INIT | Registers | 1 |
| The bus state changes only by hardware or by a write to State. The BIU has no enable bit for such writes (J31) | Registers | 1 |
| Two arbiters with different logical IDs never both take a grant, from any common history | Arbiter | 2 |
| Requests of an earlier slot are granted before those of a later one; every request is granted in bounded time | Arbiter | 2 |
| ACD is driven only in a read's data cycles; a cancelled access leaves no request | Processor bus | 3 |
| Every processor access ends exactly once, with data or an error | Processor bus | 3 |
| The BIU never drives the memory bus together with another node, if the others follow US 4,480,307 | Bus | 4 |
| Requests start only with the grant at the head of the queue and room in the pipeline | Bus | 4 |
| All RMW queues agree on whose turn it is, for three BIUs | Bus | 4 |
| The two halves of an access never drive the same byte of ACD | Processor bus | 5 |
| After an error report each access is repeated or cancelled, never both and never lost; the half already done is not locked again | Bus, errors | 6 |
| Every bus event leads from a legal state to a legal one, with SPARE too | Bus switch | 6 |
| Two married BIUs with the same inputs never drive together | Bus | 7 |

Proofs use induction where possible, with `smtbmc` and z3 as for the 43205. A property that only passes to a limited depth is reported as such.

Two arbiters are enough for the first arbiter property because it concerns pairs. The shared request lines are then a free input that must be active whenever one of the two requests.

The pad logic uses two clocks and is left to simulation, as in the 43205.
