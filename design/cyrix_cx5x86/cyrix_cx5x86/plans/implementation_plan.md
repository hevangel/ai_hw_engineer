# Implementation plan

1. Extend the 486 pipeline behind a `CX5X86` parameter: second address stage,
   predicted next address, and the missing instructions.
2. Add the branch target buffer, return stack and 48-byte instruction buffer.
3. Let loads pass posted stores in the write buffer, with forwarding.
4. Add the unified write-back cache and the configuration registers.
5. Verify each block, then boot Linux on the whole device.

The parameter defaults to off, so the Intel 486 models keep their behaviour.
