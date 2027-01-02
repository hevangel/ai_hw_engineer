# DEC CVAX Clock (`DC509`) Formal Plan

- `prove` (`mode prove`, depth 8, `smtbmc yices`): one-hot phase encoding, exact rotation order `phi1->phi2->phi3->phi4->phi1`, `mcyc_sync == phi1`, clock fanout equivalence, `!pwr_ok -> !reset_sync_n`, `reset_sync_n` rises only on `phi1` (when `pwr_ok` stays high), and `stretch_cnt` holds reset low until expired.
- `cover` (`mode cover`, depth 28, `smtbmc z3`): reach power-on stretch release on `phi1`, `err_sync_n` low/high recovery, `rdy_sync_n` low/high pulse, mid-run `reset_in_n` re-trigger, and `clk_en=0` hold.
