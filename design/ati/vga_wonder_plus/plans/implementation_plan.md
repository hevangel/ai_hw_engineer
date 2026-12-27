# Plan: ATI VGA Wonder+

Issue: [#758](https://github.com/hevangel/ai_hw_engineer/issues/758).

1. Done: BIOS images, mode survey, proposed target.
2. Confirm the target board.
3. Recover 28800 memory sizing and banking from the BIOS; extend the stub and check modes against ATI's memory requirements.
4. RTL on the 18800 card: 1 MB, read and write banks, A0h-AFh, modes 55h and 64h, InPort mouse.
5. Frame, timing and mouse checks on the RTL; ATI DOS utilities.
