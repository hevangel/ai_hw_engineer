// Stands in for the chip's own property file when the slices are read with
// FORMAL defined. The chip model then cuts its latch loop at
// storage_write_data; this ties the cut net to the value the chip writes.
// The chip's own file also assumes inputs that hold still across each clock
// edge, which is not true of the control word here (it changes at the rising
// edge), so it cannot be used in the system proof.
always_comb assume (storage_write_data == ram_input);
