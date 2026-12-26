# Walker properties

Prove that the cursor stays inside its accepted nonempty clip, advances
in row-major order only on a step, stops at the last sample and resets
synchronously. Leave start, bounds and step arbitrary after initial reset.
Cover a stall, a row wrap and completion. Edge arithmetic and the complete
register interface are checked separately in simulation.
