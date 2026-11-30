# Am29C334 digital specification

Primary contract: AMD *Am29C334 CMOS Four-Port Dual-Access Register File* (**Preliminary**, Publication `#08786`, Rev. `B`, Amendment `/0`, Issue Date: `December 1987`), pages `2-76..2-93` of the 1988 *Am29C300/29300 Data Book* ([bitsavers scan](https://bitsavers.trailing-edge.com/components/amd/bitslice/1988_AMD_32-Bit_Microprogrammable_Products_Am29C300_29300_Data_Book.pdf)).

64 words × 18 bits (two 9-bit byte lanes for 32-bit + parity systems) dual-access four-port register file supporting both a **Non-Pipelined flow-through mode** (`PIPE = 1`, backward-compatible with the bipolar [Am29334](../../am29334/spec/spec.md)) and a **Pipelined mode** (`PIPE = 0`) with clocked input/output registers (`CLKA`, `CLKB`) and per-byte `A->A`, `B->A`, `B->B`, and `A->B` forwarding logic.

## Pin contract

| Pin | Contract |
| --- | --- |
| `pipe_n_i` (`PIPE`, active low) | Mode select (`1` = Non-Pipelined flow-through/latch mode; `0` = Pipelined registered mode with forwarding). Hardwired high or low; must not change during operation (p. `2-83`). |
| `ara_i`, `arb_i` `[5:0]` | Read addresses for ports `YA` and `YB`, active high. |
| `awa_i`, `awb_i` `[5:0]` | Write addresses for ports `DA` and `DB`, active high. |
| `da_i`, `db_i` `[17:0]` | Write data ports (`[8:0]` low byte, `[17:9]` high byte). |
| `wea_c_n_i`, `web_c_n_i` (`WEAC/CLKA`, `WEBC/CLKB`) | Dual-function pins: active-low common write enables and AWA/AWB vs ARA/ARB read/write mux select when `PIPE = 1`; positive-edge clocks `CLKA` and `CLKB` when `PIPE = 0` (`WF023310`, p. `2-82`, `2-91..2-92`). |
| `wea_l_n_i`, `wea_h_n_i`, `web_l_n_i`, `web_h_n_i` | Active-low per-byte write enables (`L` = bits `8:0`, `H` = bits `17:9`). Checked with `WEAC`/`WEBC` in Non-Pipelined mode; sampled on `CLKA`/`CLKB` rising edge in Pipelined mode to gate both RAM writes and forwarding (`BD007021`). |
| `lea_i`, `leb_i` | Active-high output latch enables in Non-Pipelined mode (`PIPE = 1`: `1` = transparent, `0` = hold). Disabled in Pipelined mode (`PIPE = 0`, p. `2-82`), where output ports act as edge-triggered registers clocked on `CLKA` and `CLKB`. |
| `oea_n_i`, `oeb_n_i` | Active-low three-state output enables (exposed via `ya_oe_o` / `yb_oe_o` pad splits). |
| `ya_o`, `yb_o` `[17:0]` | 18-bit read data outputs. |

## Behavior

### Non-Pipelined Mode (`PIPE = 1`, `pipe_n_i = 1`)
- Identical to the bipolar Am29334 (`BD003022`, p. `2-76`, `2-83..2-84`, `2-89`):
  - No clock is used; input registers are transparent, forwarding comparators are disabled (`2-83`).
  - Bytes write whenever `wea_c_n_i == 0 && wea_{l,h}_n_i == 0` (or B equivalents).
  - Read/write address muxes select `AWA`/`AWB` while `WEAC`/`WEBC` is low (producing A-A and B-B transparency when `LE = 1`) and `ARA`/`ARB` while `WEAC`/`WEBC` is high.
  - Output latches follow the RAM read when `LEA`/`LEB = 1` and hold otherwise.

### Pipelined Mode (`PIPE = 0`, `pipe_n_i = 0`)
- Per `BD007021` (p. `2-76`), `2-84`, `Figure 3` (p. `2-85`), and `WF023310` (pp. `2-91..2-92`):
  - All inputs (`DA`/`DB`, `AWA`/`AWB`, `WEA(H,L)`/`WEB(H,L)`, `ARA`/`ARB`) are set up before the rising edge of `CLKA` / `CLKB` (`wea_c_n_i` / `web_c_n_i` rising `0 -> 1`).
  - `LEA` and `LEB` are ignored (`2-82`); `YA` and `YB` become edge-triggered registers capturing at `CLKA ↑` and `CLKB ↑` respectively (`30: Clock to Y`, p. `2-91`).
  - **Per-byte forwarding**: Because pipelined write data enters the RAM write port on `CLKA ↑` / `CLKB ↑`, an immediate same-cycle read at `ARA` (or `ARB`) matching an active pending write at `AWA` or `AWB` cannot wait for the array write to settle. Independent low-byte (`[8:0]`) and high-byte (`[17:9]`) forwarding comparators select:
    - For Port `A` low byte `[8:0]`: `da_i[8:0]` if `!wea_l_n_i && awa_i == ara_i`, else `db_i[8:0]` if `!web_l_n_i && awb_i == ara_i`, else `ram[ara_i][8:0]`. (And identically for high byte `[17:9]` using `wea_h_n_i` / `web_h_n_i`.)
    - Symmetrically for Port `B` low byte `[8:0]`: `db_i[8:0]` if `!web_l_n_i && awb_i == arb_i`, else `da_i[8:0]` if `!wea_l_n_i && awa_i == arb_i`, else `ram[arb_i][8:0]`. (And identically for high byte `[17:9]`.)
  - Writes enabled by `!wea_{l,h}_n_i` / `!web_{l,h}_n_i` at `CLKA ↑` / `CLKB ↑` update the corresponding byte lanes in the 64 × 18 RAM array so subsequent cycles read the written values even after forwarding deasserts.

## Assumption ledger

- **ASSUMPTION (`PIPE` is static)**: Page `2-83` states *"This mode is selected via hardwiring the pin to either LOW or HIGH. This option should not be changed during operation."* The RTL models two independent physical sub-arrays (`ram_np` for `PIPE = 1`, `ram_p` LVT for `PIPE = 0`) selected by `pipe_n_i`; dynamic mid-run toggling of `PIPE` does not transfer state between modes.
- **ASSUMPTION (simultaneous same-cell-same-byte write collision)**: Page `2-83` states that if both ports write to the same location simultaneously, *"The value written as a result of this operation cannot be defined"*.
  - In `PIPE = 1`, the model resolves same-cell-same-byte collision with Port A winning that byte lane (matching the `am29334` model).
  - In `PIPE = 0`, separate-clock `LVT` (`lvt_a ^ lvt_b`) makes the most recent clock edge win; on an exact simultaneous `CLKA ↑` + `CLKB ↑` edge to the same cell & byte, `lvt_a <= ~lvt_b` vs `lvt_b <= lvt_a` deterministically flips priority against the prior owner (tracked identically in the Python oracle), while each port's own forwarding comparator gives local write priority over the remote write port (`A` prefers `DA` on `YA`; `B` prefers `DB` on `YB`).
- **ASSUMPTION (cross-clock forwarding validity window)**: Page `2-84` warns that if `CLKA` and `CLKB` run at different frequencies, forwarding is not guaranteed unless compared addresses and write enables are held valid long enough for setup on the receiving port's output register. The digital model samples live `AWB/WEB/DB` (for `B->A`) at `CLKA ↑` and live `AWA/WEA/DA` (for `A->B`) at `CLKB ↑`, matching `BD007021`. When ports tick on staggered edges where the partner's write already committed at its prior rising edge, reads see the committed `RAM` content.
- **ASSUMPTION (external pipeline registers & power-up)**: External write-address and write-control pipeline registers shown in `Figure 3` (p. `2-85`) are outside the chip boundary (`2-84`). Uninitialized RAM bytes and power-up FF states are outside the contract (`am29334` rule: simulation pre-initializes memory/FFs through pin sequences before masked reads check exact bytes).
- Electrical AC timings (`24 ns` / `18 ns` clock-to-Y) and board-level `32 × 36` cascading (`Figure 4`) are outside the digital contract.
