# Memory accesses of the GDP

The Release 3.2 manual does not give the length and order of the accesses that an instruction makes. This file fixes them for this project. Everything here is an ASSUMPTION (ledger B29) unless a page of 171860-004 is named. The rules are chosen so that a program on one processor cannot tell the difference. Section 4 lists what another processor can see.

## 1. Lengths

| Access | Length in bytes |
| --- | --- |
| Data operand | One access of the operand's length: 1, 2, 4, 8 or 10 |
| Instruction fetch | 4, at an even address; fewer at the end of the object |
| Access descriptor | 4 |
| Object descriptor | 8 + 8 |
| Object lock, descriptor status bits | Read-modify-write of 2 |
| INDIVISIBLY ADD and INSERT | Read-modify-write of the operand's length, 2 or 4 |
| BLOCK MOVE | 8, from high to low addresses [p.10-105] |
| Fields of system objects | The length of the field |

The memory system keeps every access of 2 bytes or more whole [data sheet 171873-001].

## 2. Order within an instruction

1. Operands in the order of the 43201 specification, section 3.5.
2. All checks that can be made come before the first store.
3. Accessed is set before the first access to an object, Altered before the first write. The 43202 leaves out the write when both bits are already known to be set. An operand is marked when its address is formed, so an instruction that faults later can leave a bit set. The write is a read-modify-write that only adds bits.
   Object tables are marked when they enter the table cache (B33).
4. Copied is set before the AD is stored. It can therefore be set although the operator then faults. That does no harm: the garbage collector only keeps an object longer.
5. Under an object lock: lock, reads, writes, unlock.
6. The result is stored last. For BR_ISEG_LINK that is the link, after the process status.
   CALL: length of the new context, its access part and data part cleared, its fields, the caller's fields, then the process (level, context AD, environment levels). RETURN: storage stack under its lock, Free Index of the object table, then the process.
7. Fault: the handler's checks, processor status, context AD, the fault data area from low to high addresses in fields of 2 bytes and items of 10, the Faulted Context AD, the process status. Trace event: the checks, then DAI, IP and code in the context, then the process status. The process status is written only if it changes.

AMPLIFY RIGHTS changes the AD with a read-modify-write and stores the old value back if another processor changed it after the checks [p.10-69].

Fields held in the context cache go to memory only at a CALL, at a suspension, or when the top-of-stack register is spilled.

## 3. Special cases

- **Instruction fetch.** The processor fetches ahead, but never beyond the end of the instruction object. The fault is raised only when the decoder needs the missing bits. The original always reads 4 bytes and can fault on bits that no instruction uses, so software must leave 4 spare bytes at the end [pp.2-4, 7-2, 9-49]. Software that does so sees no difference. Code that changes itself is seen only after a branch.
- **Locks.** Each try is a read-modify-write. If the lock is taken, the old value is written back. The next try follows after 300 clocks, at most 32 times [p.10-63].
- **Between the two halves of a read-modify-write** the processor makes no other access. If the second half cannot be done, the old value is written back.
- **SEND TO PROCESSOR** writes the message code and the counts before it writes the message register.

## 4. What another processor or an Interface Processor can see

| Effect | Why this order |
| --- | --- |
| Object locks | Changes under the lock are complete before the unlock |
| INDIVISIBLY operators | One read-modify-write |
| Processor communication object | The receiver finds the code and counts when the message arrives |
| Copied bit | A collector that finds the new AD finds the bit set |
| Accessed and Altered bits | Never missing after an access. They can be set although the instruction then faults |
| Wake-up of an idle processor | The process is bound before the message is sent |
| Order of two ordinary stores in different instructions | Program order. The manual does not promise it |

## 5. What a comparison with AdaPX must leave out

- Accessed and Altered bits: AdaPX does not set them.
- The context cache fields in memory, which AdaPX writes after every instruction.
- Fields of the context fault data area that the manual leaves undefined (B42, B45). The others are compared.
- An environment AD that a program overwrites (B50), and trace code 1 or 2 before a RETURN (B51).
- Free space and links in a message queue: AdaPX uses 6-byte entries, the manual 8 (B9).
