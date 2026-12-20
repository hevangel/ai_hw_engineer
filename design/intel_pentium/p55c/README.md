# P55C research

[Issue #416](https://github.com/hevangel/ai_hw_engineer/issues/416) ·
[Member ledger and Intel sources](../README.md)

For SL27J, first specify the additional fetch stage, four prefetch buffers,
16 KiB four-way code and data caches, and the four shared write buffers.
Then check the 57 MMX instructions, x87 register aliasing and EMMS against
an independent ISA oracle. Verify the 1/3 bus/core selection and split
supply pin contract separately. No RTL or verification yet.
