# DEC SSC Formal Plan

Instantiate `dec_ssc #(.NVRAM_WORDS(8))` in `formal/dec_ssc_props.sv`:
- `ssc_bmc` (`mode bmc`, depth 8, `smtbmc yices`): reserved bits stay zero (`LED`, `TIVR`, `SSCBR`, `TCR` `XFR`/`SGL`), `SSCCR[31]` W1C, timer wrap sets `INT` and reloads `TNIR`, double overflow sets `ERR`, `AD0`/`AD1` combinational match contract, and NVRAM byte-enable read-after-write coherence.
- `ssc_cover` (`mode cover`, depth 10, `smtbmc z3`): `BTL` clear, `SSCBR` relocation hit, timer overflow -> `INT` -> second overflow -> `ERR` -> W1C clear, `STP=1` halt on overflow, `ad0_match`, `bto_err`, and UART TX/RX handshake.
