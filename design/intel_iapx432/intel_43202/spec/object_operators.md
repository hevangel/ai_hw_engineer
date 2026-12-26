# iAPX 432 GDP Release 3.2 object operator algorithms

Source: Intel 171860-004, chapter 10, "Object Operators" (pp.10-63 to
10-105). This file condenses each action list. The page in each heading is
the operator's description page. Fault lists are in
[`gdp_r32_object_faults.tsv`](gdp_r32_object_faults.tsv), operand
encodings are in the 43201 opcode table, and the port sub-operators are in
[spec.md](spec.md) section 6.1. The text layer was used throughout. Where
it was garbled, the page image was read instead: 10-69, 10-70 and 10-105.

Conventions:

- **Access selector (AS):** names an AD in the current environment.
- **DAI:** a domain access index.
- **Packed word (pw):** low 16 bits first.
- **Access-valid:** the AD's Valid bit is 1.
- **Rights:** "must have X rights" is checked on the AD that the operand
  names. A failure raises that operator's type rights fault, as listed in
  the fault table.

## Sub-operators [pp.10-63, 10-64]

- **Set Copied.** If the AD is access-valid, set its OD's Copied bit.
- **Level Check.** If the AD is access-valid and lacks Unchecked Copy
  Rights, raise Level Fault when its object's level is greater than the
  destination's level. A destination given by a refinement uses the base
  object's level.
- **Store AD.** Run Level Check against the destination environment. Then
  read the destination AD. If it is access-valid without Delete Rights,
  raise Destination Delete Rights Fault. Otherwise store the new AD with
  Delete Rights set.
- **Object Locking.** If the lock mode is 00, indivisibly write the mode and
  locker ID. Otherwise wait 300 machine cycles and retry. After 32 retries,
  return unsuccessful.
- **OD Allocation.** For stack allocation, take an OD from the current
  process object table. For heap allocation, take a free entry from the
  object table of the given SRO. Return an AD image with all rights and
  Delete Rights. Unchecked Copy Rights are set only when the allocation
  level is 0.
- **Segment Allocation.** Initialize the OD as a storage descriptor with the
  given type, AP and DP lengths, level and defining TDO, with Completed = 0.
  The storage block is the first rotating fit in the SRO's PSO for heap
  allocation, or the single stack block of the process PSO for stack
  allocation. Set the base to the new segment's fence. If the block is
  dirty and the rounded AP+DP length exceeds 2,304 bytes, raise Clear
  Memory Size Fault (B21). Otherwise zero the segment and set Completed.

## Branch operators [pp.10-65 to 10-67]

A target outside the instruction object raises Instruction Object
Displacement Fault.

### BR [10-65]
Branch to the branch reference: relative 10-bit or absolute 16-bit bit
displacement (43201 section on branch references).

### BR_T [10-65]
If boolean operand 1 is TRUE, branch. Its data reference is encoded before
the branch reference.

### BR_F [10-65]
As BR_T, branching on FALSE.

### BR_INDIRECT [10-66]
Short-ordinal operand 1 becomes the new IP, a bit displacement from the
base of the current instruction object.

### BR_ISEG [10-66]
Operand 1 (pw) holds the DAI of the new instruction object in the defining
domain (bits 15:0) and its bit displacement (bits 31:16). Branch there.

### BR_ISEG_WO_TRACE [10-66]
As BR_ISEG, but no trace event occurs at the end of the instruction. This
is how a trace routine resumes after trace event code 1 (spec section 5.3).

### BR_ISEG_LINK [10-67]
As BR_ISEG. First store the current DAI (bits 15:0) and the IP of the next
instruction (bits 31:16) into pw operand 2.

### BREAKPOINT [10-67]
Store the trace DAI and IP in the Trace Control Data Area. Write trace code
5, then branch to bit 64 of the trace instruction object (domain AD 1).

## Access descriptor operators [p.10-68]

### COPY_AD [10-68]
Set Copied on the source AD (AS operand 1), then Store AD into the location
named by AS operand 2.

### NULL_AD [10-68]
Store AD of a null AD into the location named by AS operand 1.

## Type and rights operators [pp.10-69 to 10-71]

### AMPLIFY_RIGHTS [10-69]
Operand 1 is a TCO with Amplify rights. Operand 2 names the AD to amplify,
which is both source and destination.

1. If the AD is not access-valid, do nothing.
2. Read the TCO. If its Type Test bit is 1:
   - raise Type Fault if the AD's object type differs from the TCO's;
   - if the Dynamic/System bit is 1, raise Type Fault unless the source
     OD's defining TDO AD equals the TCO's.
3. If the AD changed between the test and the update, raise Race Condition
   Fault.
4. Otherwise OR the TCO's Delete, Unchecked Copy, Read, Write and Type
   rights into the AD.

### RESTRICT_RIGHTS [10-70]
Ordinal operand 1 is a mask at AD bit positions: bits 3:1 type rights,
16 delete, 17 unchecked copy, 18 read, 19 write. Operand 2 names the AD.
If the AD is not access-valid or lacks Delete Rights, do nothing. Otherwise
clear every right whose mask bit is 1.

### RETRIEVE_TYPE_DEF [10-71]
Raise Source AD Validity Fault if the source is not access-valid. The
type definition AD comes from one of three places:

- the generic TDO AD in the processor object, for a generic object;
- the storage descriptor's defining TDO AD image;
- the base storage descriptor's image, for a refinement.

Set Copied on it, then Store AD into the destination.

## Refinement operators [pp.10-72 to 10-75]

### CREATE_RFN [10-72]
Operands:

- Operand 1: the SRO, with Create rights. An AS of 0 means the process
  allocation stack.
- Operand 2 (pw): the destination AS (bits 15:0) and the source AS (bits
  31:16).
- Operand 3 (dw): bit 0 is DP valid, and bits 15:1 are (AP length−1)/2,
  where 0 means no AP. Bits 31:16 are the AP offset, bits 47:32 the DP
  length−1 and bits 63:48 the DP offset.

Action:

1. Raise Source AD Validity Fault if the source is not access-valid. Set
   Copied on it.
2. If its OD is neither a storage nor a refinement descriptor, raise Object
   Descriptor Type Fault.
3. Raise Offset and Length Compatibility Fault if any of these holds:
   - the AP offset is not a multiple of 4;
   - AP offset + AP length−1 > 65,535;
   - DP valid and DP offset + DP length−1 > 65,535.
4. Raise Refinement Overflow Fault if either holds:
   - DP valid and DP offset + DP length > the source DP length;
   - AP offset + AP length > the source AP length.
5. Run OD Allocation, then Level Check of the source against the new OD.
6. Build a generic refinement descriptor with the operand lengths. For a
   storage-descriptor source, the base indices are the source AD's
   directory and segment indices and the offsets are as given. For a
   refinement source, the base indices are copied from it and the offsets
   are added to its offsets.
7. Store AD of the new AD, with the source's Read, Write and Type rights.

### CREATE_TYPED_RFN [10-74]
Operand 1 (dw) packs four ASs: the TCO, with Refine rights (bits 15:0); the
SRO (31:16); the destination (47:32); and the source (63:48). Operand 2
holds the offsets and lengths in the CREATE_RFN operand 3 layout. The
action is as CREATE_RFN, with two changes:

- after the descriptor-type check, raise Type Fault if the source type
  differs from the TCO type;
- the new refinement takes the TCO's object type.

## Object creation operators [pp.10-76, 10-77]

### CREATE_OBJ [10-76]
Operand 1 is the SRO, with Create rights; 0 means the stack. Operand 2 is
the destination AS. Operand 3 (pw) holds the DP length−1 (bits 15:0), a
has-DP bit (16) and (AP length−1)/2 (bits 31:17, where 0 means no AP).

Run OD Allocation, then Segment Allocation as generic with a null TDO
image, then Store AD.

### CREATE_TYPED_OBJ [10-77]
Operand 1 is the SRO. Operand 2 (pw) holds the TCO AS, with Create rights
(15:0), and the destination AS (31:16). Operand 3 is as for CREATE_OBJ.

1. Set Copied on the TCO's defining TDO AD.
2. Run OD Allocation, then Level Check of that TDO AD against the new OD.
3. Run Segment Allocation with the TCO's object type and defining TDO.
4. Store AD.

## Access inspection operators [pp.10-78, 10-79]

### INSPECT_AD [10-78]
Write the source AD image to ordinal operand 2.

### INSPECT_OBJ [10-78]
Operand 2 (pw) holds the destination object AS and a byte displacement.
Write a 20-byte record there: the 4-byte AD image, then the 16-byte OD
image.

### EQL_ACCESS [10-79]
TRUE if both ADs are access-valid with equal directory and segment indices,
or if both are not access-valid. Otherwise FALSE.

### MOV_TO_EDV [10-79]
Take the top 31 bits of ordinal operand 1, with bit 0 cleared, as an
embedded data value. Store AD it into the location named by AS operand 2.

### MOV_FM_EDV [10-79]
Identical to INSPECT_AD, and the same encoding (43201 ledger A2). Bit 0 of
the result is 0 for an EDV.

## Access interlock operators [p.10-80]

### LOCK_OBJ [10-80]
Run Object Locking, as a long-term software lock, on the lock at short
ordinal byte displacement operand 2 in the object named by operand 1.
Boolean operand 3 is TRUE on success.

### UNLOCK_OBJ [10-80]
If the lock mode is 10 (long-term software) and the locker ID equals the
current process ID, indivisibly clear the lock. Otherwise raise Object Lock
ID/Type Fault.

## Indivisible operators [pp.10-81, 10-82]

### INDIV_ADD_SO [10-81]
In one read-modify-write cycle, add operand 1 to operand 2 and store the
sum in operand 2. Push the old operand 2. No overflow fault; adding the 2's
complement subtracts.

### INDIV_ADD_O [10-81]
As INDIV_ADD_SO for ordinals.

### INDIV_INS_SO [10-82]
In one read-modify-write cycle, insert the right-justified field of operand
2 into operand 3 at bit-field specifier operand 1. Push the old operand 3.

### INDIV_INS_O [10-82]
As INDIV_INS_SO for ordinals.

## Context operators [pp.10-83 to 10-88]

**ENV Entry.** If the source AD is access-valid, Set Copied and read the
object's level; for a refinement, read the base object's level. If it is
not access-valid, the level is 65,535. Write the level to the matching
Entered ENV Level field of the process object. Write the AD, without Delete
Rights, into the context's environment AD (5, 6 or 7). Update the GDP's
copy of the environment.

**Context Call** [pp.10-83, 10-84]:

1. A static link AS of 4 means a null static link.
2. Set Copied on the domain AD. If the domain is a refinement, go to the
   base and add the refinement's AP offset to the instruction-object DAI.
3. Read the instruction-object AD. Without Call rights, raise Instruction
   Object Type Rights Fault.
4. Read its 8-byte header. Raise Context Parameters Size Fault if the
   context DP or AP length is below its minimum, or above the size of the
   pre-created context in the process object.
5. Increment the process Current Allocation Level.
6. Read the Context Link AD. Set the new context's AP and DP lengths from
   the header. Null its ADs from AD 14 up and zero its DP.
7. Fill the new context's AP:
   - Defining Domain (AD 3): the base domain, with Write rights and without
     Delete Rights.
   - Local Constants (AD 4): from the header's Local Constants DAI.
   - Environment 1 (AD 5): the defining domain. Environments 2 and 3: null.
   - Top of Descriptor Stack and Top of Storage Stack: copied from the
     caller.
   - Static Link: the given AD.
8. Fill the new context's DP: context status from the caller, the operand
   SP from the header's initial SP, the adjusted DAI, and IP = 64.
9. Save the caller's context status, SP, DAI and IP; the IP is that of the
   next instruction.
10. Write the new context's AD to Current Context in the process object.
    Set Entered ENV 1 Level to the defining domain's level, and Entered
    ENV 2 and 3 Levels to the maximum.
11. Switch to the new context.

### ENTER_ENV_1 [10-85]
ENV Entry of the source AD into environment 1.

### ENTER_ENV_2 [10-85]
ENV Entry into environment 2.

### ENTER_ENV_3 [10-85]
ENV Entry into environment 3.

### COPY_PRCS_GLOBALS [10-86]
Read the process globals AD, Set Copied, then Store AD into the destination.

### SET_CTXT_MODE [10-86]
Write short-ordinal operand 1 to the context status and to the GDP's
context mode. This sets the rounding and precision controls (spec section
6.2).

### ADJ_SP [10-86]
Save the SP, as it stands after operand evaluation. Add short-integer
operand 1 to it, with no overflow fault, and store the saved SP into
operand 2. A stack destination uses the new SP.

### CALL [10-87]
Operand 1 is the static link AS. Operand 2 (pw) holds the domain AS
(15:0) and the instruction-object DAI (31:16). Perform Context Call.

### CALL_THRU_DOMAIN [10-87]
Operand 2 (pw) holds the DAI of the new domain in the current domain
(15:0) and the instruction-object DAI (31:16). Perform Context Call, then
enter the new domain as environment 1.

### RET [10-88]
1. If tracing is enabled and the mode is flow, raise a trace event first.
2. Without Return rights on the Calling Context AD, raise Context Type
   Rights Fault.
3. If the Top of Storage Stack AD differs from the caller's, use the
   caller's to compute a new end address for the PSO allocation stack
   specifier, and set its Dirty bit. This frees the returning context's
   local storage.
4. If the Top of Descriptor Stack AD differs from the caller's, set the
   process object table header's Free Index from the caller's segment
   index. This frees the context's ODs.
5. Decrement Current Allocation Level. Make the calling context current and
   resume at its saved IP.

### RET_FAULT [10-88]
Perform RET, then raise Return Fault (00 0100). The returned-to context's
fault handler runs at bit 64 of its fault instruction object.

## Process communication operators [pp.10-89 to 10-100]

Enqueue/Dequeue Message, Enqueue/Dequeue/Forward Carrier, Surrogate Common,
Send Common and Receive Common are in spec section 6.1. Dequeue Message on
a delay port returns nothing while the head entry's deadline is positive.
Forward Carrier works as follows:

- If the carrier's Second Port AD is null, unlock the carrier and stop.
- Otherwise make the second port current and null the Second Port slot.
- Take the Second Message and Second Port Queuing Value, and perform Send
  Common.

### SEND [10-93]
Operand 1 is the port, with Send rights. Operand 2 is the message.

1. Use the process carrier with queuing value 0.
2. Clear First Port Done and Null Surrogate Destination.
3. Raise Level Fault if the message level is below the port level.
4. Perform Send Common. If First Port Done is 0, suspend the process and
   redispatch.

### RECEIVE [10-94]
Operand 1 is the port, with Receive rights. Clear both bits, then perform
Receive Common. On success, write the message to the context's
Interprocess Message AD (13). Otherwise set Waiting for Message, suspend
and redispatch.

### COND_SEND [10-95]
As SEND, but never blocks. The boolean in the low byte of operand 3 gets
the result; the high byte is unchanged.

### COND_RECEIVE [10-96]
As RECEIVE, but never blocks. The low byte of operand 2 gets the result
(ledger B19).

### SUR_SEND [10-97]
Operands 1 and 2 are the port and message. Operand 3 (pw) holds the second
port, with Send rights (15:0), and the surrogate carrier, with Surrogate
rights (31:16).

1. Perform Surrogate Common. Use the carrier's Second Queuing Value.
2. Raise Level Fault if the message level is below the port level.
3. Perform Send Common.
4. If First Port Done is 1 and Null Surrogate Destination is 0, Forward
   Carrier.

### SUR_RECEIVE [10-98]
Operand 1 is the port. Operand 2 (pw) holds the second port and the
surrogate carrier. Perform Surrogate Common and Receive Common. On success,
Forward Carrier.

### DELAY_PRCS [10-99]
Short-integer operand 1 is a positive delay in system time units. Use the
process carrier.

- In Normal dispatching mode: save the Second Port AD into Save Port, null
  Second Port, use the processor's delay port, and use operand 1 as the
  deadline.
- Otherwise: use the second port, null it, and use its queuing value.

Then take the Second Message, perform Send Common, suspend and redispatch.

### SEND_PRCS [10-100]
Operand 1 is the port, with Send Process rights. Use the process carrier.

1. Null Second Port. Set First Port Done and Null Surrogate Destination.
2. Use the Second Port Queuing Value and the Second Message.
3. Perform Send Common, then suspend and redispatch.

### SET_PRCS_MODE [10-100]
Operand 1 must equal the current process object AD; otherwise raise Process
Object Access Mismatch Fault. Store short-ordinal operand 2 as the process
status, keeping the old Unbound, Process Faulted and Trace Enable bits.
Update the GDP. This sets the inexact control and trace mode.

### READ_PRCS_CLOCK [10-101]
Ordinal operand 1 gets the 32-bit process clock plus the time used in the
current service period.

## Processor communication operators [pp.10-102, 10-103]

### SEND_PSOR [10-102]
Operand 1 is the PCO, with Send IPC rights. Operand 2 is the message code.
Operand 3 is a boolean result.

1. Perform Object Locking on the PCO. On failure, the result is FALSE.
2. If the Response Count is not 0, unlock and return FALSE.
3. Otherwise set Response Count to Processor Count and copy the code into
   the PCO.
4. Write the PCO's processor ID to IPC register address 2 in the
   interconnect space. Return TRUE and unlock.

### READ_PSOR_STATUS [10-103]
Operand 1 (pw) gets the processor status (15:0) and the processor's system
clock (31:16).

## Interconnect operators [p.10-104]

### MOV_TO_ICT [10-104]
Write short-ordinal operand 3 to the interconnect register at even byte
displacement operand 2 in the object named by operand 1.

### MOV_FM_ICT [10-104]
Read that register into short-ordinal operand 3.

## Block move [p.10-105]

### BLK_MOV [10-105]
Operands:

- Operand 1 (pw): the destination AS and displacement.
- Operand 2 (pw): the source AS and displacement.
- Operand 3: the byte count − 1.

The region is (operand 3 + 1) bytes, rounded up to a multiple of 8. This
execution moves (region mod 2,048) bytes, from the top of the region
downwards in 8-byte units. Neither address needs to be aligned. Software
loops for the rest. See ledger B20 for the manual's example and B56 for a
region that is a multiple of 2,048.
