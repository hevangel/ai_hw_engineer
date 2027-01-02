SECTIONS { . = 0x10000; .text : { *(.text.entry) *(.text*) *(.rodata*) } .data : { *(.data*) } .bss : { *(.bss*) *(COMMON) } _end = .; /DISCARD/ : { *(.note*) *(.comment) *(.eh_frame*) } }
