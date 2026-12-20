# Am29C334 references

- **Primary datasheet**: AMD *Am29C334 CMOS Four-Port Dual-Access Register File* (**Preliminary**, Publication `#08786`, Rev. `B`, Amendment `/0`, Issue Date: `December 1987`), pages `2-76..2-93` of the 1988 *Am29C300/29300 Data Book* ([bitsavers scan](https://bitsavers.trailing-edge.com/components/amd/bitslice/1988_AMD_32-Bit_Microprogrammable_Products_Am29C300_29300_Data_Book.pdf), local copy SHA256 `c125ee9170f7569168cd342506154a3729cd00999c853e293b681731824e0d99`).
  - Block diagrams `BD003022` (Non-Pipelined Mode) and `BD007021` (Pipelined Mode): page `2-76`.
  - Pin descriptions (`PIPE`, `WEAC/CLKA`, `WEBC/CLKB`, `WEAH/WEAL`, `WEBH/WEBL`, `ARA/ARB`, `AWA/AWB`, `DA/DB`, `LEA/LEB`, `OEA/OEB`, `YA/YB`): pages `2-81..2-82`.
  - Functional description, Non-Pipelined vs Pipelined Data Path, Forwarding Logic, Figure 3 (`BD006880`): pages `2-82..2-85`.
  - Switching waveforms `WF023330`, `WF023340`, `WF023320` (Non-Pipelined, page `2-89`) and `WF023310` (Pipelined Mode, pages `2-91..2-92`).
- **Non-pipelined baseline**: [Am29334 specification](../../am29334/spec/spec.md) and [Am29334 README](../../am29334/README.md).
- **Issue**: [ai_hw_engineer#181](https://github.com/hevangel/ai_hw_engineer/issues/181).
