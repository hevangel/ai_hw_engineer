# Operator tests

Step once to start fetching page 0 from the drum. Run to add 5 + 4 + 3 + 2 + 1 in B6. The loop uses B127 as the next instruction address. Our extra orders send 15 through page 1 and back to line 12 (hex F).

Reset and deposit 144180000006 at line 0 to start at six. Run for 21 (hex 15). To run the archive version instead, reset and copy 93c000000000 to line 5. Read B6 directly at stop.

Check the unmodified six orders, both branch outcomes, frame replacement, store coherence and unaligned address faults. Exercise desktop and narrow layouts.
