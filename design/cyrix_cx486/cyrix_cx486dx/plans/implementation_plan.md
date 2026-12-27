# Cx486DX implementation plan

1. Wrap the 486 reference with Cyrix reset identity values.
2. Intercept byte I/O at ports 22h/23h with the Cyrix configuration registers.
3. Add the native 32-bit pin top.
4. Verify per the test and formal plans.

All steps are done. Write-back and SMM support need the missing data book
chapters and are left open.
