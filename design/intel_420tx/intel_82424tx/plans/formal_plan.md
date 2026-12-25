# Formal plan

For any I/O traffic and memory address:

- a cacheable cycle is a DRAM read outside A0000-BFFFFh;
- a DRAM cycle is below 256 MB and in exactly the first row that covers it;
- A0000-BFFFFh reaches DRAM only with SMRAM enabled, and only in SMM or open;
- a locked SMRAM stays locked and closed;
- an I/O access is answered or forwarded, not both; only one reset is asked.
