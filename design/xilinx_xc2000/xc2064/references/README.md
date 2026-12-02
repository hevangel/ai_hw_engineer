# XC2064 reference sources

Manufacturer documents (read from the bitsavers mirror `bitsavers.trailing-edge.com`,
directory `components/xilinx/`):

| File | Pages used |
|---|---|
| `fpga/XC2000/Xilinx_XC2064_Press_Release_OCR.pdf` | press release XX-105, 1 November 1985 |
| `_dataBooks/1986_Xilinx_Programmable_Gate_Array_Design_Handbook_First_Edition.pdf` | 1-8..1-46 (XC2064/XC2018 data sheet) |
| `_dataBooks/0010048-01_Programmable_Gate_Array_Data_Book_1988.pdf` | 2-14..2-17 (configuration format, MAKEBITS length count) |
| `fpga/XC2000/XC2000FM.PDF` | 2-185..2-216 (architecture, pin descriptions, PLCC-68 pin table, ordering) |

Third-party files, fetched by `scripts/fetch_refs.sh` into the ignored `work/refs` from
`github.com/shirriff/xc2064` at commit `4d35c218f50c1e340158c19d877eaa078751f888` and
checked by SHA-256. They are not committed: the repository carries no license that permits
redistribution.

| File | SHA-256 | Role |
|---|---|---|
| `html/XC2064-def.txt` | `5c9d4666...42933` | label of each of the 11,360 configuration bits (Geoff Body) |
| `obsolete/test/TEST1.RBT` | `2dcfe07e...8d250` | XACT 5.1.0 bitstream (12,048 bits, length count 12,045) |
| `obsolete/test/TEST1.LCA` | `02ecdde5...7274d` | the XACT design that produced TEST1.RBT |

The full digests are in `scripts/fetch_refs.sh`.
