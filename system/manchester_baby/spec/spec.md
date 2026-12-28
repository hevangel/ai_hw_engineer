# Manchester Baby / SSEM · functional target

[Issue 504](https://github.com/hevangel/ai_engineer/issues/504) · [Starting reference](https://curation.cs.manchester.ac.uk/computer50/www.computer50.org/mark1/firstprog.html)

32-bit, 32-word Williams-tube stored-program computer with seven instructions. Manchester engineers needed to prove that a cathode-ray tube could remember both numbers and orders. Finding a factor forced the store to survive repeated reads and rewrites.

## Assumptions and limits

All seven operations including both subtract codes. CI advances before fetch. Parallel 32 × 32 store replaces serial regeneration. Tootill revision with smaller input. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://curation.cs.manchester.ac.uk/computer50/www.computer50.org/mark1/firstprog.html)

The model allocates 32 words of 32 bits. Reset loads the exercise at order 1. Unlisted words are zeroed by the host bench. The console watches location 27. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

The University of Manchester reproduces the July 1948 notebook revision, including its extra restart instructions. The image encodes lines 1–19, uses relative jump 20 on line 8 and initializes 20–24 to −3, 1, 4, −18, 17. Line 27 held the largest proper factor for 3, 7, 16, 18, 24, 25 and 37. The extended test found 131,072 for 262,144 in 2,097,154 orders. Its oracle searches downward using integer remainder.
