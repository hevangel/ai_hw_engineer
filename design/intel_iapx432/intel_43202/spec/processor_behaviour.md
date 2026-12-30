# Processor behaviour outside single instructions (GDP Release 3.2)

Condensed from 171860-004 chapters 3 to 7. It covers what the GDP does
between instructions or as part of every instruction. Object operators are
in [object_operators.md](object_operators.md). Ledger numbers (A, B, C, D)
refer to section 7 of the 43201 and 43202 specifications.
Page images checked: 4-5, 5-11, 6-5, 6-6, 6-8, 7-5, 9-39 and 10-64. The
rest is from the text layer.

## 1. Address generation [pp.3-6 to 3-12, 7-27 to 7-28]

A logical address is a 16-bit access selector and a 16-bit operand offset.

1. Look up the access selector in the **data object cache**. On a hit, use
   the cached 24-bit base address.
2. On a miss, read the AD at (access index × 4) in the access part of the
   environment given by the low 2 bits of the selector.
3. Look up AD.directory_index in the **object table cache**. On a miss, read
   the object table's OD from the object table directory and load the cache.
4. Read the OD at (AD.segment_index × 16) in that object table and load the
   data object cache.
5. Add the operand offset to the base. The result is a 24-bit address.

An indirect access selector, base or index is itself a memory operand, so
steps 1 to 5 recurse for it. Type, rights and length checks are part of the
path but are left out of the manual's algorithm.

A **refinement descriptor** holds the object index of its base object in
place of a physical address, plus the offsets and lengths of the visible
access and data parts [p.3-11]. The translation must therefore continue
through the base object's own descriptor.

**Interconnect objects** have no access part, are 16-bit aligned and have
even lengths. Only MOVE TO INTERCONNECT and MOVE FROM INTERCONNECT may
access them. Any other read or write faults, and so do those two on an
object that is not an interconnect object [p.3-12].

The GDP sets an OD's Accessed bit when the object is read or written, and
its Altered bit when it is written [pp.4-9, 4-10]. It sets the Copied bit
when an AD for the object is copied, for the parallel garbage collector
[p.4-6].

## 2. Instruction cycle [pp.7-26 to 7-29]

Decode the class (operand count and lengths), then form operand addresses
and fetch the sources, then decode the operator, execute it and store the
result. The instruction pointer then advances by the instruction's length in
bits. The GDP fetches 32 bits at a time, ahead of and independent of
execution. Operand order and the stack are in the 43201 specification,
section 3.5.

Between instructions the GDP checks for three events [p.6-7]:

- **An IPC**, through the local PCO, or the global PCO if global IPCs are
  accepted. It is executed and acknowledged. Execution then resumes unless
  the IPC changed the mode or suspended the process.
- **Process timeout.** See section 5.
- **A trace event.** See section 5.3 of the 43202 specification.

The manual says the order of these checks is not defined, so software
cannot depend on it. The RTL may choose any fixed order (D3).

## 3. Caches [pp.6-1 to 6-5]

| Cache | Contents | Replacement |
| --- | --- | --- |
| Data object | OD addressing data for recently used objects, never operand data | associative, LRU |
| Object table | OD addressing data for recently used object tables | associative, LRU |
| Context | ENV 0 to 3 ADs, context status, SP, instruction object DAI, IP, top stack double-byte | one context |
| Process | fields of the current process, not listed. Period Count is guaranteed **not** cached | one process |
| Processor | fields of the processor object, not listed, plus the object table directory's address | one processor |

Entry counts are not given. The caches are architecturally visible, because
memory can be stale until a flush:

- All context-cache fields except the ENV 0 AD can differ from memory while
  the context runs.
- The top-of-stack register is filled by a double-byte push. A double-byte
  already there is first written to memory. ADJUST STACK POINTER also writes
  it to memory.
- **Call** writes the caller's fields back, then loads the new context. ENV
  2 and 3 are null, the context status is inherited and the top-of-stack
  register is empty.
- **Return** writes nothing back. It reloads every field from the caller, so
  status changes in the callee are lost. The top-of-stack register is empty.
- **Suspending** a process writes back the process and context caches.
  **Dispatching** one loads them. The data object and object table caches
  are not specially affected.

### 3.1 Rules of this project (ledger B29, B30, B33)

ASSUMPTION where no page is named.

| Cache | Entry found by | Entries | Dropped when |
| --- | --- | --- | --- |
| Data object | Object: directory index and segment index of the AD | Parameter, default 8 | A message that flushes it; the microprogram, when this processor creates, frees or changes a descriptor; replacement |
| Object table | Directory index | Parameter, default 4 | A message that flushes it; replacement |
| Context | - | 1 | CALL, RETURN, suspension or a message that flushes it |
| Process | - | 1 | Suspension or a message that flushes it |
| Processor | - | 1 | A message that flushes it |

- [`gdp_r32_ipcs.tsv`](gdp_r32_ipcs.tsv) names the caches that each message
  flushes. For the four mode messages the manual gives no extent; all five
  caches are flushed.
- Only valid descriptors enter a cache. An entry of the data object cache
  serves data operands: address and length of the data part, address of the
  descriptor, and whether Accessed and Altered are already set. Rights are
  not held; they come from the AD. Object operators read the descriptor from
  memory, because they also need its type, level and access part.
  Interconnect objects are not cached.
- A flush empties a whole cache. There is no way to drop a single entry.
- The AD is read from memory at every reference. A changed AD therefore acts
  at once, and only changes to descriptors need a message.
- RETURN frees the stack objects of the context and flushes the data object
  cache.
- Only what the manual calls cached is kept in the process and processor
  caches. Period Count and all other fields are read from memory.
- Tests must also pass with 1 entry per cache, because software may not
  depend on an entry staying.

Software that changes an OD must broadcast the matching requalify message
and wait for every processor to acknowledge it.

## 4. Interprocessor messages [pp.6-5, 6-6]

[`gdp_r32_ipcs.tsv`](gdp_r32_ipcs.tsv) lists all 15 messages with the caches
each one flushes. A flush follows the arrows of Figure 6-1: processor to
process and object table, process to context, and context and object table
to data object. `scripts/check_ipcs.py` recomputes each flush set from those
arrows and checks the mode codes against the processor status word.

The manual says REQUALIFY PROCESS does not work correctly on current GDPs if
they are allowed to go idle [p.6-5]. See B25.

## 5. Process scheduling [pp.5-10, 5-11, 6-7]

- Dispatching is **non-preemptive**. A process runs until it blocks or its
  service period ends, even if a higher-priority process arrives.
- Ready processes wait at a dispatching port, carried by their process
  carriers. A GDP receives them with its processor carrier. At an empty port
  the GDP idles until a Wakeup IPC arrives.
- The message queue is ordered by priority (65,535 is highest), then by
  deadline, then FIFO. The deadline key is (time waited − deadline field),
  largest first. The field ranges from 0 to 2^14 − 1.
- When the port is full, carriers wait in the FIFO carrier queue. They are
  ordered by priority and deadline only on entering the message queue.
- One system time unit is one PCLK event: 256 µs in 432/600 systems.
- **On timeout**, if Period Count is all ones the process returns to its
  dispatching port. If it is 0 the process goes to its scheduling port.
  Otherwise it is decremented and the process returns to its dispatching
  port. The processor then redispatches. This gives (count + 1) periods and
  is an ASSUMPTION (B22).
- The count is read from memory at timeout, so software can write 0 to make
  a running process report at the end of its current period.
- A process that blocks is forwarded to its dispatching port once its
  operation completes. For a receive, the GDP that dispatches it copies the
  message AD from the process carrier to the context and nulls it in the
  carrier [p.5-7].

## 6. Dispatching modes [pp.6-7, 6-8]

Each mode has its own processor carrier and dispatching port in the
processor object.

| Mode | Entered by |
| --- | --- |
| Normal | initialization, or IPC 11 |
| Alarm | ALARM pin, or IPC 12 |
| Reconfiguration | IPC 13 |
| Diagnostic | processor-level fault, master/checker error (HERR is also asserted), or IPC 14 |

On a mode change the GDP stops the current process and flushes caches, but
does not redispatch that process, which stays bound to the old mode's
carrier. Then:

1. If the new processor carrier is bound to a process, execute it.
2. Otherwise, if the carrier is queued at an empty dispatching port, idle.
3. Otherwise, redispatch at the new dispatching port.

## 7. Initialization [pp.6-8, 9-13, 9-31]

Triggered by the INIT pin or a Reset Processor IPC:

1. Read the 8-bit processor ID from interconnect address 0. See B23 for
   when this happens.
2. Take the initial object table directory at physical address 8 (B24).
3. Read directory entry 1, the processor object table's OD.
4. Use the processor ID as the index of the processor object's OD there.
5. Check that the object has the processor type. Other checks are allowed.
6. Wait. No process runs and no carrier is queued until a START IPC.

Faults possible here are the Initialization group in
`gdp_r32_object_faults.tsv` [p.12-30].

## 8. Storage lifetimes [pp.4-4 to 4-8]

- Each process has one **stack SRO**, held in the process object and chosen
  by access selector 0 in the create operators. RETURN deallocates the
  objects the returning context created from it.
- **Heap SRO** objects are reclaimed by software. The GDP takes no part
  beyond setting the Copied bit.
- For a local heap, software removes Return Rights from the Calling Context
  AD. RETURN then faults and the operating system reclaims the heap [p.4-7].
- New objects are cleared up to a size limit that the manual states in two
  ways (B21).
