# Formal plan: ATI VGA Wonder

`formal/ati18800_regs.sby`: EEPROM pins and page change only on a data-port write; the bus is driven only for 1CEh/1CFh reads; B7h bit 3 and BBh bit 5 read the pins; unimplemented indices read FFh; covers for pin activity, top page and DO read.

Not proven: bank-address bounds, B4h write protect, the scan unit and the mouse. These are covered by simulation only.
