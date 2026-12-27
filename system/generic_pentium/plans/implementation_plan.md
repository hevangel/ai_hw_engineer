# Implementation

Share the boot sector, QMP bridge and panel between both families.
Bind this launcher to Socket 7. Validate socket and bus choices before
starting a process. Serialize power, keyboard and screen operations.
Terminate the guest on power-off or server shutdown.
