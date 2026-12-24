# References

| Source | Use | Licence |
|---|---|---|
| `emu76489/` — [digital-sound-antiques/emu76489](https://github.com/digital-sound-antiques/emu76489) at `bf4ac14ac580d6276341b3b821636d2c1d1b3c52`, unmodified | Oracle for tone half-periods (N >= 2), period writes and the attenuation table | MIT (`emu76489/LICENSE`) |
| [SMS Power: SN76489](https://www.smspower.org/Development/SN76489) | TI discrete-part noise register: 15 bits, taps at bits 0 and 1 | — |

`emu76489` models Sega's integrated variant for noise (16 bits, taps 0 and 3)
and for tone periods 0 and 1, so it is not used for those.
