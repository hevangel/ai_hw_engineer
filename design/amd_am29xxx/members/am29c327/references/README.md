# Am29C327 references

- **Primary datasheet**: AMD *Am29C327 CMOS Double-Precision Floating-Point Processor* (**Advance Information**, Publication `#09418`, Rev. `B`, Amendment `/0`, Issue Date: `November 1987`), pages `4-133..4-174` of the 1988 *Am29C300/29300 Data Book* ([bitsavers scan](https://bitsavers.trailing-edge.com/components/amd/bitslice/1988_AMD_32-Bit_Microprogrammable_Products_Am29C300_29300_Data_Book.pdf), local copy SHA256 `c125ee9170f7569168cd342506154a3729cd00999c853e293b681731824e0d99`).
  - Block diagram (`BD007610`), Pin descriptions: pages `4-136..4-140`.
  - Mode Register (`M0..M31`) & 8 Input Modes (`WF024870..WF024942`): pages `4-141..4-151`.
  - Pipelining (`Figures 2-8`, `DF006260`, `DF006270`, `WF024960..WF025001`): pages `4-152..4-155`.
  - Core operations, Sign-change selects (`Tables 1-5`): pages `4-156..4-162`.
  - Flag organization (`Table 6`) & Master/Slave operation: pages `4-163..4-164`.
  - Data formats, Rounding modes, Format deviations (`Appendices A-C`): pages `4-165..4-172`.
- **Related 64-bit ALU reference**: [Am29027 specification](../../am29027/spec/spec.md) and exact-rational ALU differential suite (the later 1989 29K-bus accelerator derived from the same core datapath).
- **Issue**: [ai_hw_engineer#178](https://github.com/hevangel/ai_hw_engineer/issues/178).
