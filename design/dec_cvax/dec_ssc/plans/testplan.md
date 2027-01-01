# DEC SSC Test Plan

- Differential checks vs host SIMH `/usr/bin/vax` V3.8-1 (KA655):
  - Reset values and write-`0xFFFFFFFF` masks for `SSCBR`, `SSCCR` (including `BTL` W1C), `CDAL_BTO`, `LED`, `TCR0/1`, `TIVR0/1`, `AD0MAT/MSK`, `AD1MAT/MSK`.
  - Timer 0/1 `XFR` reload, `SGL` increment, overflow `INT`, double-overflow `ERR`, W1C clear, and `STP` behavior.
  - NVRAM byte, word, and longword R/W across `0x20140400..0x201407FC`.
- Directed RTL checks:
  - `SSCBR` relocation to `0x20150000` and access through new base.
  - Free-running `RUN && timer_tick` interrupt generation (`irq_t0`, `irq_t1`).
  - `CDAL_BTO` bus timeout assertion (`bto_err`) and W1C clearing.
  - `AD0`/`AD1` address-match comparators with wildcard masks.
  - Console `TODR`, `RXCS`/`RXDB`, `TXCS`/`TXDB` UART handshake and IRQs.
