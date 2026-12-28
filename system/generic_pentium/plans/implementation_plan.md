# Implementation

Share the boot sector, QMP bridge and panel between both families.
Bind QEMU to Socket 7 and P5 RTL to Socket 4. Validate socket and bus choices before
starting a process. Serialize power, keyboard and screen operations.
Terminate the guest on power-off or server shutdown.

Build one Verilator executable per supported CPU. Route memory, keyboard and selectable ISA devices through a common board interface. Keep QEMU selectable separately.
