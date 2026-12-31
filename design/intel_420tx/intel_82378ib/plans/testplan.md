# Test plan

Expected values in `tb/tb_main.cpp` are transcribed from the data book, not
derived from the RTL.

| Test | Source of expected values |
|---|---|
| registers | Reset values and read/write bits in section 4.1 |
| isa_table | Table 4-20 examples; Tables 4-16 and 4-17 block enables |
| memcs | Register descriptions 4.1.9-4.1.12 and 4.1.21-4.1.23 |
| bios | 4.1.18, 4.1.19 |
| io | Table 5-19 and the chip select registers |
| arbiter_fixed, arbiter_rotate | Tables 5-2 and 5-3 |
| timer | 5.7.2 |

`tb/tb_pci.cpp` drives the whole bridge from its PCI pins: configuration and
decode timing (4.1.6, 5.1), byte enable rules, forwarding and memory cycles,
page registers and DMA addressing (4.2), interrupts, coprocessor and mouse
interrupts, timer and port 61h, port 92h, NMI (4.5) and the BIOS timer.

It also models the ISA bus (memory, I/O and DMA devices) and a PCI memory
target: DMA to PCI and to ISA memory with byte swapping, retry and abort, ISA
cycle lengths, recovery and refresh.

It also covers extended mode registers and timings, 32-bit address carry and
autoinitialize, EOP input, scatter/gather (table walk, EOP and IRQ13 endings,
stop, byte pointer preservation), both line buffer modes, the posted write
buffer, an ISA master (memory, registers, byte lanes, swapping), PAR, the
MEMACK# handshake and UBUSOE#. Also retry masking and the master retry timer,
both lock modes, the external arbiter strap, idle bus parking, guaranteed
access time, ISA preemption and rotation, counting by bytes, an ISA master
programming the DMA controllers and pulling REFRESH#, the encoded chip
selects and the eight SYSCLK request delay.

`run_oracle.sh` compares configuration registers, reset values, the page and
high page registers, random DMA register programming, port 92h and the BIOS
timer with 86Box. ISA and PCI cycles, DMA transfers, the interrupt controllers
and timers are not compared.
