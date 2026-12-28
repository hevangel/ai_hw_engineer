# IAS machine · functional target

[Issue 507](https://github.com/hevangel/ai_engineer/issues/507) · [Starting reference](https://www.ias.edu/ideas/electronic-computer-project)

40-bit von Neumann stored-program computer with two 20-bit instructions per word. Scientific calculations at Princeton needed a reusable store for data and instructions. Two orders fit side by side in a single word.

## Assumptions and limits

Textbook IAS format with 21 order types and a teaching stop. Signed two’s-complement integer arithmetic, no drum or historical timing. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://www.ias.edu/ideas/electronic-computer-project)

The model allocates 4,096 words of 40 bits. Reset loads the exercise at order 0. Unlisted words are zeroed by the host bench. The console watches location 12. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

This is an original teaching input. No period software or manual example has been validated.

## Integer study conventions

The processor fetches the left order and buffers the right. The order counter advances in half-words. A jump to the right loads a fresh buffer. Writing the current word does not change its buffered half.

| Decimal opcode | Effect |
|---|---|
| 1–4 | Load signed word, negation, magnitude or negated magnitude into AC |
| 5–8 | Add or subtract signed word or magnitude |
| 9, 10 | Load MQ from store or transfer MQ to AC |
| 11 | Split signed MQ × word across AC and MQ |
| 12 | Divide AC by word, keeping quotient in MQ and remainder in AC |
| 13–16 | Jump to left or right, always or if AC is nonnegative |
| 18, 19 | Copy the low 12 AC bits to a left or right address field |
| 20, 21 | Shift AC left or arithmetic right by one |
| 33 | Store AC |

The model wraps ordinary arithmetic at 40 bits. Integer division truncates toward zero. A zero divisor, unrepresentable quotient or unknown opcode faults without advancing. Opcode 0 is a teaching stop. The model assumes the textbook encoding and integer interpretation. Compatibility with original IAS order codes and fractional conventions is unverified.
